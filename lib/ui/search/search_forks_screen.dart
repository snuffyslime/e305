import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/posts/post_summary.dart';
import '../../data/posts/search_fork_sessions.dart';
import '../../data/settings/app_settings.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/horizontal_swipe_scope.dart';
import 'filters_sheet.dart';
import 'justified_post_grid.dart';
import 'post_grid_tile.dart';
import 'search_controller.dart';
import 'search_fork_sessions_sheet.dart';

typedef SearchForkVisibility = ({List<PostSummary> posts, Set<int> blurredIds});

class SearchForksScreen extends StatefulWidget {
  const SearchForksScreen({
    super.key,
    required this.source,
    required this.accounts,
    required this.settings,
    required this.sourceScrollOffset,
    required this.visibilityChanges,
    required this.resolveVisibility,
    required this.resolveGridResolution,
    required this.openPost,
    this.sessionRepository,
    this.savedSession,
  });

  final PostSearchController source;
  final AccountRepository accounts;
  final SettingsRepository settings;
  final double sourceScrollOffset;
  final SearchForkSessionRepository? sessionRepository;
  final SavedSearchForkSession? savedSession;
  final Listenable visibilityChanges;
  final SearchForkVisibility Function(PostSearchController, List<PostSummary>)
  resolveVisibility;
  final ImageResolution Function() resolveGridResolution;
  final void Function(
    PostSummary,
    List<PostSummary>,
    PostSearchController,
    ValueChanged<String>,
  )
  openPost;

  @override
  State<SearchForksScreen> createState() => _SearchForksScreenState();
}

class _SearchForksScreenState extends State<SearchForksScreen> {
  late final _SearchFork _original;
  late final _SearchFork _branch;
  late final Listenable _resultChanges;
  late final (String?, String?, String?, String?) _account;
  late final bool _safeOnly;
  final _pageStorage = PageStorageBucket();
  late bool _originalSelected;
  late SavedSearchForkSession? _savedSession;
  bool _accountChanged = false;
  bool _savingSession = false;

  static (String?, String?, String?, String?) _searchAccount(
    SiteAccount? account,
  ) => (account?.id, account?.host, account?.username, account?.apiKey);

  @override
  void initState() {
    super.initState();
    final saved = widget.savedSession;
    _savedSession = saved;
    _originalSelected = !(saved?.showFork ?? false);
    _original = _SearchFork(
      'original',
      'Base',
      widget.source,
      initialScrollOffset: widget.sourceScrollOffset,
      savedBranch: saved?.base,
    );
    _branch = _SearchFork(
      'branch',
      'Fork',
      widget.source,
      savedBranch: saved?.fork,
    );
    _account = _searchAccount(widget.accounts.activeAccount);
    final host = Uri.tryParse(_account.$2 ?? '')?.host.toLowerCase() ?? '';
    _safeOnly = host == 'e926.net' || host.endsWith('.e926.net');
    _resultChanges = Listenable.merge([
      _original.controller,
      _branch.controller,
      widget.settings,
      widget.visibilityChanges,
    ]);
    widget.accounts.addListener(_onAccountChanged);
    if (saved != null) {
      unawaited(_original.controller.loadSavedForkPage(saved.base));
      unawaited(_branch.controller.loadSavedForkPage(saved.fork));
    }
  }

  void _onAccountChanged() {
    if (!_accountChanged &&
        _searchAccount(widget.accounts.activeAccount) != _account) {
      setState(() => _accountChanged = true);
    }
  }

