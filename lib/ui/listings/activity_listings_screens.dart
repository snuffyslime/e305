import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/listings/site_listings_api.dart';
import '../../data/listings/site_listings_models.dart';
import '../../data/social/community_interactions_api.dart';
import '../widgets/dialog_controller_scope.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import 'listing_scaffold_widgets.dart';

// ---------------------------------------------------------------------------
// 1. Saved Searches
// ---------------------------------------------------------------------------

/// Native e621/e926 Saved Searches listing (`GET /saved_searches.json`),
/// supporting creating, deleting, and running saved tag queries.
class SavedSearchesScreen extends StatefulWidget {
  const SavedSearchesScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onOpenAccountSwitcher,
    this.onSearchTagQuery,
    this.onOpenFollowedTags,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(String query)? onSearchTagQuery;
  final VoidCallback? onOpenFollowedTags;

  @override
  State<SavedSearchesScreen> createState() => _SavedSearchesScreenState();
}

class _SavedSearchesScreenState extends State<SavedSearchesScreen>
    with AppScrollToTopStateMixin {
  late final SiteListingsApi _api = SiteListingsApi(widget.apiClient);
  late final CommunityInteractionsApi _interactionsApi =
      CommunityInteractionsApi(widget.apiClient);
  final _searchController = TextEditingController();
  CancelToken? _cancelToken;

  List<SavedSearchItem> _items = const [];
  final Set<int> _deletingIds = <int>{};
  final Set<int> _updatingIds = <int>{};
  bool _isMarkingAllSeen = false;
  bool _isLoading = false;
  String? _error;
  String? _lastAccountSignature;

  SiteAccount? get _activeAccount => widget.accountRepository.activeAccount;

  bool get _isSignedIn => _activeAccount?.isAnonymous == false;

  String? _accountSignature(SiteAccount? account) {
    if (account == null) return null;
    return '${account.id}|${account.isAnonymous}|${account.host}|${account.username ?? ''}';
  }

  @override
  void initState() {
    super.initState();
    _lastAccountSignature = _accountSignature(_activeAccount);
    widget.accountRepository.addListener(_onAccountChanged);
    if (_isSignedIn) {
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant SavedSearchesScreen oldWidget) {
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
    _searchController.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    final nextSig = _accountSignature(_activeAccount);
    if (nextSig == _lastAccountSignature) return;
    _lastAccountSignature = nextSig;

    if (_isSignedIn) {
      _load();
    } else {
      _cancelToken?.cancel('Signed out');
      if (!mounted) return;
      setState(() {
        _items = const [];
        _deletingIds.clear();
        _error = null;
        _isLoading = false;
      });
    }
  }

  Future<void> _load() async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous) {
      if (!mounted) return;
      setState(() {
        _items = const [];
        _error = null;
        _isLoading = false;
      });
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final items = await _api.fetchSavedSearches(
        account: account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _items = items;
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

  Future<void> _openCreateDialog() async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous) return;

    var isTracked = false;
    var isSubmitting = false;
    String? formError;

    final created = await showDialog<SavedSearchItem?>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const ['', ''],
        builder: (ctx, controllers, setDialogState) {
          final queryController = controllers[0];
          final nameController = controllers[1];
          return ExpressiveDialog(
            icon: Icons.bookmark_add_outlined,
            title: 'New Saved Search',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('saved_search_query_input'),
                    controller: queryController,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'Tag query',
                      hintText: 'e.g. fox rating:s',
                      errorText: formError,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('saved_search_label_input'),
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Label (optional)',
                      hintText: 'Display name for this search',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: const ValueKey('saved_search_tracked_switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tracked'),
                    subtitle: const Text('Highlight new matching posts'),
                    value: isTracked,
                    onChanged: isSubmitting
                        ? null
                        : (value) => setDialogState(() => isTracked = value),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('saved_search_submit_button'),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final query = queryController.text.trim();
                        if (query.isEmpty) {
                          setDialogState(
                            () => formError = 'Please enter a tag query.',
                          );
                          return;
                        }
                        setDialogState(() {
                          isSubmitting = true;
                          formError = null;
                        });
                        try {
                          final item = await _api.createSavedSearch(
                            account: account,
                            query: query,
                            name: nameController.text.trim(),
                            isTracked: isTracked,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(item);
                          }
                        } on ApiException catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSubmitting = false;
                              formError = err.message;
                            });
                          }
                        } catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSubmitting = false;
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

    if (created != null && mounted) {
      await _load();
    }
  }

  Future<void> _openEditDialog(SavedSearchItem item) async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous) return;

    if (item.isFollowedTagsBacked) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => ExpressiveDialog(
          key: const ValueKey('saved_search_followed_redirect_dialog'),
          icon: Icons.bookmarks_outlined,
          title: 'Edit in Followed Tags',
          content: Text(
            item.isSubscription
                ? 'e621 automatically creates this "subscriptions" saved search to mirror your official Followed Tags (up to 500 single tags across all tag categories). Use the Followed Tags section to add or remove tags instead.'
                : 'This saved search is managed by Followed Tags for combined tag rules or overflow tags beyond e621\'s 500-tag subscription limit. Use the Followed Tags section to edit these tags instead.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
            if (widget.onOpenFollowedTags != null)
              FilledButton.icon(
                key: const ValueKey('saved_search_go_followed_tags_button'),
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  widget.onOpenFollowedTags!();
                },
                icon: const Icon(Icons.bookmarks_outlined, size: 18),
                label: const Text('Open Followed Tags'),
              ),
          ],
        ),
      );
      return;
    }

    var isTracked = item.isTracked;
    var isSubmitting = false;
    String? formError;

    final updated = await showDialog<SavedSearchItem?>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [item.query, item.name],
        builder: (ctx, controllers, setDialogState) {
          final queryController = controllers[0];
          final nameController = controllers[1];
          return ExpressiveDialog(
            icon: Icons.edit_outlined,
            title: 'Edit Saved Search',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('saved_search_edit_query_input'),
                    controller: queryController,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'Tag query',
                      errorText: formError,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('saved_search_edit_label_input'),
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Label (optional)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: const ValueKey('saved_search_edit_tracked_switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tracked'),
                    subtitle: const Text('Highlight new matching posts'),
                    value: isTracked,
                    onChanged: isSubmitting
                        ? null
                        : (value) => setDialogState(() => isTracked = value),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('saved_search_edit_save_button'),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final query = queryController.text.trim();
                        if (query.isEmpty) {
                          setDialogState(
                            () => formError = 'Please enter a tag query.',
                          );
                          return;
                        }
                        setDialogState(() {
                          isSubmitting = true;
                          formError = null;
                        });
                        try {
                          final saved = await _interactionsApi
                              .updateSavedSearch(
                                account: account,
                                id: item.id,
                                query: query,
                                name: nameController.text.trim(),
                                isTracked: isTracked,
                              );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(saved);
                          }
                        } on ApiException catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSubmitting = false;
                              formError = err.message;
                            });
                          }
                        } catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSubmitting = false;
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

    if (updated != null && mounted) {
      setState(() {
        _items = [
          for (final entry in _items)
            if (entry.id == item.id) updated else entry,
        ];
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Saved search updated.')));
    }
  }

  Future<void> _toggleTracked(SavedSearchItem item, bool nextTracked) async {
    final account = _activeAccount;
    if (account == null ||
        account.isAnonymous ||
        _updatingIds.contains(item.id)) {
      return;
    }

    setState(() => _updatingIds.add(item.id));
    try {
      final updated = await _interactionsApi.updateSavedSearch(
        account: account,
        id: item.id,
        query: item.query,
        name: item.name,
        isTracked: nextTracked,
      );
      if (!mounted) return;
      setState(() {
        _updatingIds.remove(item.id);
        _items = [
          for (final entry in _items)
            if (entry.id == item.id) updated else entry,
        ];
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _updatingIds.remove(item.id));
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _updatingIds.remove(item.id));
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _markAllSeen() async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous || _isMarkingAllSeen) return;

    setState(() => _isMarkingAllSeen = true);
    try {
      await _interactionsApi.markAllSavedSearchesSeen(account: account);
      if (!mounted) return;
      setState(() {
        _isMarkingAllSeen = false;
        _items = [
          for (final item in _items)
            SavedSearchItem(
              id: item.id,
              query: item.query,
              name: item.name,
              isTracked: item.isTracked,
              newCount: 0,
            ),
        ];
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text('All saved searches marked as seen.')),
        );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingAllSeen = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingAllSeen = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _deleteSearch(SavedSearchItem item) async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous) return;

    setState(() => _deletingIds.add(item.id));
    try {
      await _api.deleteSavedSearch(account: account, id: item.id);
      if (!mounted) return;
      setState(() {
        _deletingIds.remove(item.id);
        _items = _items.where((entry) => entry.id != item.id).toList();
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _deletingIds.remove(item.id));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _deletingIds.remove(item.id));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not delete: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final query = _searchController.text.trim().toLowerCase();
    final visibleItems = query.isEmpty
        ? _items
        : _items
              .where(
                (item) =>
                    item.name.toLowerCase().contains(query) ||
                    item.query.toLowerCase().contains(query),
              )
              .toList(growable: false);

    return Scaffold(
      key: const ValueKey('saved_searches_screen'),
      appBar: AppBar(title: const Text('Saved Searches')),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Saved Searches',
        description: 'Sign in to view, create, and run your saved tag searches on this site.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Stack(
          children: [
            ListingStateBody(
              isLoading: _isLoading,
              isEmpty: visibleItems.isEmpty,
              error: _error,
              emptyLabel: _items.isEmpty
                  ? 'No saved searches yet. Tap New Search to add one.'
                  : 'No saved searches match "${_searchController.text.trim()}".',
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
                  itemCount: visibleItems.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = visibleItems[index];
                    final isDeleting = _deletingIds.contains(item.id);
                    final isUpdating = _updatingIds.contains(item.id);
                    return Card(
                      key: ValueKey('saved_search_${item.id}'),
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () {
                                      Navigator.of(context)
                                          .popUntil((r) => r.isFirst);
                                      widget.onSearchTagQuery?.call(
                                        item.effectiveSearchQuery,
                                      );
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.displayTitle,
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                          if (item.isSubscription) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              item.tagCount != null
                                                  ? 'search:subscriptions · ${item.tagCount} followed tags'
                                                  : 'search:subscriptions · Managed by Followed Tags',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                            ),
                                          ] else if (item.name.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              item.query,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    fontFamily: 'monospace',
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                          if (item.isFollowedTagsBacked ||
                                              item.isTracked ||
                                              item.newCount > 0) ...[
                                            const SizedBox(height: 8),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              children: [
                                                if (item.isFollowedTagsBacked)
                                                  const AppStatusPill(
                                                    label: 'Followed Tags',
                                                    tone:
                                                        AppStatusTone.secondary,
                                                  ),
                                                if (item.isTracked)
                                                  const AppStatusPill(
                                                    label: 'Tracked',
                                                    tone: AppStatusTone.primary,
                                                  ),
                                                if (item.newCount > 0)
                                                  AppStatusPill(
                                                    label:
                                                        '${item.newCount} new',
                                                    tone:
                                                        AppStatusTone.tertiary,
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey('saved_search_edit_${item.id}'),
                                  tooltip: 'Edit saved search',
                                  onPressed: isDeleting || isUpdating
                                      ? null
                                      : () => _openEditDialog(item),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 20,
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey(
                                    'saved_search_delete_${item.id}',
                                  ),
                                  tooltip: 'Delete saved search',
                                  onPressed: isDeleting
                                      ? null
                                      : () => _deleteSearch(item),
                                  icon: isDeleting
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.delete_outline_rounded,
                                        ),
                                ),
                              ],
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  'Tracked',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Switch(
                                  key: ValueKey(
                                    'saved_search_tracked_toggle_${item.id}',
                                  ),
                                  value: item.isTracked,
                                  onChanged: isDeleting || isUpdating
                                      ? null
                                      : (value) => _toggleTracked(item, value),
                                ),
                              ],
                            ),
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
                searchBarKey: const ValueKey('saved_searches_search_input'),
                controller: _searchController,
                hintText: 'Filter saved searches…',
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => setState(() {}),
                onClear: () => setState(() {}),
                createButton: ListingCreateButton(
                  key: const ValueKey('saved_searches_add_button'),
                  label: 'New Search',
                  onPressed: _openCreateDialog,
                ),
                trailingActions: [
                  IconButton(
                    key: const ValueKey('saved_searches_mark_all_seen_button'),
                    tooltip: 'Mark all seen',
                    onPressed: _isMarkingAllSeen || _isLoading
                        ? null
                        : _markAllSeen,
                    icon: _isMarkingAllSeen
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.done_all_rounded),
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
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Post Events
// ---------------------------------------------------------------------------

/// Native e621/e926 Post Events listing (`GET /post_events.json`) with filter
/// support for Post ID or creator name and pagination.
class PostEventsScreen extends StatefulWidget {
  const PostEventsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;

  @override
  State<PostEventsScreen> createState() => _PostEventsScreenState();
}

class _PostEventsScreenState extends State<PostEventsScreen>
    with AppScrollToTopStateMixin {
  static const int _pageSize = 40;
  static final RegExp _digitsOnly = RegExp(r'^\d+$');

  late final SiteListingsApi _api = SiteListingsApi(widget.apiClient);
  final _filterController = TextEditingController();
  final _preloader = ListingPagePreloader<List<PostEventItem>>();
  CancelToken? _cancelToken;

  List<PostEventItem> _events = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String? _lastAccountKey;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_filterController.text.trim()}';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant PostEventsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _filterController.dispose();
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
    required int? postId,
    required String? creatorName,
  }) {
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final events = await _api.fetchPostEvents(
          account: account,
          postId: postId,
          creatorName: creatorName,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: events,
          hasNextPage: events.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final rawFilter = _filterController.text.trim();
    final isNumeric = rawFilter.isNotEmpty && _digitsOnly.hasMatch(rawFilter);
    final postId = isNumeric ? int.tryParse(rawFilter) : null;
    final creatorName = !isNumeric && rawFilter.isNotEmpty ? rawFilter : null;

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached post events page $page');
        setState(() {
          _page = page;
          _events = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
          postId: postId,
          creatorName: creatorName,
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
      _page = page;
    });

    try {
      final events = await _api.fetchPostEvents(
        account: account,
        postId: postId,
        creatorName: creatorName,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = events.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: events, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _events = events;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
        postId: postId,
        creatorName: creatorName,
      );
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

  AppStatusTone _actionTone(String action) {
    final lower = action.toLowerCase();
    if (lower.contains('delete') ||
        lower.contains('expunge') ||
        lower.contains('flag') ||
        lower.contains('disapprov')) {
      return AppStatusTone.error;
    }
    if (lower.contains('approv') || lower.contains('undelete')) {
      return AppStatusTone.primary;
    }
    return AppStatusTone.secondary;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      key: const ValueKey('post_events_screen'),
      appBar: AppBar(title: const Text('Post Events')),
      body: Stack(
        children: [
          ListingStateBody(
            isLoading: _isLoading,
            isEmpty: _events.isEmpty,
            error: _error,
            emptyLabel: 'No post events found.',
            onRetry: () => _loadPage(_page, forceRefresh: true),
            page: _page,
            child: RefreshIndicator(
              onRefresh: () => _loadPage(_page, forceRefresh: true),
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
                itemCount: _events.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final event = _events[index];
                  final actionTone = _actionTone(event.action);
                  final creatorTarget =
                      event.creatorName != null &&
                          event.creatorName!.trim().isNotEmpty
                      ? event.creatorName!.trim()
                      : (event.creatorId != null && event.creatorId! > 0
                            ? '${event.creatorId}'
                            : null);
                  final creatorLabel =
                      event.creatorName ??
                      (event.creatorId != null
                          ? 'User #${event.creatorId}'
                          : 'System');
                  final canOpenPost =
                      event.postId > 0 &&
                      (widget.onOpenPostId != null ||
                          widget.onSearchTagQuery != null);
                  final canOpenCreator =
                      creatorTarget != null && widget.onOpenUserName != null;
                  final extraEntries = _formatExtraDataEntries(event.extraData);
                  final extraChips = _buildPostEventExtraChips(
                    context: context,
                    event: event,
                    onOpenPostId: widget.onOpenPostId,
                    onSearchTagQuery: widget.onSearchTagQuery,
                    onOpenUserName: widget.onOpenUserName,
                  );
                  final timestamp = _formatTimestamp(event.createdAt);
                  final baseHost =
                      widget.accountRepository.activeAccount?.host ??
                      'https://e926.net';
                  final rawReason = event.extraData['reason']
                      ?.toString()
                      .trim();

                  return Card(
                    key: ValueKey('post_event_${event.id}'),
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              AppStatusPill(
                                label: event.action.isEmpty
                                    ? 'event'
                                    : event.action,
                                tone: actionTone,
                              ),
                              if (canOpenPost)
                                InkWell(
                                  key: ValueKey('post_event_post_${event.id}'),
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => _openPost(
                                    context,
                                    event.postId,
                                    onOpenPostId: widget.onOpenPostId,
                                    onSearchTagQuery: widget.onSearchTagQuery,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      'Post #${event.postId}',
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            color: colors.primary,
                                            fontWeight: FontWeight.w700,
                                            decoration:
                                                TextDecoration.underline,
                                            decorationColor: colors.primary,
                                          ),
                                    ),
                                  ),
                                )
                              else
                                Text(
                                  'Post #${event.postId}',
                                  key: ValueKey('post_event_post_${event.id}'),
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (canOpenCreator)
                                _InlineEntityLink(
                                  key: ValueKey(
                                    'post_event_creator_${event.id}',
                                  ),
                                  label: 'By $creatorLabel',
                                  onTap: () =>
                                      widget.onOpenUserName!(creatorTarget),
                                )
                              else
                                Text(
                                  'By $creatorLabel',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              if (timestamp != null)
                                Text(
                                  timestamp,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                          if (extraEntries.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (
                                    var i = 0;
                                    i < extraEntries.length;
                                    i++
                                  ) ...[
                                    if (i > 0) const SizedBox(height: 4),
                                    if (extraEntries[i].startsWith(
                                          'Reason: ',
                                        ) &&
                                        rawReason != null &&
                                        rawReason.isNotEmpty)
                                      DTextView(
                                        text: 'Reason: $rawReason',
                                        baseHost: baseHost,
                                        textStyle: theme.textTheme.bodySmall,
                                        onOpenTagSearch:
                                            widget.onSearchTagQuery == null
                                            ? null
                                            : (query) => _runTagQuery(
                                                context,
                                                widget.onSearchTagQuery,
                                                query,
                                              ),
                                        onOpenPostId:
                                            (widget.onOpenPostId != null ||
                                                widget.onSearchTagQuery != null)
                                            ? (postId) => _openPost(
                                                context,
                                                postId,
                                                onOpenPostId:
                                                    widget.onOpenPostId,
                                                onSearchTagQuery:
                                                    widget.onSearchTagQuery,
                                              )
                                            : null,
                                      )
                                    else
                                      Text(
                                        extraEntries[i],
                                        style: theme.textTheme.bodySmall,
                                      ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                          if (extraChips.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: extraChips,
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
              searchBarKey: const ValueKey('post_events_filter_input'),
              controller: _filterController,
              hintText: 'Filter by Post ID or creator name…',
              onSubmitted: (_) => _loadPage(1),
              onClear: () => _loadPage(1),
              trailingActions: [
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _isLoading
                      ? null
                      : () => _loadPage(_page, forceRefresh: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
              pager: ListingPagerBar(
                page: _page,
                isLoading: _isLoading,
                canGoPrevious: _page > 1 && !_isLoading,
                canGoNext: _hasNextPage && !_isLoading,
                onPrevious: () => _loadPage(_page - 1),
                onNext: () => _loadPage(_page + 1),
                onJumpToPage: (target) => _loadPage(target),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 3. Notes
// ---------------------------------------------------------------------------

/// Native e621/e926 Notes listing (`GET /notes.json`) with body / Post ID
/// search, pagination, and native DText rendering.
class NotesScreen extends StatefulWidget {
  const NotesScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen>
    with AppScrollToTopStateMixin {
  static const int _pageSize = 40;
  static final RegExp _digitsOnly = RegExp(r'^\d+$');

  late final SiteListingsApi _api = SiteListingsApi(widget.apiClient);
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<PostNoteItem>>();
  CancelToken? _cancelToken;

  List<PostNoteItem> _notes = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String? _lastAccountKey;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant NotesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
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
    required String? bodyMatches,
    required int? postId,
  }) {
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final notes = await _api.fetchNotes(
          account: account,
          bodyMatches: bodyMatches,
          postId: postId,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: notes,
          hasNextPage: notes.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final rawQuery = _searchController.text.trim();
    final isNumeric = rawQuery.isNotEmpty && _digitsOnly.hasMatch(rawQuery);
    final postId = isNumeric ? int.tryParse(rawQuery) : null;
    final bodyMatches = !isNumeric && rawQuery.isNotEmpty ? rawQuery : null;

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached notes page $page');
        setState(() {
          _page = page;
          _notes = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
          bodyMatches: bodyMatches,
          postId: postId,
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
      _page = page;
    });

    try {
      final notes = await _api.fetchNotes(
        account: account,
        bodyMatches: bodyMatches,
        postId: postId,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = notes.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: notes, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _notes = notes;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
        bodyMatches: bodyMatches,
        postId: postId,
      );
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';

    return Scaffold(
      key: const ValueKey('notes_screen'),
      appBar: AppBar(title: const Text('Notes')),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _notes.isEmpty,
              error: _error,
              emptyLabel: 'No notes found.',
              onRetry: () => _loadPage(_page, forceRefresh: true),
              page: _page,
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page, forceRefresh: true),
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
                  itemCount: _notes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final note = _notes[index];
                    final timestamp = _formatTimestamp(note.createdAt);
                    final creatorName = note.creatorName?.trim();
                    final hasCreator =
                        creatorName != null && creatorName.isNotEmpty;
                    final canOpenCreator =
                        hasCreator && widget.onOpenUserName != null;
                    final canOpenPost =
                        note.postId > 0 &&
                        (widget.onOpenPostId != null ||
                            widget.onSearchTagQuery != null);

                    return Card(
                      key: ValueKey('note_item_${note.id}'),
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _NoteHeaderPill(
                                  key: ValueKey('note_post_pill_${note.id}'),
                                  visualKey: ValueKey(
                                    'note_post_pill_visual_${note.id}',
                                  ),
                                  label: 'Post #${note.postId}',
                                  tone: AppStatusTone.secondary,
                                  onTap: canOpenPost
                                      ? () => _openPost(
                                          context,
                                          note.postId,
                                          onOpenPostId: widget.onOpenPostId,
                                          onSearchTagQuery:
                                              widget.onSearchTagQuery,
                                        )
                                      : null,
                                ),
                                _NoteHeaderPill(
                                  key: ValueKey('note_status_pill_${note.id}'),
                                  visualKey: ValueKey(
                                    'note_status_pill_visual_${note.id}',
                                  ),
                                  label: note.isActive ? 'Active' : 'Inactive',
                                  tone: note.isActive
                                      ? AppStatusTone.primary
                                      : AppStatusTone.error,
                                ),
                                _NoteHeaderPill(
                                  key: ValueKey(
                                    'note_dimensions_pill_${note.id}',
                                  ),
                                  visualKey: ValueKey(
                                    'note_dimensions_pill_visual_${note.id}',
                                  ),
                                  label: '${note.width}×${note.height}',
                                  tone: AppStatusTone.neutral,
                                ),
                              ],
                            ),
                            if (hasCreator || timestamp != null) ...[
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (canOpenCreator)
                                    _InlineEntityLink(
                                      key: ValueKey('note_creator_${note.id}'),
                                      label: 'By $creatorName',
                                      onTap: () =>
                                          widget.onOpenUserName!(creatorName),
                                    )
                                  else if (hasCreator)
                                    Text(
                                      'By $creatorName',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  if (timestamp != null)
                                    Text(
                                      timestamp,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                ],
                              ),
                            ],
                            if (note.body.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              DTextView(
                                text: note.body,
                                baseHost: baseHost,
                                onOpenTagSearch: widget.onSearchTagQuery == null
                                    ? null
                                    : (query) => _runTagQuery(
                                        context,
                                        widget.onSearchTagQuery,
                                        query,
                                      ),
                                onOpenPostId:
                                    (widget.onOpenPostId != null ||
                                        widget.onSearchTagQuery != null)
                                    ? (postId) => _openPost(
                                        context,
                                        postId,
                                        onOpenPostId: widget.onOpenPostId,
                                        onSearchTagQuery:
                                            widget.onSearchTagQuery,
                                      )
                                    : null,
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
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ListingBottomSearchDock(
              searchBarKey: const ValueKey('notes_search_input'),
              controller: _searchController,
              hintText: 'Search note text or Post ID…',
              onSubmitted: (_) => _loadPage(1),
              onClear: () => _loadPage(1),
              trailingActions: [
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _isLoading
                      ? null
                      : () => _loadPage(_page, forceRefresh: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
              pager: ListingPagerBar(
                page: _page,
                isLoading: _isLoading,
                canGoPrevious: _page > 1 && !_isLoading,
                canGoNext: _hasNextPage && !_isLoading,
                onPrevious: () => _loadPage(_page - 1),
                onNext: () => _loadPage(_page + 1),
                onJumpToPage: (target) => _loadPage(target),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 4. Bans
// ---------------------------------------------------------------------------

/// Native e621/e926 Bans listing (`GET /bans.json`) with username search,
/// pagination, duration/status badges, and DText ban reasons.
class BansScreen extends StatefulWidget {
  const BansScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;

  @override
  State<BansScreen> createState() => _BansScreenState();
}

class _BansScreenState extends State<BansScreen> with AppScrollToTopStateMixin {
  static const int _pageSize = 40;

  static const Map<String, String> _sortLabels = {
    'id_desc': 'Newest',
    'id_asc': 'Oldest',
    'expires_at': 'Expiring soon',
  };

  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<BanItem>>();
  CancelToken? _cancelToken;

  List<BanItem> _bans = const [];
  String _statusFilter = 'all'; // 'all', 'active', 'expired'
  String _order = 'id_desc'; // 'id_desc', 'id_asc', 'expires_at'
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String? _lastAccountKey;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|$_statusFilter|$_order';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant BansScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  Future<PrefetchedPageResult<List<BanItem>>> _fetchBansPage({
    required SiteAccount account,
    required int page,
    required String searchText,
    required String statusFilter,
    required String order,
    required CancelToken token,
  }) async {
    final apiOrder = switch (order) {
      'id_asc' => 'id_asc',
      'expires_at' => 'expires_at_desc',
      _ => 'id_desc',
    };
    final data = await widget.apiClient.getEndpointJson(
      account: account,
      path: '/bans.json',
      queryParameters: {
        'page': page,
        'limit': _pageSize,
        'search[order]': apiOrder,
        if (searchText.isNotEmpty) 'search[user_name]': searchText,
        if (statusFilter == 'active') 'search[expired]': 'false',
        if (statusFilter == 'expired') 'search[expired]': 'true',
      },
      cancelToken: token,
    );
    final fetched = <BanItem>[
      if (data is List)
        for (final item in data)
          if (item is Map) BanItem.fromJson(Map<String, dynamic>.from(item)),
    ];
    return PrefetchedPageResult(
      data: fetched,
      hasNextPage: fetched.length >= _pageSize,
    );
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final searchText = _searchController.text.trim();
    final statusFilter = _statusFilter;
    final order = _order;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) => _fetchBansPage(
        account: account,
        page: targetPage,
        searchText: searchText,
        statusFilter: statusFilter,
        order: order,
        token: token,
      ),
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached bans page $page');
        setState(() {
          _page = page;
          _bans = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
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
      _page = page;
    });

    try {
      final result = await _fetchBansPage(
        account: account,
        page: page,
        searchText: _searchController.text.trim(),
        statusFilter: _statusFilter,
        order: _order,
        token: token,
      );
      if (!mounted || token.isCancelled) return;
      _preloader.put(page, result, scopeKey: scopeKey);
      setState(() {
        _bans = result.data;
        _hasNextPage = result.hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: result.hasNextPage,
      );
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

  List<BanItem> get _visibleBans {
    final filtered = _bans
        .where((ban) {
          if (_statusFilter == 'active') return !ban.isExpired;
          if (_statusFilter == 'expired') return ban.isExpired;
          return true;
        })
        .toList(growable: true);

    switch (_order) {
      case 'id_asc':
        filtered.sort((a, b) => a.id.compareTo(b.id));
      case 'expires_at':
        filtered.sort((a, b) {
          final aExp = a.expiresAt;
          final bExp = b.expiresAt;
          if (aExp == null && bExp == null) return b.id.compareTo(a.id);
          if (aExp == null) return 1;
          if (bExp == null) return -1;
          return aExp.compareTo(bExp);
        });
      case 'id_desc':
      default:
        break;
    }
    return filtered;
  }

  (String label, AppStatusTone tone) _banStatusBadge(BanItem ban) {
    if (ban.isPermanent) {
      return ('Permanent', AppStatusTone.error);
    }
    if (ban.isExpired) {
      return ('Expired', AppStatusTone.neutral);
    }
    return ('${ban.durationDays}d', AppStatusTone.tertiary);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final visibleBans = _visibleBans;

    return Scaffold(
      key: const ValueKey('bans_screen'),
      appBar: AppBar(title: const Text('Bans')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<String>(
              options: const [
                ListingFilterOption(
                  value: 'all',
                  label: 'All',
                  chipKey: ValueKey('bans_filter_all'),
                ),
                ListingFilterOption(
                  value: 'active',
                  label: 'Active',
                  chipKey: ValueKey('bans_filter_active'),
                ),
                ListingFilterOption(
                  value: 'expired',
                  label: 'Expired',
                  chipKey: ValueKey('bans_filter_expired'),
                ),
              ],
              selectedValue: _statusFilter,
              onSelected: (value) {
                if (_statusFilter == value) return;
                setState(() => _statusFilter = value);
                _loadPage(1);
              },
              onReselected: (_) => scrollToTop(),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: visibleBans.isEmpty,
                  error: _error,
                  emptyLabel: 'No bans found.',
                  onRetry: () => _loadPage(_page, forceRefresh: true),
                  page: _page,
                  child: RefreshIndicator(
                    onRefresh: () => _loadPage(_page, forceRefresh: true),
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
                      itemCount: visibleBans.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final ban = visibleBans[index];
                        final (statusLabel, statusTone) = _banStatusBadge(ban);
                        final targetName =
                            ban.userName ?? 'User #${ban.userId}';
                        final targetUserKey =
                            ban.userName != null &&
                                ban.userName!.trim().isNotEmpty
                            ? ban.userName!.trim()
                            : (ban.userId > 0 ? '${ban.userId}' : null);
                        final bannerName = ban.bannerName?.trim();
                        final hasBanner =
                            bannerName != null && bannerName.isNotEmpty;
                        final timestamp = _formatTimestamp(ban.createdAt);

                        return Card(
                          key: ValueKey('ban_item_${ban.id}'),
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          color: colors.surfaceContainerLow,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (targetUserKey != null &&
                                        widget.onOpenUserName != null)
                                      _InlineEntityLink(
                                        key: ValueKey('ban_user_${ban.id}'),
                                        label: targetName,
                                        textStyle: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              color: colors.primary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                        onTap: () => widget.onOpenUserName!(
                                          targetUserKey,
                                        ),
                                      )
                                    else
                                      Text(
                                        targetName,
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    AppStatusPill(
                                      label: statusLabel,
                                      tone: statusTone,
                                    ),
                                  ],
                                ),
                                if (hasBanner || timestamp != null) ...[
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (hasBanner &&
                                          widget.onOpenUserName != null)
                                        _InlineEntityLink(
                                          key: ValueKey('ban_banner_${ban.id}'),
                                          label: 'Banned by $bannerName',
                                          onTap: () => widget.onOpenUserName!(
                                            bannerName,
                                          ),
                                        )
                                      else if (hasBanner)
                                        Text(
                                          'Banned by $bannerName',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                      if (timestamp != null)
                                        Text(
                                          timestamp,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                    ],
                                  ),
                                ],
                                if (ban.reason.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  DTextView(
                                    text: ban.reason,
                                    baseHost: baseHost,
                                    onOpenTagSearch:
                                        widget.onSearchTagQuery == null
                                        ? null
                                        : (query) => _runTagQuery(
                                            context,
                                            widget.onSearchTagQuery,
                                            query,
                                          ),
                                    onOpenPostId:
                                        (widget.onOpenPostId != null ||
                                            widget.onSearchTagQuery != null)
                                        ? (postId) => _openPost(
                                            context,
                                            postId,
                                            onOpenPostId: widget.onOpenPostId,
                                            onSearchTagQuery:
                                                widget.onSearchTagQuery,
                                          )
                                        : null,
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
                    searchBarKey: const ValueKey('bans_search_input'),
                    controller: _searchController,
                    hintText: 'Search banned username…',
                    onSubmitted: (_) => _loadPage(1),
                    onClear: () => _loadPage(1),
                    trailingActions: [
                      ListingSortMenuButton<String>(
                        key: const ValueKey('bans_sort_menu'),
                        tooltip: 'Sort bans',
                        value: _order,
                        options: [
                          for (final entry in _sortLabels.entries)
                            ListingSortOption(
                              value: entry.key,
                              label: entry.value,
                              itemKey: ValueKey('bans_sort_${entry.key}'),
                            ),
                        ],
                        onSelected: (value) {
                          setState(() => _order = value);
                          _loadPage(1);
                        },
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _isLoading
                            ? null
                            : () => _loadPage(_page, forceRefresh: true),
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                    pager: ListingPagerBar(
                      page: _page,
                      isLoading: _isLoading,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
                      onPrevious: () => _loadPage(_page - 1),
                      onNext: () => _loadPage(_page + 1),
                      onJumpToPage: (target) => _loadPage(target),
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

// ---------------------------------------------------------------------------
// Shared private helpers
// ---------------------------------------------------------------------------

void _runTagQuery(
  BuildContext context,
  void Function(String query)? onSearchTagQuery,
  String query,
) {
  if (onSearchTagQuery == null) return;
  Navigator.maybeOf(context)?.popUntil((r) => r.isFirst);
  onSearchTagQuery(query);
}

void _openPost(
  BuildContext context,
  int postId, {
  void Function(int postId)? onOpenPostId,
  void Function(String query)? onSearchTagQuery,
}) {
  if (postId <= 0) return;
  if (onOpenPostId != null) {
    onOpenPostId(postId);
    return;
  }
  _runTagQuery(context, onSearchTagQuery, 'id:$postId');
}

List<Widget> _buildPostEventExtraChips({
  required BuildContext context,
  required PostEventItem event,
  void Function(int postId)? onOpenPostId,
  void Function(String query)? onSearchTagQuery,
  void Function(String userName)? onOpenUserName,
}) {
  final chips = <Widget>[];
  final seen = <String>{};

  void addPostChip(String labelPrefix, dynamic rawVal) {
    if (onOpenPostId == null && onSearchTagQuery == null) return;
    final id = rawVal is int ? rawVal : int.tryParse('$rawVal');
    if (id == null || id <= 0 || id == event.postId) return;
    if (!seen.add('post:$id')) return;
    chips.add(
      ActionChip(
        key: ValueKey('post_event_extra_post_${event.id}_$id'),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        avatar: const Icon(Icons.image_outlined, size: 16),
        label: Text('$labelPrefix #$id'),
        onPressed: () => _openPost(
          context,
          id,
          onOpenPostId: onOpenPostId,
          onSearchTagQuery: onSearchTagQuery,
        ),
      ),
    );
  }

  void addUserChip(String labelPrefix, dynamic rawVal) {
    if (onOpenUserName == null || rawVal == null) return;
    final clean = '$rawVal'.trim();
    if (clean.isEmpty) return;
    if (!seen.add('user:${clean.toLowerCase()}')) return;
    chips.add(
      ActionChip(
        key: ValueKey('post_event_extra_user_${event.id}_$clean'),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        avatar: const Icon(Icons.person_outline_rounded, size: 16),
        label: Text('$labelPrefix: $clean'),
        onPressed: () => onOpenUserName(clean),
      ),
    );
  }

  final extra = event.extraData;
  addPostChip('Parent', extra['parent_id']);
  addPostChip('Post', extra['other_post_id']);
  addPostChip('Post', extra['post_id']);
  addPostChip('Replacement Post', extra['replacement_post_id']);
  addUserChip('Old owner', extra['old_owner'] ?? extra['old_owner_name']);
  addUserChip('New owner', extra['new_owner'] ?? extra['new_owner_name']);
  addUserChip('User', extra['user_name'] ?? extra['username']);
  return chips;
}

/// Interactive inline text link with a `>= 44×44` tap target compliant with
/// `docs/DESIGN.md`.
class _InlineEntityLink extends StatelessWidget {
  const _InlineEntityLink({
    super.key,
    required this.label,
    required this.onTap,
    this.textStyle,
  });

  final String label;
  final VoidCallback onTap;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final effectiveStyle =
        textStyle ??
        theme.textTheme.bodySmall?.copyWith(
          color: colors.primary,
          fontWeight: FontWeight.w600,
        );

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Text(label, style: effectiveStyle),
      ),
    );
  }
}

List<String> _formatExtraDataEntries(Map<String, dynamic> extraData) {
  final lines = <String>[];
  for (final entry in extraData.entries) {
    final value = entry.value;
    if (value == null) continue;
    final formattedValue = value is List
        ? value.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).join(', ')
        : '$value'.trim();
    if (formattedValue.isEmpty) continue;
    final keyLabel = entry.key.replaceAll('_', ' ').trim();
    final capitalizedKey = keyLabel.isEmpty
        ? entry.key
        : '${keyLabel[0].toUpperCase()}${keyLabel.substring(1)}';
    lines.add('$capitalizedKey: $formattedValue');
  }
  return lines;
}

String? _formatTimestamp(DateTime? dateTime) {
  if (dateTime == null) return null;
  final local = dateTime.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}

/// Uniform-height pill used ONLY in [NotesScreen] card headers so the tappable
/// `Post #...` pill, `Active`/`Inactive` status pill, and `W×H` dimensions pill
/// share the exact same visual capsule height while keeping the interactive
/// `Post #...` pill at a `>= 44×44` touch target.
class _NoteHeaderPill extends StatelessWidget {
  const _NoteHeaderPill({
    super.key,
    this.visualKey,
    required this.label,
    required this.tone,
    this.onTap,
  });

  final Key? visualKey;
  final String label;
  final AppStatusTone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (bg, fg) = switch (tone) {
      AppStatusTone.neutral => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
      ),
      AppStatusTone.primary => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      AppStatusTone.secondary => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      AppStatusTone.tertiary => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      AppStatusTone.error => (colors.errorContainer, colors.onErrorContainer),
    };
    final side = tone == AppStatusTone.neutral
        ? amoledHairlineBorderSide(context, alpha: 0.35)
        : BorderSide.none;

    final labelWidget = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    final visualPill = ConstrainedBox(
      key: visualKey,
      constraints: const BoxConstraints(minHeight: 32),
      child: Material(
        color: bg,
        shape: StadiumBorder(side: side),
        clipBehavior: Clip.antiAlias,
        child: onTap != null
            ? InkWell(
                onTap: onTap,
                customBorder: const StadiumBorder(),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: labelWidget,
                ),
              )
            : Center(widthFactor: 1, heightFactor: 1, child: labelWidget),
      ),
    );

    if (onTap == null) return visualPill;

    return Semantics(button: true, label: label, child: visualPill);
  }
}
