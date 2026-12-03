import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/community/forum_models.dart';
import '../../data/staff/staff_moderation_api.dart';
import '../../data/tags/tag_proposals_models.dart';
import '../community/forums_screen.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/dialog_controller_scope.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

enum _ProposalComposerKind { alias, implication, bulkUpdate, tagWiki }

/// Native e621/e926 Tag Proposals hub for browsing and submitting:
/// - **Tag Aliases** (renaming or merging one tag into another)
/// - **Tag Implications** (auto-adding a parent tag when a tag is used)
/// - **Bulk Update Requests (BURs)** (multi-line alias/implication/category/mass-update scripts)
/// - **New Tag Wiki pages** (documenting brand-new tags)
class TagProposalsScreen extends StatefulWidget {
  const TagProposalsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenWiki,
    this.onOpenAccountSwitcher,
    this.permissions,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final ValueChanged<String>? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String title)? onOpenWiki;
  final VoidCallback? onOpenAccountSwitcher;
  final UserPermissions? permissions;

  @override
  State<TagProposalsScreen> createState() => _TagProposalsScreenState();
}

class _TagProposalsScreenState extends State<TagProposalsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final TagProposalsApi _api;
  late final StaffModerationApi _staffApi;

  final _aliasesKey = GlobalKey<_AliasesTabState>();
  final _implicationsKey = GlobalKey<_ImplicationsTabState>();
  final _bursKey = GlobalKey<_BulkUpdatesTabState>();
  int _activeTabIndex = 0;

  @override
  void initState() {
    super.initState();
    _api = TagProposalsApi(widget.apiClient);
    _staffApi = StaffModerationApi(widget.apiClient);
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (!mounted || _tabController.index == _activeTabIndex) return;
    setState(() => _activeTabIndex = _tabController.index);
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'default', host: 'https://e926.net');

  bool get _isAdmin => widget.permissions?.isAdmin == true;

  void _openForumTopic(int forumTopicId, String fallbackTitle) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ForumTopicDetailScreen(
          topic: ForumTopic(
            id: forumTopicId,
            title: fallbackTitle,
            categoryId: 2,
            responseCount: 0,
          ),
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          onSearchTagQuery: widget.onSearchTagQuery,
        ),
      ),
    );
  }

  void _searchTag(String tag) {
    final clean = tag.trim();
    if (clean.isEmpty) return;
    if (widget.onSearchTagQuery != null) {
      Navigator.maybeOf(context)?.popUntil((r) => r.isFirst);
      widget.onSearchTagQuery!(clean);
    }
  }

  void _showHowTagsWorkDialog() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final textTheme = Theme.of(dialogContext).textTheme;
        final headingStyle = textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        );
        return ExpressiveDialog(
          icon: Icons.help_outline_rounded,
          title: 'How tag proposals work',
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Suggesting a brand-new tag', style: headingStyle),
                const SizedBox(height: 4),
                Text(
                  'On e926 / e621, new tags are created automatically the first time someone adds the tag to a post. You can also write a Tag Wiki page here to explain how the new tag should be used.',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Text('Renaming or merging a tag (Alias)', style: headingStyle),
                const SizedBox(height: 4),
                Text(
                  'Use an Alias to propose turning old_tag into new_tag. Once approved, posts using old_tag are automatically switched to new_tag.',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  'Auto-adding a parent tag (Implication)',
                  style: headingStyle,
                ),
                const SizedBox(height: 4),
                Text(
                  'Use an Implication when every post with tag_a should also get tag_b (for example, red_fox → fox).',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  'Multiple changes at once (Bulk Update / BUR)',
                  style: headingStyle,
                ),
                const SizedBox(height: 4),
                Text(
                  'Use a Bulk Update Request when you want to propose several aliases, implications, category changes, or mass updates together in one thread.',
                  style: textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Got it'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openNewProposalSheet() async {
    if (_account.isAnonymous) {
      if (widget.onOpenAccountSwitcher != null) {
        widget.onOpenAccountSwitcher!();
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sign in to submit tag proposals to the site.'),
          ),
        );
      }
      return;
    }

    final initialKind = switch (_tabController.index) {
      0 => _ProposalComposerKind.alias,
      1 => _ProposalComposerKind.implication,
      _ => _ProposalComposerKind.bulkUpdate,
    };

    final submittedKind = await showAdaptiveModalSheet<_ProposalComposerKind>(
      context: context,
      builder: (_) => _TagProposalComposerSheet(
        api: _api,
        account: _account,
        initialKind: initialKind,
      ),
    );

    if (!mounted || submittedKind == null) return;

    switch (submittedKind) {
      case _ProposalComposerKind.alias:
        _tabController.animateTo(0);
        _aliasesKey.currentState?.reload();
      case _ProposalComposerKind.implication:
        _tabController.animateTo(1);
        _implicationsKey.currentState?.reload();
      case _ProposalComposerKind.bulkUpdate:
        _tabController.animateTo(2);
        _bursKey.currentState?.reload();
      case _ProposalComposerKind.tagWiki:
        break;
    }

    final confirmation = switch (submittedKind) {
      _ProposalComposerKind.alias => 'Tag alias proposal submitted!',
      _ProposalComposerKind.implication =>
        'Tag implication proposal submitted!',
      _ProposalComposerKind.bulkUpdate => 'Bulk update request submitted!',
      _ProposalComposerKind.tagWiki => 'Tag wiki page created!',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(confirmation)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('tag_proposals_screen'),
      appBar: AppBar(title: const Text('Tag Proposals')),
      body: Column(
        children: [
          AppSegmentedPillBar<int>(
            key: const ValueKey('tag_proposals_mode_selector'),
            selectedValue: _activeTabIndex,
            onSelected: (index) => _tabController.animateTo(index),
            onReselected: (index) {
              switch (index) {
                case 0:
                  _aliasesKey.currentState?.scrollToTop();
                case 1:
                  _implicationsKey.currentState?.scrollToTop();
                case 2:
                  _bursKey.currentState?.scrollToTop();
              }
            },
            options: const [
              AppSegmentedPillOption(
                value: 0,
                optionKey: ValueKey('tag_proposals_tab_aliases'),
                icon: Icons.compare_arrows_rounded,
                label: 'Aliases',
              ),
              AppSegmentedPillOption(
                value: 1,
                optionKey: ValueKey('tag_proposals_tab_implications'),
                icon: Icons.account_tree_outlined,
                label: 'Implications',
              ),
              AppSegmentedPillOption(
                value: 2,
                optionKey: ValueKey('tag_proposals_tab_burs'),
                icon: Icons.playlist_play_rounded,
                label: 'Bulk Updates',
              ),
            ],
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.accountRepository,
              builder: (context, _) {
                return TabBarView(
                  controller: _tabController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    _AliasesTab(
                      key: _aliasesKey,
                      api: _api,
                      staffApi: _staffApi,
                      account: _account,
                      isAdmin: _isAdmin,
                      isActiveTab: _activeTabIndex == 0,
                      onSearchTag: _searchTag,
                      onOpenPostId: widget.onOpenPostId,
                      onOpenWiki: widget.onOpenWiki,
                      onOpenForumTopic: _openForumTopic,
                      onShowHelp: _showHowTagsWorkDialog,
                      onNewProposal: _openNewProposalSheet,
                    ),
                    _ImplicationsTab(
                      key: _implicationsKey,
                      api: _api,
                      staffApi: _staffApi,
                      account: _account,
                      isAdmin: _isAdmin,
                      isActiveTab: _activeTabIndex == 1,
                      onSearchTag: _searchTag,
                      onOpenPostId: widget.onOpenPostId,
                      onOpenWiki: widget.onOpenWiki,
                      onOpenForumTopic: _openForumTopic,
                      onShowHelp: _showHowTagsWorkDialog,
                      onNewProposal: _openNewProposalSheet,
                    ),
                    _BulkUpdatesTab(
                      key: _bursKey,
                      api: _api,
                      staffApi: _staffApi,
                      account: _account,
                      isAdmin: _isAdmin,
                      isActiveTab: _activeTabIndex == 2,
                      onSearchTag: _searchTag,
                      onOpenPostId: widget.onOpenPostId,
                      onOpenWiki: widget.onOpenWiki,
                      onOpenForumTopic: _openForumTopic,
                      onShowHelp: _showHowTagsWorkDialog,
                      onNewProposal: _openNewProposalSheet,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AliasesTab extends StatefulWidget {
  const _AliasesTab({
    super.key,
    required this.api,
    required this.staffApi,
    required this.account,
    required this.isAdmin,
    required this.isActiveTab,
    required this.onSearchTag,
    this.onOpenPostId,
    this.onOpenWiki,
    required this.onOpenForumTopic,
    required this.onShowHelp,
    required this.onNewProposal,
  });

  final TagProposalsApi api;
  final StaffModerationApi staffApi;
  final SiteAccount account;
  final bool isAdmin;
  final bool isActiveTab;
  final ValueChanged<String> onSearchTag;
  final void Function(int postId)? onOpenPostId;
  final void Function(String title)? onOpenWiki;
  final void Function(int topicId, String fallbackTitle) onOpenForumTopic;
  final VoidCallback onShowHelp;
  final VoidCallback onNewProposal;

  @override
  State<_AliasesTab> createState() => _AliasesTabState();
}

class _AliasesTabState extends State<_AliasesTab>
    with AutomaticKeepAliveClientMixin, AppScrollToTopStateMixin {
  @override
  bool get isScrollToTopActive => mounted && widget.isActiveTab;

  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<TagAliasItem>>();
  CancelToken? _cancelToken;
  List<TagAliasItem> _items = const [];
  String _statusFilter = '';
  int _page = 1;
  bool _hasNextPage = false;
  bool _isLoading = false;
  String? _error;

  static const int _pageSize = 40;

  @override
  bool get wantKeepAlive => true;

  String get _scopeKey =>
      '${widget.account.id}|${_searchController.text.trim()}|$_statusFilter';

  @override
  void initState() {
    super.initState();
    _load(page: 1);
  }

  @override
  void didUpdateWidget(covariant _AliasesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account.id != widget.account.id ||
        oldWidget.account.host != widget.account.host ||
        oldWidget.account.isAnonymous != widget.account.isAnonymous) {
      _preloader.clear();
      _load(page: 1, forceRefresh: true);
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void reload() => _load(page: 1, forceRefresh: true);

  void _schedulePrefetch({
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final account = widget.account;
    final nameMatches = _searchController.text;
    final status = _statusFilter.isEmpty ? null : _statusFilter;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await widget.api.fetchTagAliases(
          account: account,
          nameMatches: nameMatches,
          status: status,
          page: targetPage,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _load({required int page, bool forceRefresh = false}) async {
    final scopeKey = _scopeKey;
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached tag aliases page $page');
        setState(() {
          _page = page;
          _items = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });
    try {
      final results = await widget.api.fetchTagAliases(
        account: widget.account,
        nameMatches: _searchController.text,
        status: _statusFilter.isEmpty ? null : _statusFilter,
        page: page,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _items = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
      );
    } on ApiException catch (e) {
      if (!mounted || e.isCancelled) return;
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load tag aliases: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _withdraw(TagAliasItem item) async {
    try {
      await widget.api.rejectTagAlias(account: widget.account, id: item.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Withdrew alias ${item.antecedentName} → ${item.consequentName}.',
          ),
        ),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _approve(TagAliasItem item) async {
    try {
      await widget.staffApi.approveTagAlias(
        account: widget.account,
        aliasId: item.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Approved alias ${item.antecedentName} → ${item.consequentName}.',
          ),
        ),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _undo(TagAliasItem item) async {
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Undo tag alias?',
      message:
          'Undo active alias ${item.antecedentName} → ${item.consequentName}?',
      confirmLabel: 'Undo',
      icon: Icons.undo_rounded,
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    try {
      await widget.staffApi.undoTagAlias(
        account: widget.account,
        aliasId: item.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Undid alias ${item.antecedentName} → ${item.consequentName}.',
          ),
        ),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Column(
      children: [
        ListingTopFilterBar(
          child: ListingFilterChipStrip<String>(
            options: const [
              ListingFilterOption(value: '', label: 'All'),
              ListingFilterOption(value: 'pending', label: 'Pending'),
              ListingFilterOption(value: 'active', label: 'Active'),
              ListingFilterOption(value: 'deleted', label: 'Rejected'),
            ],
            selectedValue: _statusFilter,
            onSelected: (status) {
              setState(() => _statusFilter = status);
              _load(page: 1);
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
                  emptyLabel: 'No tag aliases match this filter.',
                  onRetry: () => _load(page: _page, forceRefresh: true),
                  child: RefreshIndicator(
                    onRefresh: () => _load(page: _page, forceRefresh: true),
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(12, 8, 12, bottomClearance),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        final isActive = item.status.toLowerCase() == 'active';
                        return _TagPairProposalCard(
                          antecedentName: item.antecedentName,
                          consequentName: item.consequentName,
                          status: item.status,
                          reason: item.reason,
                          postCount: item.postCount,
                          forumTopicId: item.forumTopicId,
                          relationLabel: 'renames to',
                          canWithdraw:
                              item.isPending && !widget.account.isAnonymous,
                          canApprove:
                              widget.isAdmin &&
                              item.isPending &&
                              !widget.account.isAnonymous,
                          canUndo:
                              widget.isAdmin &&
                              isActive &&
                              !widget.account.isAnonymous,
                          baseHost: widget.account.host,
                          onTapTag: widget.onSearchTag,
                          onOpenPostId: widget.onOpenPostId,
                          onOpenWiki: widget.onOpenWiki,
                          onDiscussInForum:
                              item.forumTopicId != null &&
                                  item.forumTopicId! > 0
                              ? () => widget.onOpenForumTopic(
                                  item.forumTopicId!,
                                  'Alias: ${item.antecedentName} → ${item.consequentName}',
                                )
                              : null,
                          onApprove: () => _approve(item),
                          onUndo: () => _undo(item),
                          onWithdraw: () => _withdraw(item),
                        );
                      },
                    ),
                  ),
                ),
              ),
              if (_isLoading && _items.isNotEmpty)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListingBottomSearchDock(
                  searchBarKey: const ValueKey('tag_proposals_aliases_search'),
                  controller: _searchController,
                  hintText: 'Filter aliases by tag name (e.g. fox*)',
                  onSubmitted: (_) => _load(page: 1),
                  trailingActions: [
                    IconButton(
                      key: widget.isActiveTab
                          ? const ValueKey('tag_proposals_help_button')
                          : null,
                      tooltip: 'How tag proposals work',
                      icon: const Icon(Icons.help_outline_rounded),
                      onPressed: widget.onShowHelp,
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _isLoading
                          ? null
                          : () => _load(page: _page, forceRefresh: true),
                    ),
                  ],
                  pager: ListingPagerBar(
                    page: _page,
                    canGoPrevious: _page > 1 && !_isLoading,
                    canGoNext: _hasNextPage && !_isLoading,
                    isLoading: _isLoading,
                    onPrevious: () => _load(page: _page - 1),
                    onNext: () => _load(page: _page + 1),
                    onJumpToPage: (target) => _load(page: target),
                  ),
                  createButton: ListingCreateButton(
                    key: widget.isActiveTab
                        ? const ValueKey('new_tag_proposal_fab')
                        : null,
                    label: 'New Proposal',
                    onPressed: widget.onNewProposal,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ImplicationsTab extends StatefulWidget {
  const _ImplicationsTab({
    super.key,
    required this.api,
    required this.staffApi,
    required this.account,
    required this.isAdmin,
    required this.isActiveTab,
    required this.onSearchTag,
    this.onOpenPostId,
    this.onOpenWiki,
    required this.onOpenForumTopic,
    required this.onShowHelp,
    required this.onNewProposal,
  });

  final TagProposalsApi api;
  final StaffModerationApi staffApi;
  final SiteAccount account;
  final bool isAdmin;
  final bool isActiveTab;
  final ValueChanged<String> onSearchTag;
  final void Function(int postId)? onOpenPostId;
  final void Function(String title)? onOpenWiki;
  final void Function(int topicId, String fallbackTitle) onOpenForumTopic;
  final VoidCallback onShowHelp;
  final VoidCallback onNewProposal;

  @override
  State<_ImplicationsTab> createState() => _ImplicationsTabState();
}

class _ImplicationsTabState extends State<_ImplicationsTab>
    with AutomaticKeepAliveClientMixin, AppScrollToTopStateMixin {
  @override
  bool get isScrollToTopActive => mounted && widget.isActiveTab;

  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<TagImplicationItem>>();
  CancelToken? _cancelToken;
  List<TagImplicationItem> _items = const [];
  String _statusFilter = '';
  int _page = 1;
  bool _hasNextPage = false;
  bool _isLoading = false;
  String? _error;

  static const int _pageSize = 40;

  @override
  bool get wantKeepAlive => true;

  String get _scopeKey =>
      '${widget.account.id}|${_searchController.text.trim()}|$_statusFilter';

  @override
  void initState() {
    super.initState();
    _load(page: 1);
  }

  @override
  void didUpdateWidget(covariant _ImplicationsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account.id != widget.account.id ||
        oldWidget.account.host != widget.account.host ||
        oldWidget.account.isAnonymous != widget.account.isAnonymous) {
      _preloader.clear();
      _load(page: 1, forceRefresh: true);
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void reload() => _load(page: 1, forceRefresh: true);

  void _schedulePrefetch({
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final account = widget.account;
    final nameMatches = _searchController.text;
    final status = _statusFilter.isEmpty ? null : _statusFilter;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await widget.api.fetchTagImplications(
          account: account,
          nameMatches: nameMatches,
          status: status,
          page: targetPage,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _load({required int page, bool forceRefresh = false}) async {
    final scopeKey = _scopeKey;
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached tag implications page $page');
        setState(() {
          _page = page;
          _items = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });
    try {
      final results = await widget.api.fetchTagImplications(
        account: widget.account,
        nameMatches: _searchController.text,
        status: _statusFilter.isEmpty ? null : _statusFilter,
        page: page,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _items = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
      );
    } on ApiException catch (e) {
      if (!mounted || e.isCancelled) return;
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load tag implications: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _withdraw(TagImplicationItem item) async {
    try {
      await widget.api.rejectTagImplication(
        account: widget.account,
        id: item.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Withdrew implication ${item.antecedentName} → ${item.consequentName}.',
          ),
        ),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _approve(TagImplicationItem item) async {
    try {
      await widget.staffApi.approveTagImplication(
        account: widget.account,
        implicationId: item.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Approved implication ${item.antecedentName} → ${item.consequentName}.',
          ),
        ),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _undo(TagImplicationItem item) async {
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Undo tag implication?',
      message:
          'Undo active implication ${item.antecedentName} → ${item.consequentName}?',
      confirmLabel: 'Undo',
      icon: Icons.undo_rounded,
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    try {
      await widget.staffApi.undoTagImplication(
        account: widget.account,
        implicationId: item.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Undid implication ${item.antecedentName} → ${item.consequentName}.',
          ),
        ),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Column(
      children: [
        ListingTopFilterBar(
          child: ListingFilterChipStrip<String>(
            options: const [
              ListingFilterOption(value: '', label: 'All'),
              ListingFilterOption(value: 'pending', label: 'Pending'),
              ListingFilterOption(value: 'active', label: 'Active'),
              ListingFilterOption(value: 'deleted', label: 'Rejected'),
            ],
            selectedValue: _statusFilter,
            onSelected: (status) {
              setState(() => _statusFilter = status);
              _load(page: 1);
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
                  emptyLabel: 'No tag implications match this filter.',
                  onRetry: () => _load(page: _page, forceRefresh: true),
                  child: RefreshIndicator(
                    onRefresh: () => _load(page: _page, forceRefresh: true),
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(12, 8, 12, bottomClearance),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        final isActive = item.status.toLowerCase() == 'active';
                        return _TagPairProposalCard(
                          antecedentName: item.antecedentName,
                          consequentName: item.consequentName,
                          status: item.status,
                          reason: item.reason,
                          postCount: item.postCount,
                          forumTopicId: item.forumTopicId,
                          relationLabel: 'implies',
                          canWithdraw:
                              item.isPending && !widget.account.isAnonymous,
                          canApprove:
                              widget.isAdmin &&
                              item.isPending &&
                              !widget.account.isAnonymous,
                          canUndo:
                              widget.isAdmin &&
                              isActive &&
                              !widget.account.isAnonymous,
                          baseHost: widget.account.host,
                          onTapTag: widget.onSearchTag,
                          onOpenPostId: widget.onOpenPostId,
                          onOpenWiki: widget.onOpenWiki,
                          onDiscussInForum:
                              item.forumTopicId != null &&
                                  item.forumTopicId! > 0
                              ? () => widget.onOpenForumTopic(
                                  item.forumTopicId!,
                                  'Implication: ${item.antecedentName} → ${item.consequentName}',
                                )
                              : null,
                          onApprove: () => _approve(item),
                          onUndo: () => _undo(item),
                          onWithdraw: () => _withdraw(item),
                        );
                      },
                    ),
                  ),
                ),
              ),
              if (_isLoading && _items.isNotEmpty)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListingBottomSearchDock(
                  searchBarKey: const ValueKey(
                    'tag_proposals_implications_search',
                  ),
                  controller: _searchController,
                  hintText: 'Filter implications by tag name',
                  onSubmitted: (_) => _load(page: 1),
                  trailingActions: [
                    IconButton(
                      key: widget.isActiveTab
                          ? const ValueKey('tag_proposals_help_button')
                          : null,
                      tooltip: 'How tag proposals work',
                      icon: const Icon(Icons.help_outline_rounded),
                      onPressed: widget.onShowHelp,
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _isLoading
                          ? null
                          : () => _load(page: _page, forceRefresh: true),
                    ),
                  ],
                  pager: ListingPagerBar(
                    page: _page,
                    canGoPrevious: _page > 1 && !_isLoading,
                    canGoNext: _hasNextPage && !_isLoading,
                    isLoading: _isLoading,
                    onPrevious: () => _load(page: _page - 1),
                    onNext: () => _load(page: _page + 1),
                    onJumpToPage: (target) => _load(page: target),
                  ),
                  createButton: ListingCreateButton(
                    key: widget.isActiveTab
                        ? const ValueKey('new_tag_proposal_fab')
                        : null,
                    label: 'New Proposal',
                    onPressed: widget.onNewProposal,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BulkUpdatesTab extends StatefulWidget {
  const _BulkUpdatesTab({
    super.key,
    required this.api,
    required this.staffApi,
    required this.account,
    required this.isAdmin,
    required this.isActiveTab,
    required this.onSearchTag,
    this.onOpenPostId,
    this.onOpenWiki,
    required this.onOpenForumTopic,
    required this.onShowHelp,
    required this.onNewProposal,
  });

  final TagProposalsApi api;
  final StaffModerationApi staffApi;
  final SiteAccount account;
  final bool isAdmin;
  final bool isActiveTab;
  final ValueChanged<String> onSearchTag;
  final void Function(int postId)? onOpenPostId;
  final void Function(String title)? onOpenWiki;
  final void Function(int topicId, String fallbackTitle) onOpenForumTopic;
  final VoidCallback onShowHelp;
  final VoidCallback onNewProposal;

  @override
  State<_BulkUpdatesTab> createState() => _BulkUpdatesTabState();
}

class _BulkUpdatesTabState extends State<_BulkUpdatesTab>
    with AutomaticKeepAliveClientMixin, AppScrollToTopStateMixin {
  @override
  bool get isScrollToTopActive => mounted && widget.isActiveTab;

  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<BulkUpdateRequestItem>>();
  CancelToken? _cancelToken;
  List<BulkUpdateRequestItem> _items = const [];
  String _statusFilter = '';
  int _page = 1;
  bool _hasNextPage = false;
  bool _isLoading = false;
  String? _error;

  static const int _pageSize = 40;

  @override
  bool get wantKeepAlive => true;

  String get _scopeKey =>
      '${widget.account.id}|${_searchController.text.trim()}|$_statusFilter';

  @override
  void initState() {
    super.initState();
    _load(page: 1);
  }

  @override
  void didUpdateWidget(covariant _BulkUpdatesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account.id != widget.account.id ||
        oldWidget.account.host != widget.account.host ||
        oldWidget.account.isAnonymous != widget.account.isAnonymous) {
      _preloader.clear();
      _load(page: 1, forceRefresh: true);
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void reload() => _load(page: 1, forceRefresh: true);

  void _schedulePrefetch({
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final account = widget.account;
    final titleMatches = _searchController.text;
    final status = _statusFilter.isEmpty ? null : _statusFilter;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await widget.api.fetchBulkUpdateRequests(
          account: account,
          titleMatches: titleMatches,
          status: status,
          page: targetPage,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _load({required int page, bool forceRefresh = false}) async {
    final scopeKey = _scopeKey;
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached bulk updates page $page');
        setState(() {
          _page = page;
          _items = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });
    try {
      final results = await widget.api.fetchBulkUpdateRequests(
        account: widget.account,
        titleMatches: _searchController.text,
        status: _statusFilter.isEmpty ? null : _statusFilter,
        page: page,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _items = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
      );
    } on ApiException catch (e) {
      if (!mounted || e.isCancelled) return;
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load bulk update requests: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _withdraw(BulkUpdateRequestItem item) async {
    try {
      await widget.api.rejectBulkUpdateRequest(
        account: widget.account,
        id: item.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Withdrew bulk update #${item.id}.')),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _editScript(BulkUpdateRequestItem item) async {
    var isSaving = false;
    String? formError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [item.script],
        builder: (ctx, controllers, setDialogState) {
          final scriptController = controllers[0];
          return ExpressiveDialog(
            icon: Icons.edit_note_rounded,
            title: 'Edit Script (BUR #${item.id})',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: TextField(
                  key: ValueKey('bur_edit_script_input_${item.id}'),
                  controller: scriptController,
                  enabled: !isSaving,
                  minLines: 4,
                  maxLines: 12,
                  style: Theme.of(ctx).textTheme.bodyMedium
                      ?.copyWith(fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    labelText: 'Bulk update script',
                    border: const OutlineInputBorder(),
                    errorText: formError,
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: ValueKey('bur_edit_script_save_${item.id}'),
                onPressed: isSaving
                    ? null
                    : () async {
                        final trimmed = scriptController.text.trim();
                        if (trimmed.isEmpty) {
                          setDialogState(
                            () => formError = 'Script cannot be empty.',
                          );
                          return;
                        }
                        setDialogState(() {
                          isSaving = true;
                          formError = null;
                        });
                        try {
                          await widget.staffApi.updateBulkUpdateRequest(
                            account: widget.account,
                            burId: item.id,
                            script: trimmed,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } on ApiException catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSaving = false;
                              formError = err.message;
                            });
                          }
                        } catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSaving = false;
                              formError = '$err';
                            });
                          }
                        }
                      },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated bulk update #${item.id} script.')),
      );
      _load(page: _page, forceRefresh: true);
    }
  }

  Future<void> _approve(BulkUpdateRequestItem item) async {
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Approve Bulk Update Request?',
      message:
          'Approve BUR #${item.id} ("${item.title.isEmpty ? 'Untitled' : item.title}")?',
      confirmLabel: 'Approve',
      icon: Icons.check_circle_outline_rounded,
    );
    if (!confirmed || !mounted) return;

    try {
      await widget.staffApi.approveBulkUpdateRequest(
        account: widget.account,
        burId: item.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Approved bulk update #${item.id}.')),
      );
      _load(page: _page, forceRefresh: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Column(
      children: [
        ListingTopFilterBar(
          child: ListingFilterChipStrip<String>(
            options: const [
              ListingFilterOption(value: '', label: 'All'),
              ListingFilterOption(value: 'pending', label: 'Pending'),
              ListingFilterOption(value: 'approved', label: 'Approved'),
              ListingFilterOption(value: 'rejected', label: 'Rejected'),
            ],
            selectedValue: _statusFilter,
            onSelected: (status) {
              setState(() => _statusFilter = status);
              _load(page: 1);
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
                  emptyLabel: 'No bulk update requests match this filter.',
                  onRetry: () => _load(page: _page, forceRefresh: true),
                  child: RefreshIndicator(
                    onRefresh: () => _load(page: _page, forceRefresh: true),
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(12, 8, 12, bottomClearance),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        final hasForum =
                            item.forumTopicId != null && item.forumTopicId! > 0;
                        final isSignedInPending =
                            item.isPending && !widget.account.isAnonymous;
                        return Card(
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          color: colors.surfaceContainerLow,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      item.title.isEmpty
                                          ? 'Bulk Update #${item.id}'
                                          : item.title,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    _buildProposalStatusPill(item.status),
                                  ],
                                ),
                                if (item.script.trim().isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.fromBorderSide(
                                        amoledHairlineBorderSide(
                                          context,
                                          alpha: 0.35,
                                        ),
                                      ),
                                    ),
                                    child: SelectableText(
                                      item.script.trim(),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(fontFamily: 'monospace'),
                                    ),
                                  ),
                                  ...() {
                                    final scriptTags = _extractBurScriptTags(
                                      item.script,
                                    );
                                    if (scriptTags.isEmpty) {
                                      return const <Widget>[];
                                    }
                                    return <Widget>[
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final tag in scriptTags)
                                            AppTagDiffChip(
                                              key: ValueKey(
                                                'bur_script_tag_${item.id}_$tag',
                                              ),
                                              label: tag,
                                              tone: AppTagDiffTone.neutral,
                                              onTap: () =>
                                                  widget.onSearchTag(tag),
                                            ),
                                        ],
                                      ),
                                    ];
                                  }(),
                                ],
                                if (item.reason.trim().isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  DTextView(
                                    text: item.reason,
                                    baseHost: widget.account.host,
                                    onOpenTagSearch: widget.onSearchTag,
                                    onOpenPostId: widget.onOpenPostId,
                                    onOpenWiki: widget.onOpenWiki,
                                  ),
                                ],
                                if (hasForum || isSignedInPending) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    alignment: WrapAlignment.end,
                                    children: [
                                      if (hasForum)
                                        TextButton.icon(
                                          key: ValueKey(
                                            'proposal_discuss_forum_${item.forumTopicId}',
                                          ),
                                          onPressed: () =>
                                              widget.onOpenForumTopic(
                                                item.forumTopicId!,
                                                item.title.isEmpty
                                                    ? 'Bulk Update #${item.id}'
                                                    : item.title,
                                              ),
                                          icon: const Icon(
                                            Icons.forum_outlined,
                                            size: 18,
                                          ),
                                          label: const Text('Discuss in Forum'),
                                        ),
                                      if (isSignedInPending)
                                        TextButton.icon(
                                          key: ValueKey(
                                            'bur_edit_script_${item.id}',
                                          ),
                                          onPressed: () => _editScript(item),
                                          icon: const Icon(
                                            Icons.edit_note_rounded,
                                            size: 18,
                                          ),
                                          label: const Text('Edit script'),
                                        ),
                                      if (widget.isAdmin && isSignedInPending)
                                        FilledButton.tonalIcon(
                                          key: ValueKey(
                                            'bur_approve_${item.id}',
                                          ),
                                          onPressed: () => _approve(item),
                                          icon: const Icon(
                                            Icons.check_circle_outline_rounded,
                                            size: 18,
                                          ),
                                          label: const Text('Approve'),
                                        ),
                                      if (isSignedInPending)
                                        TextButton.icon(
                                          onPressed: () => _withdraw(item),
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                          ),
                                          label: const Text('Withdraw'),
                                        ),
                                    ],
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
              if (_isLoading && _items.isNotEmpty)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListingBottomSearchDock(
                  searchBarKey: const ValueKey('tag_proposals_burs_search'),
                  controller: _searchController,
                  hintText: 'Filter bulk updates by title',
                  onSubmitted: (_) => _load(page: 1),
                  trailingActions: [
                    IconButton(
                      key: widget.isActiveTab
                          ? const ValueKey('tag_proposals_help_button')
                          : null,
                      tooltip: 'How tag proposals work',
                      icon: const Icon(Icons.help_outline_rounded),
                      onPressed: widget.onShowHelp,
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _isLoading
                          ? null
                          : () => _load(page: _page, forceRefresh: true),
                    ),
                  ],
                  pager: ListingPagerBar(
                    page: _page,
                    canGoPrevious: _page > 1 && !_isLoading,
                    canGoNext: _hasNextPage && !_isLoading,
                    isLoading: _isLoading,
                    onPrevious: () => _load(page: _page - 1),
                    onNext: () => _load(page: _page + 1),
                    onJumpToPage: (target) => _load(page: target),
                  ),
                  createButton: ListingCreateButton(
                    key: widget.isActiveTab
                        ? const ValueKey('new_tag_proposal_fab')
                        : null,
                    label: 'New Proposal',
                    onPressed: widget.onNewProposal,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

AppStatusPill _buildProposalStatusPill(String status) {
  final lower = status.toLowerCase();
  final tone = switch (lower) {
    'active' || 'approved' => AppStatusTone.primary,
    'pending' || 'queued' || 'processing' => AppStatusTone.tertiary,
    'deleted' || 'rejected' || 'retired' => AppStatusTone.error,
    _ => AppStatusTone.neutral,
  };
  return AppStatusPill(label: lower, tone: tone);
}

List<String> _extractBurScriptTags(String script) {
  final out = <String>[];
  final seen = <String>{};
  const categoryNames = <String>{
    'general',
    'artist',
    'contributor',
    'copyright',
    'character',
    'species',
    'invalid',
    'meta',
    'lore',
  };
  void addTag(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty ||
        clean.contains(' ') ||
        clean == '->' ||
        categoryNames.contains(clean.toLowerCase())) {
      return;
    }
    if (seen.add(clean.toLowerCase()) && out.length < 12) {
      out.add(clean);
    }
  }

  for (final rawLine in script.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final lower = line.toLowerCase();
    if (lower.startsWith('create alias ') ||
        lower.startsWith('remove alias ') ||
        lower.startsWith('create implication ') ||
        lower.startsWith('remove implication ') ||
        lower.startsWith('alias ') ||
        lower.startsWith('unalias ') ||
        lower.startsWith('imply ') ||
        lower.startsWith('unimply ') ||
        lower.startsWith('mass update ') ||
        lower.startsWith('update ') ||
        lower.startsWith('category ')) {
      final body = line.replaceFirst(
        RegExp(
          r'^(create\s+alias|remove\s+alias|create\s+implication|remove\s+implication|mass\s+update|alias|unalias|imply|unimply|update|category)\s+',
          caseSensitive: false,
        ),
        '',
      );
      final parts = body.split(RegExp(r'\s*->\s*'));
      for (final part in parts) {
        final tokens = part.trim().split(RegExp(r'\s+'));
        if (tokens.length == 1) {
          addTag(tokens.first);
        }
      }
    } else if (lower.startsWith('nuke ')) {
      addTag(line.substring(5).trim());
    }
  }
  return out;
}

class _TagPairProposalCard extends StatelessWidget {
  const _TagPairProposalCard({
    required this.antecedentName,
    required this.consequentName,
    required this.status,
    required this.reason,
    required this.relationLabel,
    required this.canWithdraw,
    required this.baseHost,
    required this.onTapTag,
    required this.onWithdraw,
    this.postCount,
    this.forumTopicId,
    this.canApprove = false,
    this.canUndo = false,
    this.onOpenPostId,
    this.onOpenWiki,
    this.onDiscussInForum,
    this.onApprove,
    this.onUndo,
  });

  final String antecedentName;
  final String consequentName;
  final String status;
  final String reason;
  final String relationLabel;
  final String baseHost;
  final int? postCount;
  final int? forumTopicId;
  final bool canWithdraw;
  final bool canApprove;
  final bool canUndo;
  final ValueChanged<String> onTapTag;
  final VoidCallback onWithdraw;
  final void Function(int postId)? onOpenPostId;
  final void Function(String title)? onOpenWiki;
  final VoidCallback? onDiscussInForum;
  final VoidCallback? onApprove;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasActions =
        onDiscussInForum != null || canApprove || canUndo || canWithdraw;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _buildProposalStatusPill(status),
                Text(
                  relationLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (postCount != null)
                  Text(
                    '$postCount posts',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppTagDiffChip(
                  label: antecedentName,
                  tone: AppTagDiffTone.neutral,
                  onTap: () => onTapTag(antecedentName),
                ),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: colors.primary,
                ),
                AppTagDiffChip(
                  label: consequentName,
                  tone: AppTagDiffTone.added,
                  onTap: () => onTapTag(consequentName),
                ),
              ],
            ),
            if (reason.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              DTextView(
                text: reason,
                baseHost: baseHost,
                onOpenTagSearch: onTapTag,
                onOpenPostId: onOpenPostId,
                onOpenWiki: onOpenWiki,
              ),
            ],
            if (hasActions) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: [
                  if (onDiscussInForum != null)
                    TextButton.icon(
                      key: ValueKey('proposal_discuss_forum_$forumTopicId'),
                      onPressed: onDiscussInForum,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      icon: const Icon(Icons.forum_outlined, size: 18),
                      label: const Text('Discuss in Forum'),
                    ),
                  if (canApprove && onApprove != null)
                    FilledButton.tonalIcon(
                      onPressed: onApprove,
                      icon: const Icon(
                        Icons.check_circle_outline_rounded,
                        size: 18,
                      ),
                      label: const Text('Approve'),
                    ),
                  if (canUndo && onUndo != null)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.error,
                      ),
                      onPressed: onUndo,
                      icon: const Icon(Icons.undo_rounded, size: 18),
                      label: const Text('Undo'),
                    ),
                  if (canWithdraw)
                    TextButton.icon(
                      onPressed: onWithdraw,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      label: const Text('Withdraw'),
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

class _TagProposalComposerSheet extends StatefulWidget {
  const _TagProposalComposerSheet({
    required this.api,
    required this.account,
    required this.initialKind,
  });

  final TagProposalsApi api;
  final SiteAccount account;
  final _ProposalComposerKind initialKind;

  @override
  State<_TagProposalComposerSheet> createState() =>
      _TagProposalComposerSheetState();
}

class _TagProposalComposerSheetState extends State<_TagProposalComposerSheet> {
  late _ProposalComposerKind _kind;
  final _antecedentController = TextEditingController();
  final _consequentController = TextEditingController();
  final _titleController = TextEditingController();
  final _scriptController = TextEditingController();
  final _reasonController = TextEditingController();
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind;
  }

  @override
  void dispose() {
    _antecedentController.dispose();
    _consequentController.dispose();
    _titleController.dispose();
    _scriptController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  void _appendScriptSnippet(String line) {
    final current = _scriptController.text.trimRight();
    final next = current.isEmpty ? line : '$current\n$line';
    _scriptController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  Future<void> _submit() async {
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      switch (_kind) {
        case _ProposalComposerKind.alias:
          await widget.api.createTagAliasRequest(
            account: widget.account,
            antecedentName: _antecedentController.text,
            consequentName: _consequentController.text,
            reason: _reasonController.text,
          );
        case _ProposalComposerKind.implication:
          await widget.api.createTagImplicationRequest(
            account: widget.account,
            antecedentName: _antecedentController.text,
            consequentName: _consequentController.text,
            reason: _reasonController.text,
          );
        case _ProposalComposerKind.bulkUpdate:
          await widget.api.createBulkUpdateRequest(
            account: widget.account,
            title: _titleController.text,
            script: _scriptController.text,
            reason: _reasonController.text,
          );
        case _ProposalComposerKind.tagWiki:
          await widget.api.createTagWikiPage(
            account: widget.account,
            tagName: _antecedentController.text,
            body: _reasonController.text,
            editReason: _titleController.text,
          );
      }
      if (!mounted) return;
      Navigator.of(context).pop(_kind);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isSubmitting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not submit proposal: $e';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExpressiveHeaderBar(
              padding: EdgeInsets.zero,
              icon: Icons.new_releases_outlined,
              title: 'New Tag Proposal',
              trailing: [
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('proposal_kind_alias'),
                  label: const Text('Rename / Alias'),
                  selected: _kind == _ProposalComposerKind.alias,
                  onSelected: (_) =>
                      setState(() => _kind = _ProposalComposerKind.alias),
                ),
                ChoiceChip(
                  key: const ValueKey('proposal_kind_implication'),
                  label: const Text('Imply Parent Tag'),
                  selected: _kind == _ProposalComposerKind.implication,
                  onSelected: (_) =>
                      setState(() => _kind = _ProposalComposerKind.implication),
                ),
                ChoiceChip(
                  key: const ValueKey('proposal_kind_bur'),
                  label: const Text('Bulk Update'),
                  selected: _kind == _ProposalComposerKind.bulkUpdate,
                  onSelected: (_) =>
                      setState(() => _kind = _ProposalComposerKind.bulkUpdate),
                ),
                ChoiceChip(
                  key: const ValueKey('proposal_kind_wiki'),
                  label: const Text('New Tag Wiki'),
                  selected: _kind == _ProposalComposerKind.tagWiki,
                  onSelected: (_) =>
                      setState(() => _kind = _ProposalComposerKind.tagWiki),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_kind == _ProposalComposerKind.alias ||
                _kind == _ProposalComposerKind.implication) ...[
              TextField(
                key: const ValueKey('proposal_antecedent_field'),
                controller: _antecedentController,
                decoration: InputDecoration(
                  labelText: _kind == _ProposalComposerKind.alias
                      ? 'Current tag (old_name)'
                      : 'When this tag is added',
                  hintText: 'Spaces become underscores automatically',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proposal_consequent_field'),
                controller: _consequentController,
                decoration: InputDecoration(
                  labelText: _kind == _ProposalComposerKind.alias
                      ? 'Rename / merge into (new_name)'
                      : 'Also automatically add tag',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proposal_reason_field'),
                controller: _reasonController,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Reason (supports DText)',
                  hintText: 'Explain why this change improves tagging',
                  border: OutlineInputBorder(),
                ),
              ),
            ] else if (_kind == _ProposalComposerKind.bulkUpdate) ...[
              TextField(
                key: const ValueKey('proposal_title_field'),
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Proposal title',
                  hintText: 'e.g. Clean up wolf_ears aliases',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    label: const Text('+ alias'),
                    onPressed: () =>
                        _appendScriptSnippet('create alias old_tag -> new_tag'),
                  ),
                  ActionChip(
                    label: const Text('+ imply'),
                    onPressed: () => _appendScriptSnippet(
                      'create implication child_tag -> parent_tag',
                    ),
                  ),
                  ActionChip(
                    label: const Text('+ category'),
                    onPressed: () =>
                        _appendScriptSnippet('category tag_name -> species'),
                  ),
                  ActionChip(
                    label: const Text('+ mass update'),
                    onPressed: () =>
                        _appendScriptSnippet('mass update old_tag -> new_tag'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('proposal_script_field'),
                controller: _scriptController,
                minLines: 3,
                maxLines: 7,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFamily: 'monospace',
                ),
                decoration: const InputDecoration(
                  labelText: 'Bulk update script',
                  hintText: 'One command per line (create alias a -> b)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proposal_reason_field'),
                controller: _reasonController,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Reason (supports DText)',
                  border: OutlineInputBorder(),
                ),
              ),
            ] else ...[
              const ExpressiveBannerCard(
                tone: ExpressiveBannerTone.secondary,
                message: 'Tip: On e926 / e621, brand-new tags are created by adding them to a post. Create a Wiki page here to document what your new tag means for other taggers.',
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proposal_antecedent_field'),
                controller: _antecedentController,
                decoration: const InputDecoration(
                  labelText: 'New tag name',
                  hintText: 'e.g. fluffy_tail',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proposal_reason_field'),
                controller: _reasonController,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'Tag definition / usage guide (DText)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('proposal_title_field'),
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Edit summary (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              ExpressiveBannerCard(
                tone: ExpressiveBannerTone.error,
                message: _error!,
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('proposal_submit_button'),
                onPressed: _isSubmitting ? null : _submit,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded),
                label: Text(_isSubmitting ? 'Submitting…' : 'Submit proposal'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
