import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_summary.dart';
import '../../data/social/user_profile_api.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/scroll_to_top_scope.dart';
import 'avatar_cropper_sheet.dart';

/// Rich Material 3 Expressive e621/e926 user profile screen featuring a hero
/// header, DText bio & commission info, activity metrics with recent Uploads &
/// Favorites carousels, and color-coded user feedbacks with category filtering.
class UserProfileScreen extends StatefulWidget {
  const UserProfileScreen({
    super.key,
    required this.idOrName,
    required this.account,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPost,
    this.onOpenPool,
    this.onOpenWiki,
    this.onOpenUser,
    this.onOpenStaffTools,
  });

  final String idOrName;
  final SiteAccount account;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPost;
  final void Function(int poolId)? onOpenPool;
  final void Function(String title)? onOpenWiki;
  final void Function(String idOrName)? onOpenUser;
  final void Function(UserProfileDetail profile)? onOpenStaffTools;

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen>
    with SingleTickerProviderStateMixin, AppScrollToTopStateMixin {
  late final TabController _tabController;
  final GlobalKey<NestedScrollViewState> _nestedScrollKey =
      GlobalKey<NestedScrollViewState>();
  int _lastActiveTabIndex = 0;

  @override
  bool scrollToTop() {
    var jumped = false;
    final nestedState = _nestedScrollKey.currentState;
    if (nestedState != null &&
        jumpScrollControllerToTop(nestedState.innerController)) {
      jumped = true;
    }
    if (jumpScrollControllerToTop(primaryScrollController)) {
      jumped = true;
    }
    return jumped;
  }

  void _handleTabChanged() {
    if (!_tabController.indexIsChanging) {
      _lastActiveTabIndex = _tabController.index;
    }
  }

  CancelToken? _profileCancelToken;
  CancelToken? _feedbackCancelToken;

  UserProfileDetail? _profile;
  bool _isLoadingProfile = true;
  String? _profileError;

  PostSummary? _avatarPost;
  bool _isLoadingAvatar = false;

  List<PostSummary> _recentUploads = const [];
  bool _isLoadingUploads = false;

  List<PostSummary> _recentFavorites = const [];
  bool _isLoadingFavorites = false;

  List<UserFeedbackItem> _feedbacks = const [];
  bool _isLoadingFeedbacks = false;
  bool _isLoadingMoreFeedbacks = false;
  bool _hasMoreFeedbacks = false;
  int _feedbackPage = 1;
  String? _feedbackError;
  String? _selectedFeedbackCategory; // null = All

  bool _isFixingCounts = false;

  static const int _carouselLimit = 12;
  static const int _feedbackPageSize = 40;

  UserProfileApi get _api => UserProfileApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_handleTabChanged);
    _loadProfile();
  }

  @override
  void didUpdateWidget(covariant UserProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.idOrName != widget.idOrName ||
        oldWidget.account.host != widget.account.host ||
        oldWidget.account.username != widget.account.username) {
      _selectedFeedbackCategory = null;
      _loadProfile();
    }
  }

  @override
  void dispose() {
    _profileCancelToken?.cancel('Disposed');
    _feedbackCancelToken?.cancel('Disposed');
    _tabController.removeListener(_handleTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  bool _isOwnProfile(UserProfileDetail profile) {
    if (widget.account.isAnonymous) return false;
    if (profile.isCurrentUserPayload) return true;
    final currentName = widget.account.username?.trim().toLowerCase();
    if (currentName == null || currentName.isEmpty) return false;
    return profile.name.trim().toLowerCase() == currentName;
  }

  Future<void> _loadProfile() async {
    _profileCancelToken?.cancel('Reload');
    _feedbackCancelToken?.cancel('Reload');
    final token = CancelToken();
    _profileCancelToken = token;

    setState(() {
      _isLoadingProfile = true;
      _profileError = null;
    });

    try {
      final profile = await _api.fetchUserProfile(
        account: widget.account,
        idOrName: widget.idOrName,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _profile = profile;
        _isLoadingProfile = false;
        _avatarPost = null;
        _recentUploads = const [];
        _recentFavorites = const [];
        _feedbacks = const [];
        _feedbackError = null;
      });

      // Kick off secondary data loads cleanly in parallel.
      _loadAvatarPost(profile, token);
      _loadRecentPosts(profile, token);
      _loadFeedbacks(
        profile: profile,
        category: _selectedFeedbackCategory,
        page: 1,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _profileError = error.message;
        _isLoadingProfile = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _profileError = '$error';
        _isLoadingProfile = false;
      });
    }
  }

  Future<void> _loadAvatarPost(
    UserProfileDetail profile,
    CancelToken token,
  ) async {
    final avatarId = profile.avatarId;
    if (avatarId == null || avatarId <= 0) return;

    setState(() => _isLoadingAvatar = true);
    try {
      final posts = await widget.apiClient.fetchPostsByIdsExtended(
        account: widget.account,
        ids: [avatarId],
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _avatarPost = posts.isNotEmpty && posts.first.isVisibleInPublicFeed
            ? posts.first
            : null;
        _isLoadingAvatar = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() => _isLoadingAvatar = false);
    }
  }

  Future<void> _loadRecentPosts(
    UserProfileDetail profile,
    CancelToken token,
  ) async {
    final username = profile.name.trim();
    if (username.isEmpty) return;

    setState(() {
      _isLoadingUploads = true;
      _isLoadingFavorites = true;
    });

    final uploadsFuture = widget.apiClient
        .fetchPosts(
          account: widget.account,
          tags: 'user:$username status:active',
          limit: _carouselLimit,
          cancelToken: token,
        )
        .then((posts) {
          if (!mounted || token.isCancelled) return;
          setState(() {
            _recentUploads = posts
                .where((p) => p.isVisibleInPublicFeed)
                .toList(growable: false);
            _isLoadingUploads = false;
          });
        })
        .catchError((_) {
          if (!mounted || token.isCancelled) return;
          setState(() => _isLoadingUploads = false);
        });

    final favoritesFuture = widget.apiClient
        .fetchPosts(
          account: widget.account,
          tags: 'fav:$username status:active',
          limit: _carouselLimit,
          cancelToken: token,
        )
        .then((posts) {
          if (!mounted || token.isCancelled) return;
          setState(() {
            _recentFavorites = posts
                .where((p) => p.isVisibleInPublicFeed)
                .toList(growable: false);
            _isLoadingFavorites = false;
          });
        })
        .catchError((_) {
          if (!mounted || token.isCancelled) return;
          setState(() => _isLoadingFavorites = false);
        });

    await Future.wait([uploadsFuture, favoritesFuture]);
  }

  Future<void> _loadFeedbacks({
    required UserProfileDetail profile,
    required String? category,
    required int page,
    bool append = false,
  }) async {
    _feedbackCancelToken?.cancel('Reload feedbacks');
    final token = CancelToken();
    _feedbackCancelToken = token;

    setState(() {
      if (append) {
        _isLoadingMoreFeedbacks = true;
      } else {
        _isLoadingFeedbacks = true;
      }
      _feedbackError = null;
      _feedbackPage = page;
    });

    try {
      final results = await _api.fetchUserFeedbacks(
        account: widget.account,
        userId: profile.id > 0 ? profile.id : null,
        userName: profile.id <= 0 ? profile.name : null,
        category: category,
        page: page,
        limit: _feedbackPageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _feedbacks = append ? [..._feedbacks, ...results] : results;
        _hasMoreFeedbacks = results.length >= _feedbackPageSize;
        _isLoadingFeedbacks = false;
        _isLoadingMoreFeedbacks = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _feedbackError = error.message;
        _isLoadingFeedbacks = false;
        _isLoadingMoreFeedbacks = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _feedbackError = '$error';
        _isLoadingFeedbacks = false;
        _isLoadingMoreFeedbacks = false;
      });
    }
  }

  void _selectFeedbackCategory(String? category) {
    if (_selectedFeedbackCategory == category) {
      scrollToTop();
      return;
    }
    setState(() {
      _selectedFeedbackCategory = category;
    });
    final profile = _profile;
    if (profile != null) {
      _loadFeedbacks(profile: profile, category: category, page: 1);
    }
  }

  List<UserFeedbackItem> get _visibleFeedbacks {
    final filter = _selectedFeedbackCategory;
    if (filter == null) return _feedbacks;
    return _feedbacks.where((item) => item.category == filter).toList();
  }

  Future<void> _handleFixCounts() async {
    if (_isFixingCounts) return;
    setState(() => _isFixingCounts = true);
    try {
      await _api.fixUserCounts(account: widget.account);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Account counts refreshed on the server.'),
        ),
      );
      await _loadProfile();
    } on ApiException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not fix counts: $error')));
    } finally {
      if (mounted) {
        setState(() => _isFixingCounts = false);
      }
    }
  }

  Future<void> _handleCropAvatar(UserProfileDetail profile) async {
    final avatarId = profile.avatarId;
    if (avatarId == null || avatarId <= 0) return;

    var post = _avatarPost;
    if (post == null) {
      try {
        final fetched = await widget.apiClient.fetchPostsByIds(
          account: widget.account,
          ids: [avatarId],
        );
        if (fetched.isNotEmpty) {
          post = fetched.first;
          if (mounted) setState(() => _avatarPost = post);
        }
      } catch (_) {}
    }

    if (!mounted) return;
    final imageUrl =
        post?.sampleUrl ??
        post?.fileUrl ??
        post?.previewUrl ??
        post?.previewWebp ??
        '';
    if (post == null || imageUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not load the current avatar post for cropping.'),
        ),
      );
      return;
    }

    final result = await showAvatarCropperSheet(
      context: context,
      account: widget.account,
      apiClient: widget.apiClient,
      postId: avatarId,
      imageUrl: imageUrl,
      imageWidth: post.width > 0 ? post.width : 1000,
      imageHeight: post.height > 0 ? post.height : 1000,
      userId: profile.id > 0 ? profile.id : null,
      userIdOrName: profile.name,
    );

    if (result != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Avatar cropped (${result.cropW}×${result.cropW} px at ${result.cropX}, ${result.cropY}).',
          ),
        ),
      );
      await _loadProfile();
    }
  }

  void _openUserTarget(String idOrName) {
    final clean = idOrName.trim();
    if (clean.isEmpty) return;
    if (widget.onOpenUser != null) {
      widget.onOpenUser!(clean);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(
          idOrName: clean,
          account: widget.account,
          apiClient: widget.apiClient,
          onSearchTagQuery: widget.onSearchTagQuery,
          onOpenPost: widget.onOpenPost,
          onOpenPool: widget.onOpenPool,
          onOpenWiki: widget.onOpenWiki,
          onOpenUser: widget.onOpenUser,
          onOpenStaffTools: widget.onOpenStaffTools,
        ),
      ),
    );
  }

  void _triggerSearch(String query) {
    if (widget.onSearchTagQuery != null) {
      widget.onSearchTagQuery!(query);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Search query: $query')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final title = profile?.name.isNotEmpty == true
        ? profile!.name
        : widget.idOrName;

    return Scaffold(
      key: const ValueKey('user_profile_screen'),
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (profile != null && widget.onOpenStaffTools != null)
            IconButton(
              key: const ValueKey('user_profile_staff_tools_button'),
              tooltip: 'Staff tools',
              onPressed: () => widget.onOpenStaffTools!(profile),
              icon: const Icon(Icons.admin_panel_settings_outlined),
            ),
          IconButton(
            key: const ValueKey('user_profile_refresh_button'),
            tooltip: 'Refresh profile',
            onPressed: _isLoadingProfile ? null : _loadProfile,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    if (_isLoadingProfile && _profile == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_profileError != null && _profile == null) {
      return Center(
        child: SingleChildScrollView(
          controller: primaryScrollController,
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ExpressiveErrorCard(
              message: _profileError!,
              onRetry: _loadProfile,
            ),
          ),
        ),
      );
    }

    final profile = _profile!;
    final isOwn = _isOwnProfile(profile);

    final tabBar = TabBar(
      controller: _tabController,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      onTap: (index) {
        if (!_tabController.indexIsChanging && index == _lastActiveTabIndex) {
          scrollToTop();
        }
        _lastActiveTabIndex = index;
      },
      tabs: [
        const Tab(text: 'About & Art'),
        const Tab(text: 'Activity & Stats'),
        Tab(text: 'Feedbacks (${profile.totalFeedbackCount})'),
      ],
    );

    final dividerColor = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context).color
        : colors.outlineVariant.withValues(alpha: 0.45);

    return NestedScrollView(
      key: _nestedScrollKey,
      controller: primaryScrollController,
      headerSliverBuilder: (context, innerBoxIsScrolled) => [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: _HeroHeaderCard(
              profile: profile,
              avatarPost: _avatarPost,
              isLoadingAvatar: _isLoadingAvatar,
              isOwnProfile: isOwn,
              isFixingCounts: _isFixingCounts,
              onTapAvatar: profile.avatarId != null && widget.onOpenPost != null
                  ? () => widget.onOpenPost!(profile.avatarId!)
                  : null,
              onTapFeedbackStanding: () => _tabController.animateTo(2),
              onTapUploads: () => _triggerSearch('user:${profile.name}'),
              onTapFavorites: () => _triggerSearch('fav:${profile.name}'),
              onTapFixCounts: isOwn ? _handleFixCounts : null,
              onTapCropAvatar: isOwn && profile.avatarId != null
                  ? () => _handleCropAvatar(profile)
                  : null,
            ),
          ),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _StickyTabBarDelegate(
            tabBar: tabBar,
            backgroundColor: colors.surface,
            dividerColor: dividerColor,
          ),
        ),
      ],
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildAboutTab(context, profile),
          _buildActivityTab(context, profile, isOwn),
          _buildFeedbacksTab(context, profile),
        ],
      ),
    );
  }

  Widget _buildAboutTab(BuildContext context, UserProfileDetail profile) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasAbout = profile.profileAbout.trim().isNotEmpty;
    final hasArtInfo = profile.profileArtinfo.trim().isNotEmpty;

    return ListView(
      key: const ValueKey('user_profile_about_tab'),
      primary: true,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        _ProfileSectionCard(
          icon: Icons.person_outline_rounded,
          title: 'About Me',
          child: hasAbout
              ? DTextView(
                  text: profile.profileAbout,
                  baseHost: widget.account.host,
                  onOpenTagSearch: widget.onSearchTagQuery,
                  onOpenPostId: widget.onOpenPost,
                  onOpenPoolId: widget.onOpenPool,
                  onOpenWiki: widget.onOpenWiki,
                )
              : Text(
                  'No bio added yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontStyle: FontStyle.italic,
                  ),
                ),
        ),
        const SizedBox(height: 12),
        _ProfileSectionCard(
          icon: Icons.palette_outlined,
          title: 'Commission & Art Info',
          child: hasArtInfo
              ? DTextView(
                  text: profile.profileArtinfo,
                  baseHost: widget.account.host,
                  onOpenTagSearch: widget.onSearchTagQuery,
                  onOpenPostId: widget.onOpenPost,
                  onOpenPoolId: widget.onOpenPool,
                  onOpenWiki: widget.onOpenWiki,
                )
              : Text(
                  'No commission or art info listed.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontStyle: FontStyle.italic,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildActivityTab(
    BuildContext context,
    UserProfileDetail profile,
    bool isOwn,
  ) {
    final colors = Theme.of(context).colorScheme;
    final metrics =
        <
          ({
            String label,
            String value,
            IconData icon,
            String? subtitle,
            VoidCallback? onTap,
          })
        >[
          (
            label: 'Uploads',
            value: _formatNumber(profile.postUploadCount),
            icon: Icons.cloud_upload_outlined,
            subtitle: null,
            onTap: () => _triggerSearch('user:${profile.name}'),
          ),
          (
            label: 'Favorites',
            value: _formatNumber(profile.favoriteCount),
            icon: Icons.favorite_outline_rounded,
            subtitle: null,
            onTap: () => _triggerSearch('fav:${profile.name}'),
          ),
          (
            label: 'Post Edits',
            value: _formatNumber(profile.postUpdateCount),
            icon: Icons.edit_note_rounded,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Comments',
            value: _formatNumber(profile.commentCount),
            icon: Icons.chat_bubble_outline_rounded,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Forum Posts',
            value: _formatNumber(profile.forumPostCount),
            icon: Icons.forum_outlined,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Wiki Edits',
            value: _formatNumber(profile.wikiPageVersionCount),
            icon: Icons.menu_book_outlined,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Artist Edits',
            value: _formatNumber(profile.artistVersionCount),
            icon: Icons.brush_outlined,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Pool Edits',
            value: _formatNumber(profile.poolVersionCount),
            icon: Icons.collections_bookmark_outlined,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Note Edits',
            value: _formatNumber(profile.noteUpdateCount),
            icon: Icons.sticky_note_2_outlined,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Flags',
            value: _formatNumber(profile.flagCount),
            icon: Icons.flag_outlined,
            subtitle: null,
            onTap: null,
          ),
          (
            label: 'Upload Slots',
            value: '${profile.uploadSlots}',
            subtitle: 'Base limit ${profile.baseUploadLimit}',
            icon: Icons.inventory_2_outlined,
            onTap: null,
          ),
          if (isOwn && profile.favoriteLimit != null)
            (
              label: 'Favorite Limit',
              value: _formatNumber(profile.favoriteLimit!),
              subtitle: '${_formatNumber(profile.favoriteCount)} used',
              icon: Icons.bookmarks_outlined,
              onTap: null,
            ),
          if (isOwn && profile.tagQueryLimit != null)
            (
              label: 'Tag Query Limit',
              value: '${profile.tagQueryLimit}',
              subtitle: null,
              icon: Icons.tag_rounded,
              onTap: null,
            ),
          if (isOwn && profile.remainingApiLimit != null)
            (
              label: 'API Quota Left',
              value: _formatNumber(profile.remainingApiLimit!),
              subtitle: null,
              icon: Icons.speed_rounded,
              onTap: null,
            ),
        ];

    return ListView(
      key: const ValueKey('user_profile_activity_tab'),
      primary: true,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale =
                MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
            var columns = constraints.maxWidth >= 720
                ? 4
                : constraints.maxWidth >= 480
                ? 3
                : 2;
            const spacing = 8.0;
            var tileWidth =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            if (columns > 1 && tileWidth < 160 && textScale >= 1.6) {
              columns = 1;
              tileWidth = constraints.maxWidth;
            }
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final metric in metrics)
                  SizedBox(
                    width: tileWidth,
                    child: AppMetricCard(
                      label: metric.label,
                      value: metric.value,
                      subtitle: metric.subtitle,
                      icon: metric.icon,
                      onTap: metric.onTap,
                      compact: tileWidth < 170,
                      backgroundColor: colors.surfaceContainerLow,
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        _PostPreviewCarousel(
          key: const ValueKey('user_profile_recent_uploads_carousel'),
          title: 'Recent Uploads',
          emptyLabel: 'No uploads to show.',
          posts: _recentUploads,
          isLoading: _isLoadingUploads,
          onSeeAll: () => _triggerSearch('user:${profile.name}'),
          onTapPost: (post) => widget.onOpenPost?.call(post.id),
        ),
        const SizedBox(height: 16),
        _PostPreviewCarousel(
          key: const ValueKey('user_profile_recent_favorites_carousel'),
          title: 'Recent Favorites',
          emptyLabel: 'No public favorites to show.',
          posts: _recentFavorites,
          isLoading: _isLoadingFavorites,
          onSeeAll: () => _triggerSearch('fav:${profile.name}'),
          onTapPost: (post) => widget.onOpenPost?.call(post.id),
        ),
      ],
    );
  }

  Widget _buildFeedbacksTab(BuildContext context, UserProfileDetail profile) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visible = _visibleFeedbacks;

    return ListView(
      key: const ValueKey('user_profile_feedbacks_tab'),
      primary: true,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        ListingFilterChipStrip.chips(
          chips: [
            ChoiceChip(
              key: const ValueKey('feedback_filter_all'),
              label: Text('All (${profile.totalFeedbackCount})'),
              selected: _selectedFeedbackCategory == null,
              onSelected: (_) => _selectFeedbackCategory(null),
            ),
            ChoiceChip(
              key: const ValueKey('feedback_filter_positive'),
              label: Text('Positive (${profile.positiveFeedbackCount})'),
              selected: _selectedFeedbackCategory == 'positive',
              selectedColor: colors.primaryContainer,
              checkmarkColor: colors.onPrimaryContainer,
              labelStyle: _selectedFeedbackCategory == 'positive'
                  ? theme.textTheme.labelLarge?.copyWith(
                      color: colors.onPrimaryContainer,
                    )
                  : null,
              onSelected: (_) => _selectFeedbackCategory('positive'),
            ),
            ChoiceChip(
              key: const ValueKey('feedback_filter_neutral'),
              label: Text('Neutral (${profile.neutralFeedbackCount})'),
              selected: _selectedFeedbackCategory == 'neutral',
              onSelected: (_) => _selectFeedbackCategory('neutral'),
            ),
            ChoiceChip(
              key: const ValueKey('feedback_filter_negative'),
              label: Text('Negative (${profile.negativeFeedbackCount})'),
              selected: _selectedFeedbackCategory == 'negative',
              selectedColor: colors.errorContainer,
              checkmarkColor: colors.onErrorContainer,
              labelStyle: _selectedFeedbackCategory == 'negative'
                  ? theme.textTheme.labelLarge?.copyWith(
                      color: colors.onErrorContainer,
                    )
                  : null,
              onSelected: (_) => _selectFeedbackCategory('negative'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_isLoadingFeedbacks && visible.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_feedbackError != null && visible.isEmpty)
          ExpressiveErrorCard(
            message: _feedbackError!,
            onRetry: () => _loadFeedbacks(
              profile: profile,
              category: _selectedFeedbackCategory,
              page: 1,
            ),
          )
        else if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: ExpressiveEmptyState(
              icon: Icons.reviews_outlined,
              title: _selectedFeedbackCategory == null
                  ? 'No user feedbacks recorded.'
                  : 'No $_selectedFeedbackCategory feedbacks found.',
            ),
          )
        else ...[
          for (final item in visible) ...[
            _FeedbackCard(
              item: item,
              baseHost: widget.account.host,
              onTapCreator: () => _openUserTarget(
                item.creatorName?.trim().isNotEmpty == true
                    ? item.creatorName!.trim()
                    : '${item.creatorId}',
              ),
              onOpenTagSearch: widget.onSearchTagQuery,
              onOpenPostId: widget.onOpenPost,
              onOpenPoolId: widget.onOpenPool,
              onOpenWiki: widget.onOpenWiki,
            ),
            const SizedBox(height: 8),
          ],
          if (_hasMoreFeedbacks)
            Center(
              child: FilledButton.tonal(
                onPressed: _isLoadingMoreFeedbacks
                    ? null
                    : () => _loadFeedbacks(
                        profile: profile,
                        category: _selectedFeedbackCategory,
                        page: _feedbackPage + 1,
                        append: true,
                      ),
                child: Text(
                  _isLoadingMoreFeedbacks ? 'Loading…' : 'Load more feedbacks',
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _HeroHeaderCard extends StatelessWidget {
  const _HeroHeaderCard({
    required this.profile,
    required this.avatarPost,
    required this.isLoadingAvatar,
    required this.isOwnProfile,
    required this.isFixingCounts,
    required this.onTapAvatar,
    required this.onTapFeedbackStanding,
    required this.onTapUploads,
    required this.onTapFavorites,
    required this.onTapFixCounts,
    required this.onTapCropAvatar,
  });

  final UserProfileDetail profile;
  final PostSummary? avatarPost;
  final bool isLoadingAvatar;
  final bool isOwnProfile;
  final bool isFixingCounts;
  final VoidCallback? onTapAvatar;
  final VoidCallback onTapFeedbackStanding;
  final VoidCallback onTapUploads;
  final VoidCallback onTapFavorites;
  final VoidCallback? onTapFixCounts;
  final VoidCallback? onTapCropAvatar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final avatarUrl =
        avatarPost?.preferredThumbnailUrl ??
        avatarPost?.sampleUrl ??
        avatarPost?.fileUrl;
    final joinedText = _formatDate(profile.createdAt);
    final cardSide = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45));

    return Card(
      key: const ValueKey('user_profile_hero_card'),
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Circular avatar
                GestureDetector(
                  onTap: onTapAvatar,
                  child: Container(
                    key: const ValueKey('user_profile_avatar'),
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.primaryContainer,
                      border: Border.all(
                        color: colors.primary.withValues(alpha: 0.45),
                        width: 2,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: avatarUrl != null && avatarUrl.isNotEmpty
                        ? CachedPostImage(
                            url: avatarUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                _AvatarFallback(name: profile.name),
                          )
                        : isLoadingAvatar
                        ? const Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : _AvatarFallback(name: profile.name),
                  ),
                ),
                const SizedBox(width: 16),
                // Name, badges, metadata
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.name,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        joinedText != null
                            ? '#${profile.id} • Joined $joinedText'
                            : '#${profile.id}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          AppStatusPill(
                            key: const ValueKey('user_profile_level_badge'),
                            label: profile.levelString,
                            backgroundColor: _levelBadgeBackground(
                              profile.level,
                              colors,
                            ),
                            foregroundColor: _levelBadgeForeground(
                              profile.level,
                              colors,
                            ),
                            icon: profile.level >= 50
                                ? Icons.shield_outlined
                                : Icons.person_rounded,
                          ),
                          if (profile.isVerified)
                            const AppStatusPill(
                              key: ValueKey('user_profile_verified_chip'),
                              label: 'Verified',
                              tone: AppStatusTone.secondary,
                              icon: Icons.verified_rounded,
                            ),
                          if (profile.isBanned)
                            const AppStatusPill(
                              key: ValueKey('user_profile_banned_chip'),
                              label: 'Banned',
                              tone: AppStatusTone.error,
                              icon: Icons.gavel_rounded,
                            ),
                          if (profile.canApprovePosts)
                            const AppStatusPill(
                              label: 'Approver',
                              tone: AppStatusTone.tertiary,
                              icon: Icons.check_circle_outline_rounded,
                            ),
                          if (profile.canUploadFree)
                            const AppStatusPill(
                              label: 'Upload Free',
                              tone: AppStatusTone.neutral,
                              icon: Icons.cloud_done_outlined,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Full-width Feedback summary row (tappable -> jumps to Feedbacks tab)
            SizedBox(
              width: double.infinity,
              child: Material(
                color: colors.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: isAmoledDarkTheme(context)
                      ? amoledHairlineBorderSide(context)
                      : BorderSide(
                          color: colors.outlineVariant.withValues(alpha: 0.35),
                        ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('user_profile_feedback_standing_pill'),
                  onTap: onTapFeedbackStanding,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final textScale =
                              MediaQuery.textScalerOf(context).scale(14.0) /
                              14.0;
                          final stackChips =
                              constraints.maxWidth < 290 || textScale >= 1.5;

                          final pills = Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              AppStatusPill(
                                key: const ValueKey(
                                  'user_profile_feedback_positive_pill',
                                ),
                                label: '+${profile.positiveFeedbackCount}',
                                tone: AppStatusTone.primary,
                                useMediumLabel: true,
                              ),
                              AppStatusPill(
                                key: const ValueKey(
                                  'user_profile_feedback_neutral_pill',
                                ),
                                label: '=${profile.neutralFeedbackCount}',
                                tone: AppStatusTone.neutral,
                                useMediumLabel: true,
                              ),
                              AppStatusPill(
                                key: const ValueKey(
                                  'user_profile_feedback_negative_pill',
                                ),
                                label: '-${profile.negativeFeedbackCount}',
                                tone: AppStatusTone.error,
                                useMediumLabel: true,
                              ),
                            ],
                          );

                          final chevron = Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          );

                          if (stackChips) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.rate_review_outlined,
                                      size: 20,
                                      color: colors.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Feedback',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: colors.onSurface,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    chevron,
                                  ],
                                ),
                                const SizedBox(height: 8),
                                pills,
                              ],
                            );
                          }

                          return Row(
                            children: [
                              Icon(
                                Icons.rate_review_outlined,
                                size: 20,
                                color: colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Feedback',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: pills,
                                ),
                              ),
                              const SizedBox(width: 4),
                              chevron,
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // Quick action buttons
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('user_profile_uploads_button'),
                  onPressed: onTapUploads,
                  icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                  label: Text(
                    'Uploads (${_formatNumber(profile.postUploadCount)})',
                  ),
                ),
                FilledButton.tonalIcon(
                  key: const ValueKey('user_profile_favorites_button'),
                  onPressed: onTapFavorites,
                  icon: const Icon(Icons.favorite_outline_rounded, size: 18),
                  label: Text(
                    'Favorites (${_formatNumber(profile.favoriteCount)})',
                  ),
                ),
                if (onTapFixCounts != null)
                  OutlinedButton.icon(
                    key: const ValueKey('user_profile_fix_counts_button'),
                    onPressed: isFixingCounts ? null : onTapFixCounts,
                    icon: isFixingCounts
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 18),
                    label: Text(
                      isFixingCounts ? 'Fixing counts…' : 'Fix my counts',
                    ),
                  ),
                if (onTapCropAvatar != null)
                  OutlinedButton.icon(
                    key: const ValueKey('user_profile_crop_avatar_button'),
                    onPressed: onTapCropAvatar,
                    icon: const Icon(Icons.crop_rounded, size: 18),
                    label: const Text('Crop avatar'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AvatarFallback extends StatelessWidget {
  const _AvatarFallback({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clean = name.trim();
    final initial = clean.isNotEmpty ? clean[0].toUpperCase() : '?';
    return Center(
      child: Text(
        initial,
        style: theme.textTheme.titleLarge?.copyWith(
          color: colors.onPrimaryContainer,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ProfileSectionCard extends StatelessWidget {
  const _ProfileSectionCard({
    required this.icon,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final cardSide = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35));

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
            AppSectionHeader(icon: icon, title: title),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _PostPreviewCarousel extends StatelessWidget {
  const _PostPreviewCarousel({
    super.key,
    required this.title,
    required this.emptyLabel,
    required this.posts,
    required this.isLoading,
    required this.onSeeAll,
    required this.onTapPost,
  });

  final String title;
  final String emptyLabel;
  final List<PostSummary> posts;
  final bool isLoading;
  final VoidCallback onSeeAll;
  final void Function(PostSummary post) onTapPost;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(
          title: title,
          trailing: TextButton(
            onPressed: onSeeAll,
            child: const Text('See all'),
          ),
        ),
        const SizedBox(height: 8),
        if (isLoading && posts.isEmpty)
          const SizedBox(
            height: 120,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (posts.isEmpty)
          ExpressiveBannerCard(
            message: emptyLabel,
            tone: ExpressiveBannerTone.info,
          )
        else
          Builder(
            builder: (context) {
              final extraScale =
                  (MediaQuery.textScalerOf(context).scale(11.0) / 11.0 - 1.0)
                      .clamp(0.0, 1.5)
                      .toDouble();
              final tileHeight = 132.0 + extraScale * 24.0;
              final tileWidth = 112.0 + extraScale * 36.0;
              return SizedBox(
                height: tileHeight,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: posts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final post = posts[index];
                    final thumbUrl =
                        post.preferredThumbnailUrl ??
                        post.sampleUrl ??
                        post.fileUrl;
                    return GestureDetector(
                      key: ValueKey('profile_carousel_post_${post.id}'),
                      onTap: () => onTapPost(post),
                      child: Container(
                        width: tileWidth,
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.fromBorderSide(
                            amoledHairlineBorderSide(context),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (thumbUrl != null && thumbUrl.isNotEmpty)
                              CachedPostImage(
                                url: thumbUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Center(
                                  child: Icon(
                                    Icons.image_outlined,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              )
                            else
                              Center(
                                child: Icon(
                                  Icons.image_outlined,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            Positioned(
                              left: 8,
                              right: 8,
                              bottom: 8,
                              child: Align(
                                alignment: Alignment.bottomLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.surfaceContainerHigh
                                        .withValues(alpha: 0.92),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '★ ${post.score}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
                    );
                  },
                ),
              );
            },
          ),
      ],
    );
  }
}

class _FeedbackCard extends StatelessWidget {
  const _FeedbackCard({
    required this.item,
    required this.baseHost,
    required this.onTapCreator,
    this.onOpenTagSearch,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenWiki,
  });

  final UserFeedbackItem item;
  final String baseHost;
  final VoidCallback onTapCreator;
  final void Function(String query)? onOpenTagSearch;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(String title)? onOpenWiki;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final (
      Color bg,
      Color border,
      AppStatusTone badgeTone,
      IconData icon,
      String label,
    ) = switch (item.category) {
      'positive' => (
        colors.primaryContainer.withValues(alpha: 0.45),
        colors.primary.withValues(alpha: 0.45),
        AppStatusTone.primary,
        Icons.thumb_up_alt_rounded,
        'Positive',
      ),
      'negative' => (
        colors.errorContainer.withValues(alpha: 0.55),
        colors.error.withValues(alpha: 0.45),
        AppStatusTone.error,
        Icons.warning_amber_rounded,
        'Negative',
      ),
      _ => (
        colors.surfaceContainerLow,
        colors.outlineVariant.withValues(alpha: 0.5),
        AppStatusTone.neutral,
        Icons.remove_circle_outline_rounded,
        'Neutral',
      ),
    };

    final createdText = _formatDate(item.createdAt);
    final cardSide =
        isAmoledDarkTheme(context) &&
            item.category != 'positive' &&
            item.category != 'negative'
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: border);

    return Card(
      key: ValueKey('user_feedback_card_${item.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: bg,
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
                    AppStatusPill(label: label, icon: icon, tone: badgeTone),
                    if (item.isDeleted)
                      const AppStatusPill(
                        label: 'Deleted',
                        tone: AppStatusTone.neutral,
                      ),
                  ],
                ),
                if (createdText != null)
                  Text(
                    createdText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                child: InkWell(
                  onTap: onTapCreator,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                    child: Text(
                      'By ${item.displayCreator}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            DTextView(
              text: item.body,
              baseHost: baseHost,
              onOpenTagSearch: onOpenTagSearch,
              onOpenPostId: onOpenPostId,
              onOpenPoolId: onOpenPoolId,
              onOpenWiki: onOpenWiki,
            ),
          ],
        ),
      ),
    );
  }
}

class _StickyTabBarDelegate extends SliverPersistentHeaderDelegate {
  const _StickyTabBarDelegate({
    required this.tabBar,
    required this.backgroundColor,
    required this.dividerColor,
  });

  final TabBar tabBar;
  final Color backgroundColor;
  final Color dividerColor;

  @override
  double get minExtent => tabBar.preferredSize.height + 1;

  @override
  double get maxExtent => tabBar.preferredSize.height + 1;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return SizedBox.expand(
      child: Material(
        color: backgroundColor,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: dividerColor)),
          ),
          child: tabBar,
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _StickyTabBarDelegate oldDelegate) {
    return oldDelegate.tabBar != tabBar ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.dividerColor != dividerColor;
  }
}

Color _levelBadgeBackground(int level, ColorScheme colors) {
  if (level >= 80) return colors.errorContainer;
  if (level >= 70) return colors.primaryContainer;
  if (level >= 50) return colors.tertiaryContainer;
  if (level >= 30) return colors.secondaryContainer;
  return colors.surfaceContainerHighest;
}

Color _levelBadgeForeground(int level, ColorScheme colors) {
  if (level >= 80) return colors.onErrorContainer;
  if (level >= 70) return colors.onPrimaryContainer;
  if (level >= 50) return colors.onTertiaryContainer;
  if (level >= 30) return colors.onSecondaryContainer;
  return colors.onSurfaceVariant;
}

String _formatNumber(int value) {
  final str = value.toString();
  final buffer = StringBuffer();
  final isNeg = str.startsWith('-');
  final digits = isNeg ? str.substring(1) : str;
  for (var i = 0; i < digits.length; i++) {
    final posFromRight = digits.length - i;
    if (i > 0 && posFromRight % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return isNeg ? '-$buffer' : '$buffer';
}

String? _formatDate(DateTime? date) {
  if (date == null) return null;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final local = date.toLocal();
  return '${months[local.month - 1]} ${local.day}, ${local.year}';
}
