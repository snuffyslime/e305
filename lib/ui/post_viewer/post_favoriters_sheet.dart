import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../widgets/expressive_ui.dart';

/// Shows a paginated Material 3 modal bottom sheet listing users who favorited
/// [postId] (`GET /posts/{postId}/favorites.json`), with user level badges,
/// tap-to-open-user, and quick tap-to-search-their-favorites (`fav:<username>`).
Future<void> showPostFavoritersSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int postId,
  int? totalFavCount,
  SetsAndPoolsApi? api,
  int pageSize = 60,
  void Function(PostFavoriterUser user)? onOpenUser,
  void Function(String tagQuery)? onSearchFavorites,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: 0.72,
    builder: (sheetContext) => _PostFavoritersSheetBody(
      api: api ?? SetsAndPoolsApi(apiClient),
      account: account,
      postId: postId,
      totalFavCount: totalFavCount,
      pageSize: pageSize,
      onOpenUser: onOpenUser,
      onSearchFavorites: onSearchFavorites,
    ),
  );
}

class _PostFavoritersSheetBody extends StatefulWidget {
  const _PostFavoritersSheetBody({
    required this.api,
    required this.account,
    required this.postId,
    this.totalFavCount,
    required this.pageSize,
    this.onOpenUser,
    this.onSearchFavorites,
  });

  final SetsAndPoolsApi api;
  final SiteAccount account;
  final int postId;
  final int? totalFavCount;
  final int pageSize;
  final void Function(PostFavoriterUser user)? onOpenUser;
  final void Function(String tagQuery)? onSearchFavorites;

  @override
  State<_PostFavoritersSheetBody> createState() =>
      _PostFavoritersSheetBodyState();
}

class _PostFavoritersSheetBodyState extends State<_PostFavoritersSheetBody> {
  CancelToken? _cancelToken;
  final List<PostFavoriterUser> _users = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  int _page = 1;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPage(1, reset: true);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadPage(int page, {required bool reset}) async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      if (reset) {
        _isLoading = true;
      } else {
        _isLoadingMore = true;
      }
      _error = null;
    });

    try {
      final fetched = await widget.api.fetchPostFavoriters(
        account: widget.account,
        postId: widget.postId,
        page: page,
        limit: widget.pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        if (reset) _users.clear();
        final existingIds = _users.map((u) => u.id).toSet();
        for (final user in fetched) {
          if (existingIds.add(user.id)) {
            _users.add(user);
          }
        }
        _page = page;
        _hasMore = fetched.length >= widget.pageSize;
        _isLoading = false;
        _isLoadingMore = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
        _isLoadingMore = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
        _isLoadingMore = false;
      });
    }
  }

  void _handleOpenUser(PostFavoriterUser user) {
    if (widget.onOpenUser != null) {
      Navigator.of(context).pop();
      widget.onOpenUser!(user);
    } else if (widget.onSearchFavorites != null) {
      _handleSearchFavorites(user);
    }
  }

  void _handleSearchFavorites(PostFavoriterUser user) {
    if (widget.onSearchFavorites == null) return;
    Navigator.of(context).pop();
    widget.onSearchFavorites!('fav:${user.name}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      key: const ValueKey('post_favoriters_sheet'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            padding: const EdgeInsets.only(bottom: 8),
            icon: Icons.favorite_rounded,
            title: 'Favorited by',
            subtitle: widget.totalFavCount != null
                ? 'Post #${widget.postId} · ${widget.totalFavCount} total'
                : 'Post #${widget.postId}',
            trailing: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: _isLoading
                    ? null
                    : () => _loadPage(1, reset: true),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          if (_error != null && _users.isNotEmpty) ...[
            ExpressiveBannerCard(
              tone: ExpressiveBannerTone.error,
              icon: Icons.error_outline_rounded,
              message: _error!,
            ),
            const SizedBox(height: 8),
          ],
          Flexible(
            child: _isLoading && _users.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : _error != null && _users.isEmpty
                ? ExpressiveErrorCard(
                    message: _error!,
                    onRetry: () => _loadPage(1, reset: true),
                  )
                : _users.isEmpty
                ? const ExpressiveEmptyState(
                    icon: Icons.favorite_border_rounded,
                    title: 'No public favoriters found for this post.',
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: _users.length + (_hasMore ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      if (index == _users.length) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Center(
                            child: FilledButton.tonal(
                              key: const ValueKey(
                                'favoriters_load_more_button',
                              ),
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

                      final user = _users[index];
                      final badgeColors = _levelBadgeColors(
                        user.level,
                        theme.colorScheme,
                      );
                      final initial = user.name.isNotEmpty
                          ? user.name[0].toUpperCase()
                          : '?';

                      return Material(
                        color: colors.surfaceContainerLow,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: amoledHairlineBorderSide(context),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          key: ValueKey('favoriter_user_${user.id}'),
                          leading: CircleAvatar(
                            backgroundColor: badgeColors.$1,
                            foregroundColor: badgeColors.$2,
                            child: Text(
                              initial,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          title: Text(
                            user.name,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                AppStatusPill(
                                  key: ValueKey(
                                    'favoriter_level_badge_${user.id}',
                                  ),
                                  label: user.levelString,
                                  backgroundColor: badgeColors.$1,
                                  foregroundColor: badgeColors.$2,
                                ),
                                if (user.favoriteCount != null)
                                  Text(
                                    '${user.favoriteCount} favs',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          trailing: widget.onSearchFavorites != null
                              ? IconButton(
                                  key: ValueKey(
                                    'favoriter_search_favs_${user.id}',
                                  ),
                                  tooltip: 'Search ${user.name}\'s favorites',
                                  onPressed: () =>
                                      _handleSearchFavorites(user),
                                  icon: const Icon(
                                    Icons.favorite_outline_rounded,
                                  ),
                                )
                              : null,
                          onTap:
                              (widget.onOpenUser != null ||
                                  widget.onSearchFavorites != null)
                              ? () => _handleOpenUser(user)
                              : null,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  /// Returns `(backgroundColor, foregroundColor)` for a user's e621 level.
  (Color, Color) _levelBadgeColors(int level, ColorScheme colors) {
    if (level >= 80) {
      // Admin
      return (colors.errorContainer, colors.onErrorContainer);
    }
    if (level >= 70) {
      // Moderator
      return (colors.tertiaryContainer, colors.onTertiaryContainer);
    }
    if (level >= 50) {
      // Staff / Janitor
      return (colors.primaryContainer, colors.onPrimaryContainer);
    }
    if (level >= 30) {
      // Privileged / Former Staff
      return (colors.secondaryContainer, colors.onSecondaryContainer);
    }
    if (level <= 10) {
      // Blocked / Anonymous
      return (colors.surfaceContainerHighest, colors.onSurfaceVariant);
    }
    // Member
    return (colors.surfaceContainerHigh, colors.onSurface);
  }
}
