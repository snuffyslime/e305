import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/community/forum_models.dart';
import '../../data/social/community_interactions_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/dialog_controller_scope.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import 'forum_vote_bar.dart';

/// Native e621/e926 Forums browser (`GET /forum_topics.json`) with title
/// search, category filters, pagination, and topic creation for signed-in users.
class ForumsScreen extends StatefulWidget {
  const ForumsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;

  @override
  State<ForumsScreen> createState() => _ForumsScreenState();
}

class _ForumsScreenState extends State<ForumsScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader =
      ListingPagePreloader<
        ({List<ForumTopic> topics, List<ForumPost> posts})
      >();
  CancelToken? _cancelToken;

  List<ForumTopic> _topics = const [];
  List<ForumPost> _postResults = const [];
  bool _searchPostsMode = false;
  bool _isMarkingCategoryRead = false;
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  int? _categoryId;
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 35;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  CommunityInteractionsApi get _interactionsApi =>
      CommunityInteractionsApi(widget.apiClient);

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|$_searchPostsMode|${_categoryId ?? ''}|${_searchController.text.trim()}';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant ForumsScreen oldWidget) {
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

  Future<
    PrefetchedPageResult<({List<ForumTopic> topics, List<ForumPost> posts})>
  >
  _fetchForumsPage({
    required SiteAccount account,
    required int page,
    required bool searchPostsMode,
    required String query,
    required int? categoryId,
    required CancelToken token,
  }) async {
    if (searchPostsMode) {
      final posts = await _interactionsApi.searchForumPosts(
        account: account,
        bodyMatches: query,
        topicCategoryId: categoryId,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      return PrefetchedPageResult(
        data: (topics: const <ForumTopic>[], posts: posts),
        hasNextPage: posts.length >= _pageSize,
      );
    }
    final topics = await widget.apiClient.fetchForumTopics(
      account: account,
      titleMatches: query,
      categoryId: categoryId,
      page: page,
      limit: _pageSize,
      cancelToken: token,
    );
    return PrefetchedPageResult(
      data: (topics: topics, posts: const <ForumPost>[]),
      hasNextPage: topics.length >= _pageSize,
    );
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final searchPostsMode = _searchPostsMode;
    final query = _searchController.text;
    final categoryId = _categoryId;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) => _fetchForumsPage(
        account: account,
        page: targetPage,
        searchPostsMode: searchPostsMode,
        query: query,
        categoryId: categoryId,
        token: token,
      ),
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached forums page $page');
        setState(() {
          _page = page;
          if (_searchPostsMode) {
            _postResults = cached.data.posts;
          } else {
            _topics = cached.data.topics;
          }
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
      final result = await _fetchForumsPage(
        account: account,
        page: page,
        searchPostsMode: _searchPostsMode,
        query: _searchController.text,
        categoryId: _categoryId,
        token: token,
      );
      if (!mounted || token.isCancelled) return;
      _preloader.put(page, result, scopeKey: scopeKey);
      setState(() {
        if (_searchPostsMode) {
          _postResults = result.data.posts;
        } else {
          _topics = result.data.topics;
        }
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

  Future<void> _markCategoryRead() async {
    final account = widget.accountRepository.activeAccount;
    final categoryId = _categoryId;
    if (account == null ||
        account.isAnonymous ||
        categoryId == null ||
        _isMarkingCategoryRead) {
      return;
    }

    setState(() => _isMarkingCategoryRead = true);
    try {
      await _interactionsApi.markForumCategoryRead(
        account: account,
        categoryId: categoryId,
      );
      if (!mounted) return;
      setState(() => _isMarkingCategoryRead = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Marked ${ForumCategories.nameFor(categoryId)} as read.',
            ),
          ),
        );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingCategoryRead = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingCategoryRead = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _openCreateTopicDialog() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    var selectedCategory = _categoryId ?? 1;
    var isSubmitting = false;
    String? formError;

    final created = await showDialog<ForumTopic?>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const ['', ''],
        builder: (ctx, controllers, setDialogState) {
          final titleController = controllers[0];
          final bodyController = controllers[1];
          return ExpressiveDialog(
            icon: Icons.forum_outlined,
            title: 'New Forum Topic',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: selectedCategory,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      for (final entry in ForumCategories.labels.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(
                            entry.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: isSubmitting
                        ? null
                        : (v) {
                            if (v != null) {
                              setDialogState(() => selectedCategory = v);
                            }
                          },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('new_topic_title_input'),
                    controller: titleController,
                    enabled: !isSubmitting,
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('new_topic_body_input'),
                    controller: bodyController,
                    enabled: !isSubmitting,
                    minLines: 4,
                    maxLines: 8,
                    decoration: InputDecoration(
                      labelText: 'Message (DText supported)',
                      errorText: formError,
                    ),
                  ),
                  MarkdownDTextHelper(
                    key: const ValueKey('new_topic_markdown_helper'),
                    controller: bodyController,
                    enabled: !isSubmitting,
                    padding: const EdgeInsets.only(top: 8),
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
                key: const ValueKey('submit_new_topic_button'),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        if (titleController.text.trim().isEmpty ||
                            bodyController.text.trim().isEmpty) {
                          setDialogState(
                            () => formError =
                                'Please enter both a title and a message.',
                          );
                          return;
                        }
                        final resolvedBody = resolveDTextForSubmit(
                          bodyController.text,
                        ).dtext;
                        setDialogState(() {
                          isSubmitting = true;
                          formError = null;
                        });
                        try {
                          final topic = await widget.apiClient.createForumTopic(
                            account: account,
                            title: titleController.text,
                            categoryId: selectedCategory,
                            body: resolvedBody,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(topic);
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
                child: isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Create'),
              ),
            ],
          );
        },
      ),
    );

    if (created != null && mounted) {
      await _loadPage(1, forceRefresh: true);
      if (mounted && created.id > 0) {
        _openTopic(created);
      }
    }
  }

  void _openTopic(ForumTopic topic) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          ForumTopicDetailScreen(
            topic: topic,
            accountRepository: widget.accountRepository,
            apiClient: widget.apiClient,
            onSearchTagQuery: widget.onSearchTagQuery,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final host =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final isEmptyResults = _searchPostsMode
        ? _postResults.isEmpty
        : _topics.isEmpty;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('forums_screen'),
      appBar: AppBar(title: const Text('Forums')),
      body: Column(
        children: [
          AppSegmentedPillBar<bool>(
            key: const ValueKey('forums_mode_selector'),
            selectedValue: _searchPostsMode,
            onSelected: (next) {
              if (next == _searchPostsMode) return;
              setState(() => _searchPostsMode = next);
              _loadPage(1);
            },
            onReselected: (_) => scrollToTop(),
            options: const [
              AppSegmentedPillOption(
                value: false,
                icon: Icons.forum_outlined,
                label: 'Topics',
              ),
              AppSegmentedPillOption(
                value: true,
                icon: Icons.manage_search_rounded,
                label: 'Posts Search',
              ),
            ],
          ),
          ListingTopFilterBar(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: ListingFilterChipStrip<int?>(
              selectedValue: _categoryId,
              options: [
                const ListingFilterOption(value: null, label: 'All'),
                for (final entry in ForumCategories.labels.entries)
                  ListingFilterOption(
                    value: entry.key,
                    label: entry.value,
                    chipKey: ValueKey('forum_cat_${entry.key}'),
                  ),
              ],
              onSelected: (value) {
                setState(() => _categoryId = value);
                _loadPage(1);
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
                    isEmpty: isEmptyResults,
                    error: _error,
                    emptyLabel: _searchPostsMode
                        ? 'No forum posts found.'
                        : 'No forum topics found.',
                    onRetry: () => _loadPage(_page, forceRefresh: true),
                    page: _page,
                    pageScopeKey: Object.hash(_searchPostsMode, _categoryId),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page, forceRefresh: true),
                      child: _searchPostsMode
                          ? ListView.separated(
                              controller: primaryScrollController,
                              padding: EdgeInsets.fromLTRB(
                                12,
                                8,
                                12,
                                bottomClearance,
                              ),
                              itemCount: _postResults.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final post = _postResults[index];
                                return Card(
                                  key: ValueKey('forum_search_post_${post.id}'),
                                  elevation: 0,
                                  margin: EdgeInsets.zero,
                                  color: colors.surfaceContainerLow,
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => _openTopic(
                                      ForumTopic(
                                        id: post.topicId,
                                        title: 'Topic #${post.topicId}',
                                        categoryId: _categoryId ?? 0,
                                        responseCount: 0,
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SizedBox(
                                            width: double.infinity,
                                            child: Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              alignment:
                                                  WrapAlignment.spaceBetween,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                Text(
                                                  post.creatorName ??
                                                      (post.creatorId != null
                                                          ? 'User #${post.creatorId}'
                                                          : 'Unknown'),
                                                  style: theme
                                                      .textTheme
                                                      .labelLarge
                                                      ?.copyWith(
                                                        color: colors.primary,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                ),
                                                Text(
                                                  'Topic #${post.topicId} • #${post.id}',
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: colors
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          DTextView(
                                            text: post.body,
                                            baseHost: host,
                                            onOpenTagSearch:
                                                widget.onSearchTagQuery,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            )
                          : ListView.separated(
                              controller: primaryScrollController,
                              padding: EdgeInsets.fromLTRB(
                                12,
                                8,
                                12,
                                bottomClearance,
                              ),
                              itemCount: _topics.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final topic = _topics[index];
                                return Card(
                                  key: ValueKey('forum_topic_${topic.id}'),
                                  elevation: 0,
                                  margin: EdgeInsets.zero,
                                  color: topic.isSticky
                                      ? colors.secondaryContainer.withValues(
                                          alpha: 0.45,
                                        )
                                      : colors.surfaceContainerLow,
                                  child: ListTile(
                                    onTap: () => _openTopic(topic),
                                    title: Row(
                                      children: [
                                        if (topic.isSticky) ...[
                                          Icon(
                                            Icons.push_pin_rounded,
                                            size: 16,
                                            color: colors.primary,
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        if (topic.isLocked) ...[
                                          Icon(
                                            Icons.lock_outline_rounded,
                                            size: 16,
                                            color: colors.onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        Expanded(
                                          child: Text(
                                            topic.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '${topic.categoryName} • ${topic.responseCount} replies'
                                        '${topic.creatorName != null ? ' • by ${topic.creatorName}' : ''}',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                    trailing: const Icon(
                                      Icons.chevron_right_rounded,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ),
                ),
                if (_isLoading && !isEmptyResults)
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
                    searchBarKey: const ValueKey('forums_search_input'),
                    controller: _searchController,
                    hintText: _searchPostsMode
                        ? 'Search forum post text…'
                        : 'Search forum topic titles…',
                    onSubmitted: (_) => _loadPage(1),
                    trailingActions: [
                      if (_isSignedIn && _categoryId != null)
                        IconButton(
                          key: const ValueKey(
                            'forums_mark_category_read_button',
                          ),
                          tooltip: 'Mark category read',
                          onPressed: _isMarkingCategoryRead
                              ? null
                              : _markCategoryRead,
                          icon: _isMarkingCategoryRead
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.done_all_rounded),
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
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
                      isLoading: _isLoading,
                      onPrevious: () => _loadPage(_page - 1),
                      onNext: () => _loadPage(_page + 1),
                      onJumpToPage: (target) => _loadPage(target),
                    ),
                    createButton: _isSignedIn
                        ? ListingCreateButton(
                            key: const ValueKey('forums_new_topic_button'),
                            label: 'New Topic',
                            onPressed: _openCreateTopicDialog,
                          )
                        : null,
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

/// Chronological thread reader (`GET /forum_posts.json`) with full native DText
/// rendering and inline reply composer (`POST /forum_posts.json`).
class ForumTopicDetailScreen extends StatefulWidget {
  const ForumTopicDetailScreen({
    super.key,
    required this.topic,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
  });

  final ForumTopic topic;
  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;

  @override
  State<ForumTopicDetailScreen> createState() => _ForumTopicDetailScreenState();
}

class _ForumTopicDetailScreenState extends State<ForumTopicDetailScreen>
    with AppScrollToTopStateMixin {
  final _replyController = TextEditingController();
  final _preloader = ListingPagePreloader<List<ForumPost>>();
  CancelToken? _cancelToken;

  late ForumTopic _topic;
  List<ForumPost> _posts = const [];
  bool _isLoading = true;
  bool _isSendingReply = false;
  bool _isSubscribed = false;
  bool _isTogglingSubscribe = false;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 40;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  CommunityInteractionsApi get _interactionsApi =>
      CommunityInteractionsApi(widget.apiClient);

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  bool get _canReply => _isSignedIn && !_topic.isLocked;

  String _scopeKeyFor(SiteAccount account) => '${account.id}|${_topic.id}';

  bool _isOwnCreator(String? creatorName) {
    final me = widget.accountRepository.activeAccount?.username
        ?.trim()
        .toLowerCase();
    final creator = creatorName?.trim().toLowerCase();
    return _isSignedIn &&
        me != null &&
        me.isNotEmpty &&
        creator != null &&
        me == creator;
  }

  bool get _isOwnTopic => _isOwnCreator(_topic.creatorName);

  @override
  void initState() {
    super.initState();
    _topic = widget.topic;
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPosts(1);
  }

  @override
  void didUpdateWidget(covariant ForumTopicDetailScreen oldWidget) {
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
    _replyController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPosts(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final topicId = _topic.id;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final posts = await widget.apiClient.fetchForumPosts(
          account: account,
          topicId: topicId,
          order: 'id_asc',
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: posts,
          hasNextPage: posts.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPosts(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached forum posts page $page');
        setState(() {
          _page = page;
          _posts = cached.data;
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
      final posts = await widget.apiClient.fetchForumPosts(
        account: account,
        topicId: _topic.id,
        order: 'id_asc',
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = posts.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: posts, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _posts = posts;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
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

  Future<void> _toggleSubscription() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous || _isTogglingSubscribe) return;

    setState(() => _isTogglingSubscribe = true);
    try {
      if (_isSubscribed) {
        await _interactionsApi.unsubscribeForumTopic(
          account: account,
          topicId: _topic.id,
        );
      } else {
        await _interactionsApi.subscribeForumTopic(
          account: account,
          topicId: _topic.id,
        );
      }
      if (!mounted) return;
      final next = !_isSubscribed;
      setState(() {
        _isSubscribed = next;
        _isTogglingSubscribe = false;
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              next
                  ? 'Subscribed to this forum topic.'
                  : 'Unsubscribed from this forum topic.',
            ),
          ),
        );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isTogglingSubscribe = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _isTogglingSubscribe = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _openEditTopicDialog() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    var selectedCategory = ForumCategories.labels.containsKey(_topic.categoryId)
        ? _topic.categoryId
        : 1;
    var isSaving = false;
    String? formError;

    final saved = await showDialog<({String title, int categoryId})>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [_topic.title],
        builder: (ctx, controllers, setDialogState) {
          final titleController = controllers[0];
          return ExpressiveDialog(
            icon: Icons.edit_outlined,
            title: 'Edit Forum Topic',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: selectedCategory,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      for (final entry in ForumCategories.labels.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(
                            entry.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: isSaving
                        ? null
                        : (v) {
                            if (v != null) {
                              setDialogState(() => selectedCategory = v);
                            }
                          },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('edit_topic_title_input'),
                    controller: titleController,
                    enabled: !isSaving,
                    decoration: InputDecoration(
                      labelText: 'Title',
                      errorText: formError,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('save_edit_topic_button'),
                onPressed: isSaving
                    ? null
                    : () async {
                        final nextTitle = titleController.text.trim();
                        if (nextTitle.isEmpty) {
                          setDialogState(
                            () => formError = 'Topic title cannot be empty.',
                          );
                          return;
                        }
                        setDialogState(() {
                          isSaving = true;
                          formError = null;
                        });
                        try {
                          await _interactionsApi.updateForumTopic(
                            account: account,
                            topicId: _topic.id,
                            title: nextTitle,
                            categoryId: selectedCategory,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop((
                              title: nextTitle,
                              categoryId: selectedCategory,
                            ));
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

    if (saved != null && mounted) {
      setState(() {
        _topic = ForumTopic(
          id: _topic.id,
          title: saved.title,
          categoryId: saved.categoryId,
          responseCount: _topic.responseCount,
          isSticky: _topic.isSticky,
          isLocked: _topic.isLocked,
          isHidden: _topic.isHidden,
          creatorId: _topic.creatorId,
          creatorName: _topic.creatorName,
          updaterName: account.username ?? _topic.updaterName,
          createdAt: _topic.createdAt,
          updatedAt: DateTime.now().toUtc(),
          lastBumpedAt: _topic.lastBumpedAt,
        );
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Topic updated.')));
    }
  }

  Future<void> _confirmAndHideTopic() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Hide Forum Topic?',
      message: 'Hide topic "${_topic.title}"?',
      confirmLabel: 'Hide',
      icon: Icons.visibility_off_outlined,
      isDestructive: true,
      confirmKey: const ValueKey('confirm_hide_topic_button'),
    );
    if (!confirmed || !mounted) return;

    try {
      await _interactionsApi.hideForumTopic(
        account: account,
        topicId: _topic.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Forum topic hidden.')));
      Navigator.of(context).pop();
    } on ApiException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _quotePost(ForumPost post) {
    final author =
        post.creatorName ??
        (post.creatorId != null ? 'User #${post.creatorId}' : 'Anonymous');
    final attribution = (post.creatorId != null && post.creatorId! > 0)
        ? '"$author":/users/${post.creatorId} said:'
        : '$author said:';
    final quoteBlock = '[quote]$attribution\n${post.body.trim()}\n[/quote]\n\n';
    final existing = _replyController.text;
    final nextText = existing.trim().isEmpty
        ? quoteBlock
        : '${existing.trimRight()}\n\n$quoteBlock';
    _replyController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  Future<void> _openEditPostDialog(ForumPost post) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    var isSaving = false;
    String? formError;

    final updatedBody = await showDialog<String>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [post.body],
        builder: (ctx, controllers, setDialogState) {
          final bodyController = controllers[0];
          return ExpressiveDialog(
            icon: Icons.edit_outlined,
            title: 'Edit Post #${post.id}',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: ValueKey('edit_forum_post_input_${post.id}'),
                    controller: bodyController,
                    enabled: !isSaving,
                    minLines: 4,
                    maxLines: 10,
                    decoration: InputDecoration(
                      labelText: 'Message (DText supported)',
                      errorText: formError,
                    ),
                  ),
                  MarkdownDTextHelper(
                    key: ValueKey('edit_forum_post_markdown_helper_${post.id}'),
                    controller: bodyController,
                    enabled: !isSaving,
                    padding: const EdgeInsets.only(top: 8),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: ValueKey('save_edit_forum_post_button_${post.id}'),
                onPressed: isSaving
                    ? null
                    : () async {
                        final rawTrimmed = bodyController.text.trim();
                        if (rawTrimmed.isEmpty) {
                          setDialogState(
                            () => formError = 'Post body cannot be empty.',
                          );
                          return;
                        }
                        final trimmed = resolveDTextForSubmit(rawTrimmed).dtext
                            .trim();
                        if (trimmed.isEmpty) {
                          setDialogState(
                            () => formError = 'Post body cannot be empty.',
                          );
                          return;
                        }
                        setDialogState(() {
                          isSaving = true;
                          formError = null;
                        });
                        try {
                          await _interactionsApi.updateForumPost(
                            account: account,
                            postId: post.id,
                            body: trimmed,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(trimmed);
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

    if (updatedBody != null && mounted) {
      _preloader.clear();
      setState(() {
        _posts = [
          for (final item in _posts)
            if (item.id == post.id)
              ForumPost(
                id: item.id,
                topicId: item.topicId,
                body: updatedBody,
                creatorId: item.creatorId,
                creatorName: item.creatorName,
                updaterName: account.username ?? item.updaterName,
                isHidden: item.isHidden,
                warningType: item.warningType,
                voteScore: item.voteScore,
                createdAt: item.createdAt,
                updatedAt: DateTime.now().toUtc(),
              )
            else
              item,
        ];
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Forum post updated.')));
    }
  }

  Future<void> _confirmAndHidePost(ForumPost post) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Hide Forum Post?',
      message: 'Hide forum post #${post.id}?',
      confirmLabel: 'Hide',
      icon: Icons.visibility_off_outlined,
      isDestructive: true,
      confirmKey: ValueKey('confirm_hide_forum_post_${post.id}'),
    );
    if (!confirmed || !mounted) return;

    try {
      await _interactionsApi.hideForumPost(account: account, postId: post.id);
      if (!mounted) return;
      _preloader.clear();
      setState(() {
        _posts = [
          for (final item in _posts)
            if (item.id == post.id)
              ForumPost(
                id: item.id,
                topicId: item.topicId,
                body: item.body,
                creatorId: item.creatorId,
                creatorName: item.creatorName,
                updaterName: item.updaterName,
                isHidden: true,
                warningType: item.warningType,
                voteScore: item.voteScore,
                createdAt: item.createdAt,
                updatedAt: item.updatedAt,
              )
            else
              item,
        ];
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Forum post hidden.')));
    } on ApiException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _sendReply() async {
    final account = widget.accountRepository.activeAccount;
    final rawBody = _replyController.text.trim();
    if (account == null ||
        account.isAnonymous ||
        rawBody.isEmpty ||
        _isSendingReply) {
      return;
    }
    final body = resolveDTextForSubmit(rawBody).dtext.trim();
    if (body.isEmpty) return;

    setState(() => _isSendingReply = true);
    try {
      final created = await widget.apiClient.createForumPost(
        account: account,
        topicId: _topic.id,
        body: body,
      );
      if (!mounted) return;
      _replyController.clear();
      _preloader.clear();
      setState(() {
        _posts = [..._posts, created];
        _isSendingReply = false;
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Reply posted')));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isSendingReply = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final account = widget.accountRepository.activeAccount;
    final host = account?.host ?? 'https://e926.net';
    final showPager = _page > 1 || _hasNextPage;
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final bottomSafeInset = _canReply
        ? 0.0
        : MediaQuery.paddingOf(context).bottom;
    final listBottomPadding = showPager
        ? listingBottomDockClearance(
            hasSearchBar: false,
            hasTopRow: true,
            bottomInset: bottomSafeInset,
            textScale: textScale,
          )
        : 24.0 + bottomSafeInset;

    return Scaffold(
      key: ValueKey('forum_topic_detail_${_topic.id}'),
      appBar: AppBar(
        title: Text(_topic.title),
        actions: [
          if (_isSignedIn)
            IconButton(
              key: const ValueKey('forum_topic_subscribe_button'),
              tooltip: _isSubscribed ? 'Unsubscribe' : 'Subscribe',
              onPressed: _isTogglingSubscribe ? null : _toggleSubscription,
              icon: _isTogglingSubscribe
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      _isSubscribed
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_none_rounded,
                    ),
            ),
          if (_isOwnTopic)
            PopupMenuButton<String>(
              key: const ValueKey('forum_topic_owner_menu'),
              tooltip: 'Topic options',
              onSelected: (value) {
                if (value == 'edit') {
                  _openEditTopicDialog();
                } else if (value == 'hide') {
                  _confirmAndHideTopic();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit topic')),
                PopupMenuItem(value: 'hide', child: Text('Hide topic')),
              ],
            ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isLoading
                ? null
                : () => _loadPosts(_page, forceRefresh: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              key: const ValueKey('forum_topic_detail_content_stack'),
              children: [
                Positioned.fill(
                  child: _isLoading && _posts.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null && _posts.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(24),
                            child: ExpressiveErrorCard(
                              message: _error!,
                              onRetry: () =>
                                  _loadPosts(_page, forceRefresh: true),
                            ),
                          ),
                        )
                      : _posts.isEmpty
                      ? const Center(
                          child: SingleChildScrollView(
                            padding: EdgeInsets.all(24),
                            child: ExpressiveEmptyState(
                              icon: Icons.forum_outlined,
                              title: 'No posts in this topic yet.',
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: primaryScrollController,
                          padding: EdgeInsets.fromLTRB(
                            12,
                            12,
                            12,
                            listBottomPadding,
                          ),
                          itemCount: _posts.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final post = _posts[index];
                            final isOwnPost = _isOwnCreator(post.creatorName);
                            final shouldAutoLoadVotes =
                                post.voteScore != null ||
                                (index == 0 &&
                                    _page == 1 &&
                                    _topic.categoryId == 2);
                            return Card(
                              key: ValueKey('forum_post_${post.id}'),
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
                                        Expanded(
                                          child: Text(
                                            post.creatorName ??
                                                (post.creatorId != null
                                                    ? 'User #${post.creatorId}'
                                                    : 'Unknown'),
                                            style: theme.textTheme.labelLarge
                                                ?.copyWith(
                                                  color: colors.primary,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                        if (post.isHidden) ...[
                                          const AppStatusPill(
                                            label: 'Hidden',
                                            tone: AppStatusTone.neutral,
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        Text(
                                          '#${post.id}',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    DTextView(
                                      text: post.body,
                                      baseHost: host,
                                      onOpenTagSearch:
                                          widget.onSearchTagQuery == null
                                          ? null
                                          : (query) {
                                              Navigator.of(context)
                                                  .popUntil((r) => r.isFirst);
                                              widget.onSearchTagQuery!(query);
                                            },
                                    ),
                                    if (post.warningType != null) ...[
                                      const SizedBox(height: 8),
                                      ExpressiveBannerCard(
                                        message:
                                            'Staff notice: ${post.warningType}',
                                        tone: ExpressiveBannerTone.error,
                                        padding: const EdgeInsets.all(8),
                                      ),
                                    ],
                                    if (account != null && post.id > 0) ...[
                                      const SizedBox(height: 8),
                                      ForumPostVoteBar(
                                        account: account,
                                        apiClient: widget.apiClient,
                                        forumPostId: post.id,
                                        interactionsApi: _interactionsApi,
                                        initialVoteScore: post.voteScore,
                                        autoLoadVotes: shouldAutoLoadVotes,
                                      ),
                                    ],
                                    if (_canReply || isOwnPost) ...[
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        children: [
                                          if (_canReply)
                                            TextButton.icon(
                                              key: ValueKey(
                                                'forum_post_quote_${post.id}',
                                              ),
                                              style: TextButton.styleFrom(
                                                minimumSize: const Size(0, 32),
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4,
                                                    ),
                                              ),
                                              onPressed: () => _quotePost(post),
                                              icon: const Icon(
                                                Icons.format_quote_rounded,
                                                size: 16,
                                              ),
                                              label: const Text('Quote'),
                                            ),
                                          if (isOwnPost)
                                            TextButton.icon(
                                              key: ValueKey(
                                                'forum_post_edit_${post.id}',
                                              ),
                                              style: TextButton.styleFrom(
                                                minimumSize: const Size(0, 32),
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4,
                                                    ),
                                              ),
                                              onPressed: () =>
                                                  _openEditPostDialog(post),
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 16,
                                              ),
                                              label: const Text('Edit'),
                                            ),
                                          if (isOwnPost && !post.isHidden)
                                            TextButton.icon(
                                              key: ValueKey(
                                                'forum_post_hide_${post.id}',
                                              ),
                                              style: TextButton.styleFrom(
                                                foregroundColor: colors.error,
                                                minimumSize: const Size(0, 32),
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4,
                                                    ),
                                              ),
                                              onPressed: () =>
                                                  _confirmAndHidePost(post),
                                              icon: const Icon(
                                                Icons.visibility_off_outlined,
                                                size: 16,
                                              ),
                                              label: const Text('Hide'),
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
                if (showPager)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 8,
                    child: SafeArea(
                      top: false,
                      bottom: !_canReply,
                      child: Center(
                        child: ListingPagerBar(
                          page: _page,
                          canGoPrevious: _page > 1 && !_isLoading,
                          canGoNext: _hasNextPage && !_isLoading,
                          isLoading: _isLoading,
                          onPrevious: () => _loadPosts(_page - 1),
                          onNext: () => _loadPosts(_page + 1),
                          onJumpToPage: (target) => _loadPosts(target),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_canReply)
            Material(
              color: colors.surfaceContainerLow,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: colors.outlineVariant.withValues(
                        alpha: isAmoledDarkTheme(context) ? 0.42 : 0.35,
                      ),
                    ),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MarkdownDTextHelper(
                          key: const ValueKey('forum_reply_markdown_helper'),
                          controller: _replyController,
                          enabled: !_isSendingReply,
                          scrollableToolbar: true,
                          padding: const EdgeInsets.only(bottom: 8),
                        ),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final scaledBase = MediaQuery.textScalerOf(context)
                                .scale(14);
                            final stackReply =
                                constraints.maxWidth < 360 && scaledBase >= 21;
                            final field = TextField(
                              key: const ValueKey('forum_reply_input'),
                              controller: _replyController,
                              minLines: 1,
                              maxLines: 4,
                              decoration: InputDecoration(
                                hintText: 'Write a reply…',
                                filled: true,
                                fillColor: colors.surfaceContainerHigh,
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: BorderSide(
                                    color: colors.outlineVariant.withValues(
                                      alpha: isAmoledDarkTheme(context)
                                          ? 0.42
                                          : 0.35,
                                    ),
                                  ),
                                ),
                              ),
                            );
                            final sendButton = FilledButton.icon(
                              key: const ValueKey('forum_reply_send_button'),
                              onPressed: _isSendingReply ? null : _sendReply,
                              icon: _isSendingReply
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.send_rounded, size: 18),
                              label: const Text('Reply'),
                            );
                            if (stackReply) {
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  field,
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
                                Expanded(child: field),
                                const SizedBox(width: 8),
                                sendButton,
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