  @override
  void dispose() {
    widget.accounts.removeListener(_onAccountChanged);
    _original.dispose();
    _branch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _savedSession?.name ?? 'Search forks',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        if (widget.sessionRepository != null && !_accountChanged)
          ListenableBuilder(
            listenable: _resultChanges,
            builder: (context, _) => IconButton(
              key: const ValueKey('save_search_fork_session'),
              tooltip: 'Save fork session',
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed:
                  _savingSession ||
                      _original.controller.isLoading ||
                      _branch.controller.isLoading
                  ? null
                  : _saveSession,
            ),
          ),
      ],
    ),
    body: _accountChanged
        ? const Center(
            child: ExpressiveEmptyState(
              icon: Icons.switch_account_outlined,
              title: 'The active account changed.',
            ),
          )
        : SafeArea(
            child: PageStorage(
              bucket: _pageStorage,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 840;
                  return ListenableBuilder(
                    listenable: _resultChanges,
                    builder: (context, _) => _buildResults(context, wide),
                  );
                },
              ),
            ),
          ),
  );

  Future<void> _saveSession() async {
    final repository = widget.sessionRepository;
    if (repository == null || _savingSession || _accountChanged) return;
    setState(() => _savingSession = true);
    final previous = _savedSession;
    try {
      final name = await showSearchForkNameDialog(
        context,
        title: 'Save fork session',
        actionLabel: 'Save',
        initialName: previous?.name,
      );
      if (!mounted || _accountChanged || name == null) return;
      final saved = await repository.save(
        id: previous?.id,
        name: name,
        base: _original.snapshot(_visibleResults(_original).blurredIds),
        fork: _branch.snapshot(_visibleResults(_branch).blurredIds),
        showFork: !_originalSelected,
      );
      if (!mounted || _accountChanged) return;
      setState(() => _savedSession = saved);
      if (saved == null) {
        _showMessage('This fork session is no longer available.');
      } else if (previous?.name == name) {
        _showMessage('Fork session updated.');
      }
    } catch (_) {
      if (mounted) _showMessage('Could not save the fork session.');
    } finally {
      if (mounted) setState(() => _savingSession = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  _ForkResults _visibleResults(_SearchFork fork) {
    final controller = fork.controller;
    List<PostSummary> safePosts(List<PostSummary> posts) => _safeOnly
        ? posts.where((post) => post.rating == 's').toList(growable: false)
        : posts;

    final current = widget.resolveVisibility(
      controller,
      safePosts(controller.posts),
    );
    final loaded = controller.isInfiniteViewMode
        ? current
        : widget.resolveVisibility(
            controller,
            safePosts(controller.loadedForkPosts),
          );
    return (
      posts: current.posts,
      blurredIds: current.blurredIds,
      comparableIds: {
        if (controller.errorMessage == null)
          for (final post in loaded.posts)
            if (!loaded.blurredIds.contains(post.id)) post.id,
      },
    );
  }

  Widget _buildResults(BuildContext context, bool wide) {
    final original = _visibleResults(_original);
    final branch = _visibleResults(_branch);
    final Set<int>? shared =
        wide &&
            !_original.controller.isLoading &&
            !_branch.controller.isLoading &&
            _original.controller.errorMessage == null &&
            _branch.controller.errorMessage == null
        ? original.comparableIds.intersection(branch.comparableIds)
        : null;
    final left = _buildPane(context, _original, original, shared, wide);
    final right = _buildPane(context, _branch, branch, shared, wide);
    if (wide) {
      return Row(
        children: [
          Expanded(child: left),
          const VerticalDivider(width: 1),
          Expanded(child: right),
        ],
      );
    }
    return Column(
      children: [
        AppSegmentedPillBar<bool>(
          options: const [
            AppSegmentedPillOption(
              value: true,
              label: 'Base',
              optionKey: ValueKey('search_fork_original_tab'),
            ),
            AppSegmentedPillOption(
              value: false,
              label: 'Fork',
              optionKey: ValueKey('search_fork_branch_tab'),
            ),
          ],
          selectedValue: _originalSelected,
          onSelected: (original) {
            FocusManager.instance.primaryFocus?.unfocus();
            setState(() => _originalSelected = original);
          },
        ),
        Expanded(
          child: IndexedStack(
            index: _originalSelected ? 0 : 1,
            sizing: StackFit.expand,
            children: [
              ExcludeFocus(excluding: !_originalSelected, child: left),
              ExcludeFocus(excluding: _originalSelected, child: right),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPane(
    BuildContext context,
    _SearchFork fork,
    _ForkResults results,
    Set<int>? shared,
    bool wide,
  ) {
    final controller = fork.controller;
    final settings = widget.settings.settings;
    final theme = Theme.of(context);
    final paged = !controller.isInfiniteViewMode;
    final previous = controller.canGoPrevious
        ? () => fork.changePage(controller.previousPage)
        : null;
    final next = controller.canGoNext
        ? () => fork.changePage(controller.nextPage)
        : null;

    return Column(
      children: [
        if (wide)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(fork.title, style: theme.textTheme.titleMedium),
          ),
        if (shared != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                AppTagDiffChip(
                  label: '${shared.length} in both',
                  tone: AppTagDiffTone.added,
                ),
                AppTagDiffChip(
                  label:
                      '${results.comparableIds.length - shared.length} only here',
                  tone: AppTagDiffTone.warning,
                ),
              ],
            ),
          ),
        if (paged)
          Text(
            'Page ${controller.currentPage}',
            style: theme.textTheme.labelLarge,
          ),
        if (controller.isLoading) const LinearProgressIndicator(),
        if ((controller.warningMessage ?? controller.errorMessage)
            case final message?)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(message, style: theme.textTheme.bodySmall),
          ),
        Expanded(
          child: AppHorizontalSwipeDetector(
            enabled: paged,
            onStep: (delta) {
              final handler = delta > 0 ? next : previous;
              if (handler == null) return;
              handler();
              showTransientPageIndicator(
                context,
                (controller.currentPage + (delta > 0 ? 1 : -1)).clamp(1, 750),
              );
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                final columns = settings.resolveColumns(constraints.maxWidth);
                final tileWidth = constraints.maxWidth / columns;
                return _buildGrid(
                  fork,
                  results,
                  shared,
                  columns,
                  tileWidth,
                  settings.squareGridTiles,
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBottomUtilityRow(
                mirrored: settings.leftHandedMode,
                trailing: AppActionPill(
                  axis: Axis.horizontal,
                  actions: [
                    IconButton(
                      key: ValueKey('search_fork_${fork.id}_filters'),
                      tooltip: 'Filters for ${fork.title}',
                      icon: Badge.count(
                        count: controller.filters.activeCount,
                        isLabelVisible: controller.filters.activeCount > 0,
                        child: const Icon(Icons.tune),
                      ),
                      onPressed: () => unawaited(_editFilters(fork)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: kBottomChromeGap),
              AppBottomSearchBar(
                searchBarKey: ValueKey('search_fork_${fork.id}_query'),
                controller: fork.text,
                hintText: 'Search tags',
                onSubmitted: (value) => _submit(fork, value),
                leading: IconButton(
                  icon: const Icon(Icons.search),
                  tooltip: 'Search ${fork.title}',
                  onPressed: () => _submit(fork, fork.text.text),
                ),
                trailing: [
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: 'Refresh ${fork.title}',
                    onPressed: () => fork.changePage(controller.refresh),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editFilters(_SearchFork fork) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final filters = await showFiltersSheet(
      context: context,
      initialFilters: fork.controller.filters,
    );
    if (!mounted || _accountChanged || filters == null) return;
    if (filters == fork.controller.filters) return;
    fork.changePage(() => fork.controller.applyFilters(filters));
  }

  void _submit(_SearchFork fork, String query) {
    if (_accountChanged) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (fork.text.text != query) {
      fork.text.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
    fork.changePage(() => fork.controller.submitQuery(query));
  }

  Widget _buildGrid(
    _SearchFork fork,
    _ForkResults results,
    Set<int>? shared,
    int columns,
    double tileWidth,
    bool forceSquare,
  ) {
    final controller = fork.controller;
    final selectable = results.posts
        .where((post) => !results.blurredIds.contains(post.id))
        .toList(growable: false);
    final canLoadMore = controller.isInfiniteViewMode && controller.hasMore;
    void loadMore() {
      unawaited(
        controller.loadMoreInfinite(currentVisibleIndex: controller.postCount),
      );
    }

    return NotificationListener<ScrollEndNotification>(
      onNotification: (notification) {
        final metrics = notification.metrics;
        if (canLoadMore &&
            !fork.isRestoringAnchor &&
            metrics.pixels > 0 &&
            metrics.extentAfter < 240) {
          loadMore();
        }
        return false;
      },
      child: CustomScrollView(
        key: PageStorageKey('search_fork_${fork.id}_grid'),
        controller: fork.scroll,
        slivers: [
          if (results.posts.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.all(_SearchFork.gridPadding),
              sliver: SliverJustifiedPostGrid(
                posts: results.posts,
                crossAxisCount: columns,
                forceSquare: forceSquare,
                onLayoutComputed: (layout) =>
                    fork.recordLayout(layout, results.blurredIds),
                itemBuilder: (context, post) {
                  final blurred = results.blurredIds.contains(post.id);
                  final tile = PostGridTile(
                    key: ValueKey(post.id),
                    post: post,
                    resolution: widget.resolveGridResolution(),
                    cacheWidth:
                        (tileWidth * MediaQuery.devicePixelRatioOf(context))
                            .round(),
                    forceSquare: forceSquare,
                    isBlurredByBlacklist: blurred,
                    badgeDensity: tileWidth >= 135
                        ? TileBadgeDensity.standard
                        : TileBadgeDensity.compact,
                    onTap: () {
                      if (_accountChanged) return;
                      widget.openPost(
                        post,
                        blurred ? [post] : selectable,
                        controller,
                        (query) => _submit(fork, query),
                      );
                    },
                  );
                  if (shared == null || blurred) return tile;
                  final isShared = shared.contains(post.id);
                  final colors = Theme.of(context).colorScheme;
                  return Semantics(
                    label: isShared
                        ? 'In both branches'
                        : 'Only in ${fork.title}',
                    child: DecoratedBox(
                      key: ValueKey(
                        'search_fork_${fork.id}_${isShared ? 'shared' : 'only'}_${post.id}',
                      ),
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: isShared ? colors.primary : colors.tertiary,
                          width: 3,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: tile,
                    ),
                  );
                },
              ),
            )
          else if (!controller.isLoading)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: ExpressiveEmptyState(
                  icon: Icons.search_off_outlined,
                  title: 'No visible posts.',
                ),
              ),
            ),
          if (canLoadMore)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Center(
                  child: controller.isLoadingMore
                      ? const CircularProgressIndicator()
                      : TextButton(
                          onPressed: controller.isLoading ? null : loadMore,
                          child: const Text('Load more posts'),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

typedef _ForkResults = ({
  List<PostSummary> posts,
  Set<int> blurredIds,
  Set<int> comparableIds,
});

class _SearchFork {
  _SearchFork(
    this.id,
    this.title,
    PostSearchController source, {
    double initialScrollOffset = 0,
    SearchForkBranchSnapshot? savedBranch,
  }) : controller = savedBranch == null
           ? source.forkSearch()
           : source.prepareSavedSearchFork(savedBranch),
       text = TextEditingController(
         text: savedBranch?.query ?? source.rawQuery,
       ),
       _restoreAnchor = savedBranch?.anchorPostId,
       scroll = ScrollController(initialScrollOffset: initialScrollOffset);

  static const gridPadding = 4.0;

  final String id;
  final String title;
  final PostSearchController controller;
  final TextEditingController text;
  final ScrollController scroll;
  JustifiedGridLayout? _layout;
  int? _restoreAnchor;

  bool get isRestoringAnchor => _restoreAnchor != null;

  void recordLayout(JustifiedGridLayout layout, Set<int> blurredIds) {
    _layout = layout;
    final anchor = _restoreAnchor;
    if (anchor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_restoreAnchor != anchor || !scroll.hasClients) return;
      final item = layout.items
          .where(
            (item) => item.post.id == anchor && !blurredIds.contains(anchor),
          )
          .firstOrNull;
      if (item != null) {
        final position = scroll.position;
        scroll.jumpTo(
          (item.geometry.scrollOffset + gridPadding).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      }
      _restoreAnchor = null;
    });
  }

  SearchForkBranchSnapshot snapshot(Set<int> blurredIds) {
    final layout = _layout;
    int? anchor;
    if (layout != null && scroll.hasClients && scroll.offset > gridPadding) {
      final start = scroll.offset - gridPadding;
      final end = start + scroll.position.viewportDimension;
      for (final index in layout.visibleTileIndices(start, end)) {
        final id = layout.items[index].post.id;
        if (!blurredIds.contains(id)) {
          anchor = id;
          break;
        }
      }
    }
    return controller.snapshotSearchFork(anchorPostId: anchor);
  }

  void changePage(Future<void> Function() change) {
    _restoreAnchor = null;
    if (scroll.hasClients) scroll.jumpTo(0);
    unawaited(change());
  }

  void dispose() {
    _restoreAnchor = null;
    controller.dispose();
    text.dispose();
    scroll.dispose();
  }
}
