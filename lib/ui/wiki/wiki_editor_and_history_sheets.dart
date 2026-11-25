import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/posts/post_summary.dart';
import '../../data/wiki/wiki_help_artist_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/horizontal_swipe_scope.dart';

/// Outcome returned by [showWikiEditorSheet].
class WikiEditorResult {
  const WikiEditorResult({
    this.page,
    this.saved = false,
    this.deleted = false,
  });

  final WikiPageDetail? page;
  final bool saved;
  final bool deleted;
}

/// Extracts deduplicated positive post IDs referenced by `thumb #12345`
/// shortlinks inside a wiki DText [body], preserving order of appearance.
List<int> extractWikiThumbPostIds(String body) {
  if (body.isEmpty) return const [];
  final matches = RegExp(
    r'\bthumb\s+#(\d+)\b',
    caseSensitive: false,
  ).allMatches(body);
  final seen = <int>{};
  final result = <int>[];
  for (final match in matches) {
    final id = int.tryParse(match.group(1) ?? '');
    if (id != null && id > 0 && seen.add(id)) {
      result.add(id);
    }
  }
  return List.unmodifiable(result);
}

/// Returns whether a wiki page [title] represents a searchable tag rather than
/// a site meta/help/policy namespace (`help:*`, `howto:*`, `e621:*`,
/// `tag_group:*`, `list_of_*`, etc.).
bool isWikiTagEligibleForSamplePosts(String title) {
  final clean = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
  if (clean.isEmpty) return false;
  if (clean.contains(':')) return false;
  if (clean.startsWith('list_of_')) return false;
  return true;
}

// ---------------------------------------------------------------------------
// 1. WikiFeaturedPostsStrip
// ---------------------------------------------------------------------------

/// Horizontal thumbnail carousel showing a wiki page's explicit
/// `featured_posts` / `thumb #id` posts (fetched via `id:... status:any`),
/// optionally falling back to top sample posts for [fallbackTag] when no
/// explicit posts are referenced or all explicit posts are deleted/unavailable.
///
/// Omits itself cleanly when zero renderable posts exist (never displaying a
/// broken "could not be loaded" message), while keeping a retry banner only on
/// genuine network/server errors.
class WikiFeaturedPostsStrip extends StatefulWidget {
  const WikiFeaturedPostsStrip({
    super.key,
    required this.apiClient,
    required this.account,
    this.postIds = const [],
    this.fallbackTag,
    this.fallbackLimit = 6,
    this.padding = EdgeInsets.zero,
    this.onOpenPost,
    this.onOpenPostId,
    this.cacheService,
  });

  final E621ApiClient apiClient;
  final SiteAccount account;
  final List<int> postIds;
  final String? fallbackTag;
  final int fallbackLimit;
  final EdgeInsetsGeometry padding;
  final void Function(PostSummary post)? onOpenPost;
  final void Function(int postId)? onOpenPostId;
  final ImageCacheService? cacheService;

  @override
  State<WikiFeaturedPostsStrip> createState() => _WikiFeaturedPostsStripState();
}

class _WikiFeaturedPostsStripState extends State<WikiFeaturedPostsStrip> {
  static const int _maxIdsPerChunk = 40;

  CancelToken? _cancelToken;
  List<PostSummary> _posts = const [];
  bool _usingFallback = false;
  bool _isLoading = false;
  String? _error;

  String get _cleanFallbackTag {
    final raw = (widget.fallbackTag ?? '').trim();
    if (raw.isEmpty) return '';
    return raw.replaceAll(RegExp(r'\s+'), '_');
  }

