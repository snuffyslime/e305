import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/posts/post_history_flag_replacement_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/expressive_ui.dart';

/// Opens an adaptive Material 3 modal sheet showing the color-coded edit diff
/// timeline for [postId], with 1-tap Undo, Revert, and Admin Hide/Unhide.
///
/// Returns `true` if a mutation (undo or revert) succeeded during the session.
Future<bool?> showPostVersionsSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int postId,
  PostHistoryFlagReplacementApi? api,
  bool isAdmin = false,
  int pageSize = 40,
  void Function(String tag)? onTapTag,
  void Function(int postId)? onOpenPostId,
  void Function(String username)? onOpenUser,
  VoidCallback? onPostMutated,
}) {
  return showAdaptiveModalSheet<bool>(
    context: context,
    bottomSheetHeightFactor: 0.88,
    builder: (sheetContext) => _PostVersionsSheetBody(
      api: api ?? PostHistoryFlagReplacementApi(apiClient),
      account: account,
      postId: postId,
      isAdmin: isAdmin,
      pageSize: pageSize,
      onTapTag: onTapTag,
      onOpenPostId: onOpenPostId,
      onOpenUser: onOpenUser,
      onPostMutated: onPostMutated,
    ),
  );
}

class _PostVersionsSheetBody extends StatefulWidget {
  const _PostVersionsSheetBody({
    required this.api,
    required this.account,
    required this.postId,
    required this.isAdmin,
    required this.pageSize,
    this.onTapTag,
    this.onOpenPostId,
    this.onOpenUser,
    this.onPostMutated,
  });

  final PostHistoryFlagReplacementApi api;
  final SiteAccount account;
  final int postId;
  final bool isAdmin;
  final int pageSize;
  final void Function(String tag)? onTapTag;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username)? onOpenUser;
  final VoidCallback? onPostMutated;

  @override
  State<_PostVersionsSheetBody> createState() => _PostVersionsSheetBodyState();
}

class _PostVersionsSheetBodyState extends State<_PostVersionsSheetBody> {
  final _timelineKey = GlobalKey<_PostVersionsTimelineState>();

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('post_versions_sheet'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
            icon: Icons.history_rounded,
            title: 'Edit history',
            subtitle: 'Post #${widget.postId}',
            trailing: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: () => _timelineKey.currentState?.refresh(),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _PostVersionsTimeline(
              key: _timelineKey,
              api: widget.api,
              account: widget.account,
              postId: widget.postId,
              isAdmin: widget.isAdmin,
              pageSize: widget.pageSize,
              showPostIdBadge: false,
              onTapTag: widget.onTapTag == null
                  ? null
                  : (tag) {
                      Navigator.of(context).pop();
                      widget.onTapTag!(tag);
                    },
              onOpenPostId: widget.onOpenPostId == null
                  ? null
                  : (postId) {
                      Navigator.of(context).pop();
                      widget.onOpenPostId!(postId);
                    },
              onOpenUser: widget.onOpenUser == null
                  ? null
                  : (username) {
                      Navigator.of(context).pop();
                      widget.onOpenUser!(username);
                    },
              onPostMutated: widget.onPostMutated,
            ),
          ),
        ],
      ),
    );
  }
}

/// Standalone screen for browsing global e621/e926 Post Changes
/// (`GET /post_versions.json`) with filter inputs for post ID, updater,
/// added tags, and removed tags.
class PostVersionsScreen extends StatefulWidget {
  const PostVersionsScreen({
    super.key,
    required this.apiClient,
    required this.account,
    this.api,
    this.initialPostId,
    this.initialUpdaterName,
    this.initialTagsAdded,
    this.initialTagsRemoved,
    this.isAdmin = false,
    this.pageSize = 40,
    this.onTapTag,
    this.onOpenPostId,
    this.onOpenUser,
    this.onPostMutated,
  });

  final E621ApiClient apiClient;
  final SiteAccount account;
  final PostHistoryFlagReplacementApi? api;
  final int? initialPostId;
  final String? initialUpdaterName;
  final String? initialTagsAdded;
  final String? initialTagsRemoved;
  final bool isAdmin;
  final int pageSize;
  final void Function(String tag)? onTapTag;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username)? onOpenUser;
  final VoidCallback? onPostMutated;

  @override
  State<PostVersionsScreen> createState() => _PostVersionsScreenState();
}