  bool get _hasWork =>
      widget.postIds.any((id) => id > 0) || _cleanFallbackTag.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_hasWork) {
      _loadPosts();
    }
  }

  @override
  void didUpdateWidget(covariant WikiFeaturedPostsStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameIntList(oldWidget.postIds, widget.postIds) ||
        (oldWidget.fallbackTag ?? '').trim() !=
            (widget.fallbackTag ?? '').trim() ||
        oldWidget.account.host != widget.account.host ||
        oldWidget.account.username != widget.account.username) {
      if (!_hasWork) {
        _cancelToken?.cancel('Cleared');
        setState(() {
          _posts = const [];
          _usingFallback = false;
          _isLoading = false;
          _error = null;
        });
      } else {
        _loadPosts();
      }
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadPosts() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    final uniqueIds = <int>[];
    final seenIds = <int>{};
    for (final id in widget.postIds) {
      if (id > 0 && seenIds.add(id)) {
        uniqueIds.add(id);
      }
    }
    final fallbackTag = _cleanFallbackTag;

    setState(() {
      _isLoading = true;
      _error = null;
      _usingFallback = false;
    });

    try {
      var ordered = <PostSummary>[];
      if (uniqueIds.isNotEmpty) {
        final fetched = <PostSummary>[];
        for (var offset = 0; offset < uniqueIds.length; offset += _maxIdsPerChunk) {
          final end = (offset + _maxIdsPerChunk < uniqueIds.length)
              ? offset + _maxIdsPerChunk
              : uniqueIds.length;
          final chunk = uniqueIds.sublist(offset, end);
          final page = await widget.apiClient.fetchPosts(
            account: widget.account,
            tags: 'id:${chunk.join(',')} status:any',
            limit: chunk.length,
            cancelToken: token,
          );
          fetched.addAll(page);
        }
        if (!mounted || token.isCancelled) return;
        final byId = {
          for (final p in fetched)
            if (p.hasAvailableImage) p.id: p,
        };
        ordered = <PostSummary>[
          for (final id in uniqueIds)
            if (byId.containsKey(id)) byId[id]!,
        ];
      }

      if (ordered.isNotEmpty) {
        setState(() {
          _posts = ordered;
          _usingFallback = false;
          _isLoading = false;
          _error = null;
        });
        return;
      }

      if (fallbackTag.isNotEmpty) {
        try {
          final sampleLimit = widget.fallbackLimit.clamp(1, 12);
          final fallbackPosts = await widget.apiClient.fetchPosts(
            account: widget.account,
            tags: '$fallbackTag order:score',
            limit: sampleLimit,
            cancelToken: token,
          );
          if (!mounted || token.isCancelled) return;
          final visible = fallbackPosts
              .where((p) => p.isVisibleInPublicFeed)
              .take(sampleLimit)
              .toList(growable: false);
          setState(() {
            _posts = visible;
            _usingFallback = visible.isNotEmpty;
            _isLoading = false;
            _error = null;
          });
          return;
        } catch (_) {
          // Fallback tag sample probe is best-effort; omit section cleanly if
          // the wiki title is not a valid/populated tag.
          if (!mounted || token.isCancelled) return;
        }
      }

      setState(() {
        _posts = const [];
        _usingFallback = false;
        _isLoading = false;
        _error = null;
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

  void _handleTap(PostSummary post) {
    if (widget.onOpenPost != null) {
      widget.onOpenPost!(post);
      return;
    }
    widget.onOpenPostId?.call(post.id);
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasWork) return const SizedBox.shrink();

    final hasExplicitIds = widget.postIds.any((id) => id > 0);
    if (_isLoading && _posts.isEmpty && !hasExplicitIds) {
      return const SizedBox.shrink();
    }
    if (!_isLoading && _posts.isEmpty && _error == null) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final headerTitle = _posts.isNotEmpty
        ? (_usingFallback
              ? 'Example posts (${_posts.length})'
              : 'Featured posts (${_posts.length})')
        : 'Featured posts (${widget.postIds.length})';

    return Padding(
      padding: widget.padding,
      child: Column(
        key: const ValueKey('wiki_featured_posts_strip'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSectionHeader(
            icon: Icons.auto_awesome_rounded,
            title: headerTitle,
            trailing: _isLoading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          const SizedBox(height: 8),
          if (_error != null && _posts.isEmpty)
            ExpressiveBannerCard(
              message: _error!,
              tone: ExpressiveBannerTone.error,
              action: TextButton(
                onPressed: _loadPosts,
                child: const Text('Retry'),
              ),
            )
          else if (_isLoading && _posts.isEmpty)
            SizedBox(
              height: 112,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: widget.postIds.length.clamp(1, 5),
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, _) => Container(
                  width: 112,
                  height: 112,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.fromBorderSide(
                      amoledHairlineBorderSide(context),
                    ),
                  ),
                ),
              ),
            )
          else
            Builder(
              builder: (context) {
                final extraScale =
                    (MediaQuery.textScalerOf(context).scale(11.0) / 11.0 - 1.0)
                        .clamp(0.0, 1.5)
                        .toDouble();
                final tileHeight = 120.0 + extraScale * 24.0;
                final tileWidth = 116.0 + extraScale * 36.0;
                return SizedBox(
                  height: tileHeight,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _posts.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      final post = _posts[index];
                      final thumbUrl = post.preferredThumbnailUrl;
                      return SizedBox(
                        width: tileWidth,
                        child: Card(
                          key: ValueKey('wiki_featured_post_${post.id}'),
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          clipBehavior: Clip.antiAlias,
                          color: colors.surfaceContainerHigh,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: amoledHairlineBorderSide(context),
                          ),
                          child: InkWell(
                            onTap: () => _handleTap(post),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (thumbUrl != null && thumbUrl.isNotEmpty)
                                  CachedPostImage(
                                    url: thumbUrl,
                                    fit: BoxFit.cover,
                                    cacheService: widget.cacheService,
                                    errorBuilder: (_, _, _) => Center(
                                      child: Icon(
                                        Icons.broken_image_outlined,
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  )
                                else
                                  Center(
                                    child: Icon(
                                      Icons.image_not_supported_outlined,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                Positioned(
                                  left: 8,
                                  right: 8,
                                  bottom: 8,
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.inverseSurface
                                                .withValues(alpha: 0.88),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Text(
                                            '#${post.id}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onInverseSurface,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ),
                                      if (post.isVideo) ...[
                                        const SizedBox(width: 4),
                                        Container(
                                          padding: const EdgeInsets.all(4),
                                          decoration: BoxDecoration(
                                            color: colors.inverseSurface
                                                .withValues(alpha: 0.88),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.play_arrow_rounded,
                                            size: 16,
                                            color: colors.onInverseSurface,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2. showWikiEditorSheet
// ---------------------------------------------------------------------------

/// Opens an adaptive Material 3 dialog (wide viewports) or modal bottom sheet
/// (narrow viewports) to create or edit an e621/e926 wiki page.
Future<WikiEditorResult?> showWikiEditorSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  WikiHelpArtistApi? api,
  WikiPageDetail? existingPage,
  String? initialTitle,
  bool isStaff = false,
  bool isAdmin = false,
}) {
  final effectiveApi = api ?? WikiHelpArtistApi(apiClient);
  return showAdaptiveModalSheet<WikiEditorResult>(
    context: context,
    maxDialogWidth: 660,
    maxDialogHeight: 780,
    bottomSheetHeightFactor: null,
    builder: (modalContext) => _WikiEditorSheetBody(
      api: effectiveApi,
      account: account,
      existingPage: existingPage,
      initialTitle: initialTitle,
      isStaff: isStaff || isAdmin,
      isAdmin: isAdmin,
    ),
  );
}

class _WikiEditorSheetBody extends StatefulWidget {
  const _WikiEditorSheetBody({
    required this.api,
    required this.account,
    this.existingPage,
    this.initialTitle,
    required this.isStaff,
    required this.isAdmin,
  });

  final WikiHelpArtistApi api;
  final SiteAccount account;
  final WikiPageDetail? existingPage;
  final String? initialTitle;
  final bool isStaff;
  final bool isAdmin;

  @override
  State<_WikiEditorSheetBody> createState() => _WikiEditorSheetBodyState();
}

class _WikiEditorSheetBodyState extends State<_WikiEditorSheetBody> {
  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  late final TextEditingController _parentController;
  late final TextEditingController _otherNamesController;
  late final TextEditingController _featuredPostsController;
  late final TextEditingController _editReasonController;

  late bool _isLocked;
  late bool _isDeleted;
  bool _previewMode = false;
  bool _isSubmitting = false;
  String? _error;

  bool get _isEditing => widget.existingPage != null;

  @override
  void initState() {
    super.initState();
    final page = widget.existingPage;
    _titleController = TextEditingController(
      text: page?.title ?? widget.initialTitle ?? '',
    );
    _bodyController = TextEditingController(text: page?.body ?? '');
    _parentController = TextEditingController(text: page?.parent ?? '');
    _otherNamesController = TextEditingController(
      text: page?.otherNames.join(' ') ?? '',
    );
    _featuredPostsController = TextEditingController(
      text: page?.featuredPostsString ?? '',
    );
    _editReasonController = TextEditingController();
    _isLocked = page?.isLocked ?? false;
    _isDeleted = page?.isDeleted ?? false;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _parentController.dispose();
    _otherNamesController.dispose();
    _featuredPostsController.dispose();
    _editReasonController.dispose();
    super.dispose();
  }

  List<String> _parseOtherNames(String raw) {
    return raw
        .split(RegExp(r'[\s,]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final title = _titleController.text.trim();
    final body = resolveDTextForSubmit(_bodyController.text).dtext;
    if (title.isEmpty) {
      setState(() => _error = 'Wiki page title is required.');
      return;
    }
    if (body.trim().isEmpty && !_isDeleted) {
      setState(() => _error = 'Wiki page body cannot be empty.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    final parent = _parentController.text.trim();
    final otherNames = _parseOtherNames(_otherNamesController.text);
    final featuredPosts = parseFeaturedPostIds(_featuredPostsController.text);
    final editReason = _editReasonController.text.trim();

    try {
      if (_isEditing) {
        final existing = widget.existingPage!;
        await widget.api.updateWikiPage(
          account: widget.account,
          id: existing.id,
          title: title,
          body: body,
          parent: parent,
          otherNames: otherNames,
          featuredPosts: featuredPosts,
          editReason: editReason.isEmpty ? null : editReason,
          isLocked: widget.isStaff ? _isLocked : null,
          isDeleted: widget.isStaff ? _isDeleted : null,
        );
        final updated = existing.copyWith(
          title: title.replaceAll(RegExp(r'\s+'), '_'),
          body: body,
          parent: parent.isEmpty ? null : parent.replaceAll(RegExp(r'\s+'), '_'),
          clearParent: parent.isEmpty,
          otherNames: otherNames,
          featuredPosts: featuredPosts,
          isLocked: widget.isStaff ? _isLocked : existing.isLocked,
          isDeleted: widget.isStaff ? _isDeleted : existing.isDeleted,
        );
        if (!mounted) return;
        Navigator.of(context).pop(WikiEditorResult(page: updated, saved: true));
      } else {
        final created = await widget.api.createWikiPage(
          account: widget.account,
          title: title,
          body: body,
          parent: parent.isEmpty ? null : parent,
          otherNames: otherNames.isEmpty ? null : otherNames,
          featuredPosts: featuredPosts.isEmpty ? null : featuredPosts,
          editReason: editReason.isEmpty ? null : editReason,
          isLocked: widget.isStaff ? _isLocked : null,
          isDeleted: widget.isStaff ? _isDeleted : null,
        );
        if (!mounted) return;
        Navigator.of(context).pop(WikiEditorResult(page: created, saved: true));
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSubmitting = false;
      });
    }
  }

  Future<void> _confirmAndDelete() async {
    final existing = widget.existingPage;
    if (existing == null || _isSubmitting) return;

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete wiki page?',
      message:
          'Permanently delete "${existing.title}" (Admin action)? '
          'This cannot be undone.',
      confirmLabel: 'Delete',
      icon: Icons.delete_forever_rounded,
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      await widget.api.deleteWikiPage(
        account: widget.account,
        id: existing.id,
      );
      if (!mounted) return;
      Navigator.of(
        context,
      ).pop(WikiEditorResult(page: existing, deleted: true));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      key: const ValueKey('wiki_editor_sheet'),
      mainAxisSize: MainAxisSize.min,
      children: [
        ExpressiveHeaderBar(
          icon: _isEditing ? Icons.edit_note_rounded : Icons.note_add_rounded,
          title: _isEditing ? 'Edit Wiki Page' : 'New Wiki Page',
          trailing: [
            IconButton(
              tooltip: 'Close',
              onPressed: _isSubmitting
                  ? null
                  : () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  ExpressiveBannerCard(
                    message: _error!,
                    tone: ExpressiveBannerTone.error,
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  key: const ValueKey('wiki_editor_title_field'),
                  controller: _titleController,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    hintText: 'e.g. blue_eyes',
                    helperText: 'Spaces are normalized to underscores.',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Body (DText)',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment<bool>(
                            value: false,
                            label: Text(
                              'Write',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            icon: Icon(Icons.edit_outlined, size: 16),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            label: Text(
                              'Preview',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            icon: Icon(Icons.visibility_outlined, size: 16),
                          ),
                        ],
                        selected: {_previewMode},
                        onSelectionChanged: (selection) =>
                            setState(() => _previewMode = selection.first),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_previewMode)
                  Container(
                    key: const ValueKey('wiki_editor_preview_box'),
                    constraints: const BoxConstraints(minHeight: 140),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.fromBorderSide(
                        amoledHairlineBorderSide(context, alpha: 0.7),
                      ),
                    ),
                    child: _bodyController.text.trim().isEmpty
                        ? Text(
                            'Nothing to preview yet.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          )
                        : DTextView(
                            text: resolveDTextForSubmit(
                              _bodyController.text,
                            ).dtext,
                            baseHost: widget.account.host,
                          ),
                  )
                else ...[
                  TextField(
                    key: const ValueKey('wiki_editor_body_field'),
                    controller: _bodyController,
                    enabled: !_isSubmitting,
                    minLines: 6,
                    maxLines: 12,
                    decoration: const InputDecoration(
                      hintText: 'Write wiki content using DText…',
                    ),
                  ),
                  MarkdownDTextHelper(
                    key: const ValueKey('wiki_editor_markdown_helper'),
                    controller: _bodyController,
                    enabled: !_isSubmitting,
                    padding: const EdgeInsets.only(top: 8),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('wiki_editor_parent_field'),
                  controller: _parentController,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Parent wiki page (optional)',
                    hintText: 'e.g. eye_color',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('wiki_editor_other_names_field'),
                  controller: _otherNamesController,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Other names / aliases (optional)',
                    hintText: 'Space or comma separated aliases',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('wiki_editor_featured_posts_field'),
                  controller: _featuredPostsController,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Featured post IDs (optional)',
                    hintText: 'e.g. 12345 67890',
                    helperText:
                        'Shown as example thumbnails on the wiki page.',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('wiki_editor_reason_field'),
                  controller: _editReasonController,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Edit reason (optional)',
                    hintText: 'Summarize what you changed…',
                  ),
                ),
                if (widget.isStaff) ...[
                  const SizedBox(height: 12),
                  Card(
                    key: const ValueKey('wiki_editor_staff_controls'),
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: colors.surfaceContainerLow,
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                      leading: Icon(
                        Icons.admin_panel_settings_outlined,
                        color: colors.tertiary,
                      ),
                      title: const Text('Staff controls'),
                      childrenPadding: const EdgeInsets.fromLTRB(
                        12,
                        0,
                        12,
                        12,
                      ),
                      children: [
                        SwitchListTile(
                          key: const ValueKey('wiki_editor_locked_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Locked'),
                          subtitle: const Text(
                            'Prevent non-staff users from editing this page.',
                          ),
                          value: _isLocked,
                          onChanged: _isSubmitting
                              ? null
                              : (v) => setState(() => _isLocked = v),
                        ),
                        SwitchListTile(
                          key: const ValueKey('wiki_editor_deleted_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Deleted (soft)'),
                          subtitle: const Text(
                            'Mark this wiki page as soft-deleted.',
                          ),
                          value: _isDeleted,
                          onChanged: _isSubmitting
                              ? null
                              : (v) => setState(() => _isDeleted = v),
                        ),
                        if (_isEditing) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey(
                                'wiki_editor_admin_delete_button',
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: colors.error,
                                side: BorderSide(color: colors.error),
                              ),
                              onPressed: _isSubmitting
                                  ? null
                                  : _confirmAndDelete,
                              icon: const Icon(Icons.delete_forever_rounded),
                              label: const Text('Admin Delete Wiki Page'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              TextButton(
                onPressed: _isSubmitting
                    ? null
                    : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: const ValueKey('wiki_editor_save_button'),
                onPressed: _isSubmitting ? null : _submit,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_rounded),
                label: Text(_isEditing ? 'Save changes' : 'Create page'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 3. showWikiVersionsSheet
// ---------------------------------------------------------------------------

/// Opens an adaptive dialog / modal bottom sheet showing chronological wiki
/// revision history with change badges, inline body preview, and 1-tap Revert.
///
/// Returns `true` when the wiki page was reverted to an earlier revision.
Future<bool?> showWikiVersionsSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int wikiPageId,
  String? wikiTitle,
  WikiHelpArtistApi? api,
  bool? canRevert,
}) {
  final effectiveApi = api ?? WikiHelpArtistApi(apiClient);
  final allowRevert = canRevert ?? !account.isAnonymous;
  return showAdaptiveModalSheet<bool>(
    context: context,
    maxDialogWidth: 680,
    maxDialogHeight: 760,
    bottomSheetHeightFactor: 0.88,
    builder: (modalContext) => _WikiVersionsSheetBody(
      api: effectiveApi,
      account: account,
      wikiPageId: wikiPageId,
      wikiTitle: wikiTitle,
      canRevert: allowRevert,
    ),
  );
}

class _WikiVersionsSheetBody extends StatefulWidget {
  const _WikiVersionsSheetBody({
    required this.api,
    required this.account,
    required this.wikiPageId,
    this.wikiTitle,
    required this.canRevert,
  });

  final WikiHelpArtistApi api;
  final SiteAccount account;
  final int wikiPageId;
  final String? wikiTitle;
  final bool canRevert;

  @override
  State<_WikiVersionsSheetBody> createState() => _WikiVersionsSheetBodyState();
}

class _WikiVersionsSheetBodyState extends State<_WikiVersionsSheetBody> {
  static const int _pageSize = 30;
  CancelToken? _cancelToken;
  List<WikiVersionItem> _versions = const [];
  final Set<int> _expandedIds = {};
  bool _isLoading = true;
  int? _revertingVersionId;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  @override
  void initState() {
    super.initState();
    _loadPage(1);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadPage(int page) async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });

    try {
      final fetched = await widget.api.fetchWikiVersions(
        account: widget.account,
        wikiPageId: widget.wikiPageId,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _versions = fetched;
        _hasNextPage = fetched.length >= _pageSize;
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

  Future<void> _confirmAndRevert(WikiVersionItem version) async {
    if (_revertingVersionId != null) return;
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Revert wiki page?',
      message:
          'Revert "${widget.wikiTitle ?? version.title}" to version #${version.id} '
          'by ${version.displayUpdater}?',
      confirmLabel: 'Revert',
      icon: Icons.restore_rounded,
      confirmKey: const ValueKey('wiki_revert_confirm_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _revertingVersionId = version.id;
      _error = null;
    });

    try {
      await widget.api.revertWikiPage(
        account: widget.account,
        id: widget.wikiPageId,
        versionId: version.id,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _revertingVersionId = null;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _revertingVersionId = null;
        _error = '$error';
      });
    }
  }

  List<({String label, AppTagDiffTone tone})> _computeChangeBadges(
    WikiVersionItem current,
    WikiVersionItem? previous,
  ) {
    if (previous == null) {
      return const [(label: 'Initial revision', tone: AppTagDiffTone.neutral)];
    }
    final badges = <({String label, AppTagDiffTone tone})>[];
    if (current.title != previous.title) {
      badges.add((
        label: 'Title: ${previous.title} → ${current.title}',
        tone: AppTagDiffTone.accent,
      ));
    }
    if ((current.parent ?? '') != (previous.parent ?? '')) {
      final oldP = (previous.parent == null || previous.parent!.isEmpty)
          ? 'none'
          : previous.parent!;
      final newP = (current.parent == null || current.parent!.isEmpty)
          ? 'none'
          : current.parent!;
      badges.add((label: 'Parent: $oldP → $newP', tone: AppTagDiffTone.accent));
    }
    if (current.body != previous.body) {
      final delta = current.body.length - previous.body.length;
      final deltaLabel = delta == 0
          ? 'Body edited'
          : delta > 0
          ? 'Body +$delta chars'
          : 'Body $delta chars';
      badges.add((
        label: deltaLabel,
        tone: delta >= 0 ? AppTagDiffTone.added : AppTagDiffTone.removed,
      ));
    }
    if (!_sameStringList(current.otherNames, previous.otherNames)) {
      badges.add((label: 'Aliases updated', tone: AppTagDiffTone.neutral));
    }
    if (current.isLocked != previous.isLocked) {
      badges.add((
        label: current.isLocked ? 'Locked' : 'Unlocked',
        tone: AppTagDiffTone.warning,
      ));
    }
    if (current.isDeleted != previous.isDeleted) {
      badges.add((
        label: current.isDeleted ? 'Deleted' : 'Restored',
        tone: current.isDeleted
            ? AppTagDiffTone.removed
            : AppTagDiffTone.added,
      ));
    }
    if (badges.isEmpty) {
      badges.add((label: 'Metadata updated', tone: AppTagDiffTone.neutral));
    }
    return badges;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      key: const ValueKey('wiki_versions_sheet'),
      children: [
        ExpressiveHeaderBar(
          icon: Icons.history_rounded,
          title: 'Wiki Revision History',
          subtitle:
              (widget.wikiTitle != null && widget.wikiTitle!.isNotEmpty)
              ? widget.wikiTitle!.replaceAll('_', ' ')
              : null,
          trailing: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        if (_error != null && _versions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: ExpressiveBannerCard(
              message: _error!,
              tone: ExpressiveBannerTone.error,
            ),
          ),
        Expanded(
          child: AppHorizontalSwipeDetector(
            excludeScreenEdges: false,
            onStep: (delta) {
              if (_isLoading) return;
              if (delta > 0 && _hasNextPage) {
                final nextPage = _page + 1;
                if (!shouldShowPageSwitcher(context)) {
                  showTransientPageIndicator(context, nextPage);
                }
                _loadPage(nextPage);
              } else if (delta < 0 && _page > 1) {
                final prevPage = _page - 1;
                if (!shouldShowPageSwitcher(context)) {
                  showTransientPageIndicator(context, prevPage);
                }
                _loadPage(prevPage);
              }
            },
            child: ListingStateBody(
            isLoading: _isLoading,
            isEmpty: _versions.isEmpty,
            error: _error,
            emptyLabel: 'No revision history found for this wiki page.',
            onRetry: () => _loadPage(_page),
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _versions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final version = _versions[index];
                final older = index + 1 < _versions.length
                    ? _versions[index + 1]
                    : null;
                final badges = _computeChangeBadges(version, older);
                final isExpanded = _expandedIds.contains(version.id);
                final isReverting = _revertingVersionId == version.id;
                final isLatest = index == 0 && _page == 1;

                return Card(
                  key: ValueKey('wiki_version_card_${version.id}'),
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              AppStatusPill(
                                label: isLatest
                                    ? 'v#${version.id} · Latest'
                                    : 'v#${version.id}',
                                tone: isLatest
                                    ? AppStatusTone.primary
                                    : AppStatusTone.neutral,
                              ),
                              Text(
                                version.displayUpdater,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (version.updatedAt != null)
                                Text(
                                  _formatTimestamp(version.updatedAt!),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (version.reason != null &&
                            version.reason!.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Reason: ${version.reason}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontStyle: FontStyle.italic,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final badge in badges)
                              AppTagDiffChip(
                                label: badge.label,
                                tone: badge.tone,
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              TextButton.icon(
                                key: ValueKey(
                                  'wiki_version_preview_toggle_${version.id}',
                                ),
                                onPressed: () {
                                  setState(() {
                                    if (isExpanded) {
                                      _expandedIds.remove(version.id);
                                    } else {
                                      _expandedIds.add(version.id);
                                    }
                                  });
                                },
                                icon: Icon(
                                  isExpanded
                                      ? Icons.expand_less_rounded
                                      : Icons.preview_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  isExpanded ? 'Hide preview' : 'Preview body',
                                ),
                              ),
                              if (widget.canRevert)
                                FilledButton.tonalIcon(
                                  key: ValueKey(
                                    'wiki_version_revert_${version.id}',
                                  ),
                                  onPressed: _revertingVersionId != null
                                      ? null
                                      : () => _confirmAndRevert(version),
                                  icon: isReverting
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.restore_rounded,
                                          size: 18,
                                        ),
                                  label: const Text('Revert'),
                                ),
                            ],
                          ),
                        ),
                        if (isExpanded) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.fromBorderSide(
                                amoledHairlineBorderSide(context, alpha: 0.5),
                              ),
                            ),
                            child: version.body.trim().isEmpty
                                ? Text(
                                    '(Empty body)',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  )
                                : DTextView(
                                    text: version.body,
                                    baseHost: widget.account.host,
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
        ),
        if ((_page > 1 || _hasNextPage) && shouldShowPageSwitcher(context))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ListingPagerBar(
              page: _page,
              canGoPrevious: _page > 1 && !_isLoading,
              canGoNext: _hasNextPage && !_isLoading,
              onPrevious: () => _loadPage(_page - 1),
              onNext: () => _loadPage(_page + 1),
            ),
          ),
      ],
    );
  }
}

bool _sameIntList(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameStringList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _formatTimestamp(DateTime date) {
  final local = date.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}