typedef _PostVersionsPaginationState = ({
  int page,
  bool hasMore,
  bool isLoading,
});

class _PostVersionsScreenState extends State<PostVersionsScreen> {
  late final PostHistoryFlagReplacementApi _api;
  final _timelineKey = GlobalKey<_PostVersionsTimelineState>();
  final _paginationNotifier = ValueNotifier<_PostVersionsPaginationState>((
    page: 1,
    hasMore: false,
    isLoading: true,
  ));

  late final TextEditingController _postIdController;
  late final TextEditingController _updaterController;
  late final TextEditingController _tagsAddedController;
  late final TextEditingController _tagsRemovedController;

  int? _postIdFilter;
  String? _updaterFilter;
  String? _tagsAddedFilter;
  String? _tagsRemovedFilter;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? PostHistoryFlagReplacementApi(widget.apiClient);
    _postIdFilter = widget.initialPostId;
    _updaterFilter = _clean(widget.initialUpdaterName);
    _tagsAddedFilter = _clean(widget.initialTagsAdded);
    _tagsRemovedFilter = _clean(widget.initialTagsRemoved);

    _postIdController = TextEditingController(
      text: widget.initialPostId != null ? '${widget.initialPostId}' : '',
    );
    _updaterController = TextEditingController(text: _updaterFilter ?? '');
    _tagsAddedController = TextEditingController(text: _tagsAddedFilter ?? '');
    _tagsRemovedController = TextEditingController(
      text: _tagsRemovedFilter ?? '',
    );
  }

  @override
  void dispose() {
    _paginationNotifier.dispose();
    _postIdController.dispose();
    _updaterController.dispose();
    _tagsAddedController.dispose();
    _tagsRemovedController.dispose();
    super.dispose();
  }

  String? _clean(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  bool get _hasActiveFilters =>
      _postIdFilter != null ||
      _updaterFilter != null ||
      _tagsAddedFilter != null ||
      _tagsRemovedFilter != null;

  void _applyFilters() {
    setState(() {
      _postIdFilter = int.tryParse(_postIdController.text.trim());
      _updaterFilter = _clean(_updaterController.text);
      _tagsAddedFilter = _clean(_tagsAddedController.text);
      _tagsRemovedFilter = _clean(_tagsRemovedController.text);
    });
  }

  void _clearFilters() {
    _postIdController.clear();
    _updaterController.clear();
    _tagsAddedController.clear();
    _tagsRemovedController.clear();
    setState(() {
      _postIdFilter = null;
      _updaterFilter = null;
      _tagsAddedFilter = null;
      _tagsRemovedFilter = null;
    });
  }

  Future<void> _openFilterSheet() async {
    await showAdaptiveModalSheet<void>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetCtx) {
        void submitAndClose() {
          _applyFilters();
          Navigator.of(sheetCtx).pop();
        }

        void clearAndClose() {
          _clearFilters();
          Navigator.of(sheetCtx).pop();
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Column(
            key: const ValueKey('post_versions_filter_panel'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ExpressiveHeaderBar(
                padding: EdgeInsets.fromLTRB(0, 4, 0, 8),
                icon: Icons.filter_list_rounded,
                title: 'Filter post changes',
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('post_versions_filter_post_id'),
                      controller: _postIdController,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Post ID',
                        hintText: 'e.g. 4200',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => submitAndClose(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('post_versions_filter_updater'),
                      controller: _updaterController,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Updater',
                        hintText: 'Username',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => submitAndClose(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('post_versions_filter_tags_added'),
                      controller: _tagsAddedController,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Tags added',
                        hintText: 'e.g. fox',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => submitAndClose(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('post_versions_filter_tags_removed'),
                      controller: _tagsRemovedController,
                      textInputAction: TextInputAction.search,
                      decoration: const InputDecoration(
                        labelText: 'Tags removed',
                        hintText: 'e.g. wolf',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => submitAndClose(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('post_versions_filter_clear'),
                    onPressed: clearAndClose,
                    child: const Text('Clear'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    key: const ValueKey('post_versions_filter_apply'),
                    onPressed: submitAndClose,
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('Apply'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('post_versions_screen'),
      appBar: AppBar(
        title: Text(
          _postIdFilter != null
              ? 'Post #$_postIdFilter Changes'
              : 'Post Changes',
        ),
      ),
      body: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: _PostVersionsTimeline(
              key: _timelineKey,
              api: _api,
              account: widget.account,
              postId: _postIdFilter,
              updaterName: _updaterFilter,
              tagsAdded: _tagsAddedFilter,
              tagsRemoved: _tagsRemovedFilter,
              isAdmin: widget.isAdmin,
              pageSize: widget.pageSize,
              showPostIdBadge: _postIdFilter == null,
              pagedMode: true,
              bottomPadding: listingBottomDockClearanceFor(
                context,
                hasSearchBar: false,
                hasTopRow: true,
              ),
              paginationNotifier: _paginationNotifier,
              onTapTag: widget.onTapTag,
              onOpenPostId: widget.onOpenPostId,
              onOpenUser: widget.onOpenUser,
              onPostMutated: widget.onPostMutated,
            ),
          ),
          Positioned(
            left: shouldDockFloatingActionsTopRight(context) ? null : 0,
            right: 0,
            top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
            bottom: shouldDockFloatingActionsTopRight(context) ? null : 0,
            child: ValueListenableBuilder<_PostVersionsPaginationState>(
              valueListenable: _paginationNotifier,
              builder: (context, pagination, _) {
                return ListingFloatingBottomActions(
                  pager: ListingPagerBar(
                    page: pagination.page,
                    isLoading: pagination.isLoading,
                    canGoPrevious: pagination.page > 1 && !pagination.isLoading,
                    canGoNext: pagination.hasMore && !pagination.isLoading,
                    onPrevious: () => _timelineKey.currentState?.goToPage(
                      pagination.page - 1,
                    ),
                    onNext: () => _timelineKey.currentState?.goToPage(
                      pagination.page + 1,
                    ),
                    onJumpToPage: (target) =>
                        _timelineKey.currentState?.goToPage(target),
                  ),
                  actions: [
                    IconButton(
                      key: const ValueKey('post_versions_filter_toggle'),
                      tooltip: 'Filter changes',
                      onPressed: _openFilterSheet,
                      icon: Badge(
                        isLabelVisible: _hasActiveFilters,
                        child: const Icon(Icons.filter_list_rounded),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      onPressed: pagination.isLoading
                          ? null
                          : () => _timelineKey.currentState?.goToPage(
                              pagination.page,
                              forceRefresh: true,
                            ),
                      icon: const Icon(Icons.refresh_rounded),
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

class _PostVersionsTimeline extends StatefulWidget {
  const _PostVersionsTimeline({
    super.key,
    required this.api,
    required this.account,
    this.postId,
    this.updaterName,
    this.tagsAdded,
    this.tagsRemoved,
    required this.isAdmin,
    required this.pageSize,
    required this.showPostIdBadge,
    this.pagedMode = false,
    this.bottomPadding = 0,
    this.paginationNotifier,
    this.onTapTag,
    this.onOpenPostId,
    this.onOpenUser,
    this.onPostMutated,
  });

  final PostHistoryFlagReplacementApi api;
  final SiteAccount account;
  final int? postId;
  final String? updaterName;
  final String? tagsAdded;
  final String? tagsRemoved;
  final bool isAdmin;
  final int pageSize;
  final bool showPostIdBadge;
  final bool pagedMode;
  final double bottomPadding;
  final ValueNotifier<_PostVersionsPaginationState>? paginationNotifier;
  final void Function(String tag)? onTapTag;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username)? onOpenUser;
  final VoidCallback? onPostMutated;

  @override
  State<_PostVersionsTimeline> createState() => _PostVersionsTimelineState();
}

class _PostVersionsTimelineState extends State<_PostVersionsTimeline>
    with AppScrollToTopStateMixin {
  final _preloader = ListingPagePreloader<List<PostVersionItem>>();
  CancelToken? _cancelToken;
  final List<PostVersionItem> _versions = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  int _page = 1;
  String? _error;
  final Set<int> _busyVersionIds = {};

  String get _scopeKey =>
      '${widget.account.id}|${widget.postId ?? ''}|${widget.updaterName ?? ''}|'
      '${widget.tagsAdded ?? ''}|${widget.tagsRemoved ?? ''}|${widget.pageSize}';

  @override
  void initState() {
    super.initState();
    _loadPage(1, reset: true, notifySync: false);
  }

  @override
  void didUpdateWidget(covariant _PostVersionsTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId ||
        oldWidget.updaterName != widget.updaterName ||
        oldWidget.tagsAdded != widget.tagsAdded ||
        oldWidget.tagsRemoved != widget.tagsRemoved ||
        oldWidget.account.id != widget.account.id) {
      _preloader.clear();
      _loadPage(1, reset: true, notifySync: false, forceRefresh: true);
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    super.dispose();
  }

  void refresh() => _loadPage(1, reset: true, forceRefresh: true);

  void goToPage(int page, {bool forceRefresh = false}) =>
      _loadPage(page, reset: true, forceRefresh: forceRefresh);

  void _syncPagination() {
    widget.paginationNotifier?.value = (
      page: _page,
      hasMore: _hasMore,
      isLoading: _isLoading || _isLoadingMore,
    );
  }

  void _schedulePrefetch({
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    if (!widget.pagedMode) return;
    final account = widget.account;
    final postId = widget.postId;
    final updaterName = widget.updaterName;
    final tagsAdded = widget.tagsAdded;
    final tagsRemoved = widget.tagsRemoved;
    final pageSize = widget.pageSize;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final fetched = await widget.api.fetchPostVersions(
          account: account,
          postId: postId,
          updaterName: updaterName,
          tagsAdded: tagsAdded,
          tagsRemoved: tagsRemoved,
          page: targetPage,
          limit: pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: fetched,
          hasNextPage: fetched.length >= pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(
    int page, {
    required bool reset,
    bool notifySync = true,
    bool forceRefresh = false,
  }) async {
    final scopeKey = _scopeKey;
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else if (widget.pagedMode && reset) {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached post versions page $page');
        setState(() {
          _versions
            ..clear()
            ..addAll(cached.data);
          _page = page;
          _hasMore = cached.hasNextPage;
          _error = null;
          _isLoading = false;
          _isLoadingMore = false;
        });
        if (notifySync) {
          _syncPagination();
        }
        _schedulePrefetch(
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
      if (reset) {
        _isLoading = true;
        _page = page;
      } else {
        _isLoadingMore = true;
      }
      _error = null;
    });
    if (notifySync) {
      _syncPagination();
    }

    try {
      final fetched = await widget.api.fetchPostVersions(
        account: widget.account,
        postId: widget.postId,
        updaterName: widget.updaterName,
        tagsAdded: widget.tagsAdded,
        tagsRemoved: widget.tagsRemoved,
        page: page,
        limit: widget.pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasMore = fetched.length >= widget.pageSize;
      if (widget.pagedMode && reset) {
        _preloader.put(
          page,
          PrefetchedPageResult(data: fetched, hasNextPage: hasMore),
          scopeKey: scopeKey,
        );
      }
      setState(() {
        if (reset) _versions.clear();
        final seen = _versions.map((v) => v.id).toSet();
        for (final item in fetched) {
          if (seen.add(item.id)) {
            _versions.add(item);
          }
        }
        _page = page;
        _hasMore = hasMore;
        _isLoading = false;
        _isLoadingMore = false;
      });
      _syncPagination();
      if (widget.pagedMode && reset) {
        _schedulePrefetch(page: page, scopeKey: scopeKey, hasNextPage: hasMore);
      }
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
        _isLoadingMore = false;
      });
      _syncPagination();
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
        _isLoadingMore = false;
      });
      _syncPagination();
    }
  }

  Future<void> _runVersionAction(
    PostVersionItem item, {
    required Future<void> Function() action,
    required String successMessage,
    bool reloadAfter = true,
    bool notifyMutated = false,
    bool? updatedHidden,
  }) async {
    if (_busyVersionIds.contains(item.id)) return;
    setState(() => _busyVersionIds.add(item.id));
    try {
      await action();
      if (!mounted) return;
      if (updatedHidden != null) {
        _preloader.clear();
        setState(() {
          final idx = _versions.indexWhere((v) => v.id == item.id);
          if (idx >= 0) {
            _versions[idx] = _versions[idx].copyWith(isHidden: updatedHidden);
          }
        });
      }
      if (notifyMutated) {
        widget.onPostMutated?.call();
      }
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(successMessage)));
      if (reloadAfter) {
        await _loadPage(1, reset: true, forceRefresh: true);
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      if (mounted) {
        setState(() => _busyVersionIds.remove(item.id));
      }
    }
  }

  String? _previousRatingFor(int index) {
    final current = _versions[index];
    for (var i = index + 1; i < _versions.length; i++) {
      if (_versions[i].postId == current.postId) {
        return _versions[i].ratingCode;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _versions.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_error != null && _versions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: ExpressiveErrorCard(
            message: _error!,
            onRetry: () => _loadPage(_page, reset: true, forceRefresh: true),
          ),
        ),
      );
    }

    if (_versions.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: ExpressiveEmptyState(
            icon: Icons.history_rounded,
            title: 'No post versions found.',
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ExpressiveBannerCard(
              tone: ExpressiveBannerTone.error,
              message: _error!,
            ),
          ),
        ],
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _loadPage(_page, reset: true, forceRefresh: true),
            child: ListView.separated(
              controller: primaryScrollController,
              padding: EdgeInsets.only(bottom: widget.bottomPadding),
              itemCount:
                  _versions.length + (!widget.pagedMode && _hasMore ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (index == _versions.length) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: FilledButton.tonal(
                        key: const ValueKey('post_versions_load_more'),
                        onPressed: _isLoadingMore
                            ? null
                            : () => _loadPage(_page + 1, reset: false),
                        child: _isLoadingMore
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Load more'),
                      ),
                    ),
                  );
                }

                final item = _versions[index];
                final isBusy = _busyVersionIds.contains(item.id);
                return _PostVersionCard(
                  item: item,
                  previousRatingCode: _previousRatingFor(index),
                  showPostIdBadge: widget.showPostIdBadge,
                  canMutate: !widget.account.isAnonymous,
                  isAdmin: widget.isAdmin,
                  isBusy: isBusy,
                  onTapTag: widget.onTapTag,
                  onOpenPostId: widget.onOpenPostId,
                  onOpenUser: widget.onOpenUser,
                  onUndo: () => _runVersionAction(
                    item,
                    action: () => widget.api.undoPostVersion(
                      account: widget.account,
                      versionId: item.id,
                    ),
                    successMessage: 'Undid version v${item.version}.',
                    notifyMutated: true,
                  ),
                  onRevert: () => _runVersionAction(
                    item,
                    action: () => widget.api.revertPostToVersion(
                      account: widget.account,
                      postId: item.postId,
                      versionId: item.id,
                    ),
                    successMessage:
                        'Reverted post #${item.postId} to v${item.version}.',
                    notifyMutated: true,
                  ),
                  onToggleHidden: () => _runVersionAction(
                    item,
                    action: () => item.isHidden
                        ? widget.api.unhidePostVersion(
                            account: widget.account,
                            versionId: item.id,
                          )
                        : widget.api.hidePostVersion(
                            account: widget.account,
                            versionId: item.id,
                          ),
                    successMessage: item.isHidden
                        ? 'Unhid version v${item.version}.'
                        : 'Hid version v${item.version}.',
                    reloadAfter: false,
                    updatedHidden: !item.isHidden,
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

class _PostVersionCard extends StatelessWidget {
  const _PostVersionCard({
    required this.item,
    required this.previousRatingCode,
    required this.showPostIdBadge,
    required this.canMutate,
    required this.isAdmin,
    required this.isBusy,
    required this.onUndo,
    required this.onRevert,
    required this.onToggleHidden,
    this.onTapTag,
    this.onOpenPostId,
    this.onOpenUser,
  });

  final PostVersionItem item;
  final String? previousRatingCode;
  final bool showPostIdBadge;
  final bool canMutate;
  final bool isAdmin;
  final bool isBusy;
  final VoidCallback onUndo;
  final VoidCallback onRevert;
  final VoidCallback onToggleHidden;
  final void Function(String tag)? onTapTag;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username)? onOpenUser;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final ratingTransition =
        previousRatingCode != null && previousRatingCode != item.ratingCode
        ? '$previousRatingCode → ${item.ratingCode}'
        : '→ ${item.ratingCode}';

    return Material(
      key: ValueKey('post_version_card_${item.id}'),
      color: item.isHidden
          ? colors.surfaceContainerHighest.withValues(alpha: 0.65)
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row: version pill, post badge, updater name, timestamp
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (showPostIdBadge)
                  _PostVersionBadge(
                    key: ValueKey('post_version_badge_${item.id}'),
                    label: 'v${item.version}',
                    matchInteractiveHeight: onOpenPostId != null,
                  )
                else
                  AppStatusPill(
                    key: ValueKey('post_version_badge_${item.id}'),
                    label: 'v${item.version}',
                    tone: AppStatusTone.primary,
                    useMediumLabel: true,
                  ),
                if (showPostIdBadge)
                  AppTagDiffChip(
                    key: ValueKey('post_version_post_badge_${item.id}'),
                    label: 'Post #${item.postId}',
                    tone: AppTagDiffTone.accent,
                    onTap: onOpenPostId != null
                        ? () => onOpenPostId!(item.postId)
                        : null,
                  ),
                if (item.isHidden)
                  AppStatusPill(
                    key: ValueKey('post_version_hidden_badge_${item.id}'),
                    label: 'Hidden',
                    tone: AppStatusTone.error,
                  ),
                if (onOpenUser != null &&
                    (item.updaterName.trim().isNotEmpty || item.updaterId > 0))
                  InkWell(
                    key: ValueKey('post_version_updater_${item.id}'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => onOpenUser!(
                      item.updaterName.trim().isNotEmpty
                          ? item.updaterName.trim()
                          : '${item.updaterId}',
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 2,
                      ),
                      child: Text(
                        item.updaterName.isNotEmpty
                            ? item.updaterName
                            : 'User #${item.updaterId}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  )
                else
                  Text(
                    item.updaterName.isNotEmpty
                        ? item.updaterName
                        : 'User #${item.updaterId}',
                    key: ValueKey('post_version_updater_${item.id}'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (item.updatedAt != null)
                  Text(
                    _formatTimestamp(item.updatedAt!),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),

            // Edit reason callout
            if (item.reason != null && item.reason!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.notes_rounded,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Reason: ${item.reason!}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurface,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Rating / Parent / Source / Description change callouts
            if (item.ratingChanged ||
                item.parentChanged ||
                item.sourceChanged ||
                item.descriptionChanged) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (item.ratingChanged)
                    AppTagDiffChip(
                      key: ValueKey('post_version_rating_change_${item.id}'),
                      icon: Icons.shield_outlined,
                      label: 'Rating $ratingTransition',
                      tone: AppTagDiffTone.warning,
                    ),
                  if (item.parentChanged)
                    AppTagDiffChip(
                      key: ValueKey('post_version_parent_change_${item.id}'),
                      icon: Icons.account_tree_outlined,
                      label: item.parentId != null
                          ? 'Parent #${item.parentId}'
                          : 'Parent removed',
                      tone: AppTagDiffTone.accent,
                      onTap: item.parentId != null && onOpenPostId != null
                          ? () => onOpenPostId!(item.parentId!)
                          : null,
                    ),
                  if (item.sourceChanged)
                    AppTagDiffChip(
                      key: ValueKey('post_version_source_change_${item.id}'),
                      icon: Icons.link_rounded,
                      label: item.source.trim().isEmpty
                          ? 'Sources cleared'
                          : 'Sources updated',
                      tone: AppTagDiffTone.neutral,
                    ),
                  if (item.descriptionChanged)
                    AppTagDiffChip(
                      key: ValueKey('post_version_desc_change_${item.id}'),
                      icon: Icons.subject_rounded,
                      label: item.description.trim().isEmpty
                          ? 'Description cleared'
                          : 'Description updated',
                      tone: AppTagDiffTone.neutral,
                    ),
                ],
              ),
              if (item.sourceChanged && item.source.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  item.source.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (item.descriptionChanged &&
                  item.description.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  item.description.trim(),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],

            // Tag diff chips (+green / -red)
            if (item.addedTags.isNotEmpty ||
                item.removedTags.isNotEmpty ||
                item.addedLockedTags.isNotEmpty ||
                item.removedLockedTags.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in item.addedTags)
                    if (_cleanDiffTag(tag).isNotEmpty)
                      AppTagDiffChip(
                        key: ValueKey(
                          'post_version_tag_added_${item.id}_${_cleanDiffTag(tag)}',
                        ),
                        label: '+${_cleanDiffTag(tag)}',
                        tone: AppTagDiffTone.added,
                        onTap: onTapTag != null
                            ? () => onTapTag!(_cleanDiffTag(tag))
                            : null,
                      ),
                  for (final tag in item.removedTags)
                    if (_cleanDiffTag(tag).isNotEmpty)
                      AppTagDiffChip(
                        key: ValueKey(
                          'post_version_tag_removed_${item.id}_${_cleanDiffTag(tag)}',
                        ),
                        label: '-${_cleanDiffTag(tag)}',
                        tone: AppTagDiffTone.removed,
                        onTap: onTapTag != null
                            ? () => onTapTag!(_cleanDiffTag(tag))
                            : null,
                      ),
                  for (final tag in item.addedLockedTags)
                    if (_cleanDiffTag(tag).isNotEmpty)
                      AppTagDiffChip(
                        key: ValueKey(
                          'post_version_locked_added_${item.id}_${_cleanDiffTag(tag)}',
                        ),
                        label: '+${_cleanDiffTag(tag)}',
                        icon: Icons.lock_outline_rounded,
                        tone: AppTagDiffTone.added,
                        onTap: onTapTag != null
                            ? () => onTapTag!(_cleanDiffTag(tag))
                            : null,
                      ),
                  for (final tag in item.removedLockedTags)
                    if (_cleanDiffTag(tag).isNotEmpty)
                      AppTagDiffChip(
                        key: ValueKey(
                          'post_version_locked_removed_${item.id}_${_cleanDiffTag(tag)}',
                        ),
                        label: '-${_cleanDiffTag(tag)}',
                        icon: Icons.lock_open_rounded,
                        tone: AppTagDiffTone.removed,
                        onTap: onTapTag != null
                            ? () => onTapTag!(_cleanDiffTag(tag))
                            : null,
                      ),
                ],
              ),
            ] else if (!item.hasAnyDiff) ...[
              const SizedBox(height: 8),
              Text(
                'No visible diff recorded for this version.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],

            // Action bar: 1-tap Undo edit, Revert to here, Admin Hide/Unhide
            if (canMutate) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton.tonalIcon(
                    key: ValueKey('post_version_undo_${item.id}'),
                    onPressed: isBusy ? null : onUndo,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                    ),
                    icon: isBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.undo_rounded, size: 16),
                    label: const Text('Undo edit'),
                  ),
                  OutlinedButton.icon(
                    key: ValueKey('post_version_revert_${item.id}'),
                    onPressed: isBusy ? null : onRevert,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                    ),
                    icon: const Icon(Icons.restore_rounded, size: 16),
                    label: const Text('Revert to here'),
                  ),
                  if (isAdmin)
                    TextButton.icon(
                      key: ValueKey('post_version_hide_${item.id}'),
                      onPressed: isBusy ? null : onToggleHidden,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                      ),
                      icon: Icon(
                        item.isHidden
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        size: 16,
                      ),
                      label: Text(item.isHidden ? 'Unhide' : 'Hide'),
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

/// Version badge (`vN`) used ONLY in global `Post Changes` ([PostVersionsScreen])
/// so its visual height, padding, corner radius, and typography match the
/// adjacent `Post #...` [AppTagDiffChip] pixel-for-pixel.
class _PostVersionBadge extends StatelessWidget {
  const _PostVersionBadge({
    super.key,
    required this.label,
    required this.matchInteractiveHeight,
  });

  final String label;
  final bool matchInteractiveHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: colors.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    return Material(
      color: colors.primaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: amoledHairlineBorderSide(context, alpha: 0.35),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}

String _cleanDiffTag(String raw) {
  var value = raw.trim();
  while (value.startsWith('+') || value.startsWith('-')) {
    value = value.substring(1).trimLeft();
  }
  return value;
}

String _formatTimestamp(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}
