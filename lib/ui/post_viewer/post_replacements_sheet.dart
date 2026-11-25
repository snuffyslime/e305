import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_history_flag_replacement_api.dart';
import '../../data/storage/app_storage_service.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

/// Interactive swipe-divider comparison widget overlaying two images
/// ("Before" on the left, "After" on the right) with a draggable vertical
/// divider handle and resolution / file-size comparison pills.
class BeforeAfterImageSlider extends StatefulWidget {
  const BeforeAfterImageSlider({
    super.key,
    this.beforeImageUrl,
    this.afterImageUrl,
    this.beforeWidget,
    this.afterWidget,
    this.beforeLabel = 'Current',
    this.afterLabel = 'Replacement',
    this.beforeResolution,
    this.afterResolution,
    this.beforeFileSizeBytes,
    this.afterFileSizeBytes,
    this.initialPosition = 0.5,
    this.aspectRatio = 4 / 3,
    this.onPositionChanged,
  });

  final String? beforeImageUrl;
  final String? afterImageUrl;
  final Widget? beforeWidget;
  final Widget? afterWidget;
  final String beforeLabel;
  final String afterLabel;
  final String? beforeResolution;
  final String? afterResolution;
  final int? beforeFileSizeBytes;
  final int? afterFileSizeBytes;
  final double initialPosition;
  final double aspectRatio;
  final ValueChanged<double>? onPositionChanged;

  @override
  State<BeforeAfterImageSlider> createState() => _BeforeAfterImageSliderState();
}

class _BeforeAfterImageSliderState extends State<BeforeAfterImageSlider> {
  late double _dividerFraction;

  @override
  void initState() {
    super.initState();
    _dividerFraction = widget.initialPosition.clamp(0.02, 0.98);
  }

  @override
  void didUpdateWidget(covariant BeforeAfterImageSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialPosition != widget.initialPosition) {
      _dividerFraction = widget.initialPosition.clamp(0.02, 0.98);
    }
  }

  void _updateFraction(double next) {
    final clamped = next.clamp(0.02, 0.98);
    if (clamped == _dividerFraction) return;
    setState(() => _dividerFraction = clamped);
    widget.onPositionChanged?.call(clamped);
  }

  Widget _buildLayer({
    required Widget? overrideWidget,
    required String? imageUrl,
    required String fallbackLabel,
    required ColorScheme colors,
  }) {
    if (overrideWidget != null) {
      return SizedBox.expand(child: overrideWidget);
    }
    if (imageUrl != null && imageUrl.trim().isNotEmpty) {
      return SizedBox.expand(
        child: CachedPostImage(
          url: imageUrl.trim(),
          fit: BoxFit.contain,
          showProgressIndicator: true,
          errorBuilder: (_, _, _) => _ImageUnavailablePlaceholder(
            label: fallbackLabel,
            colors: colors,
          ),
        ),
      );
    }
    return _ImageUnavailablePlaceholder(
      label: fallbackLabel,
      colors: colors,
    );
  }

  String _composeMetaText(String? resolution, int? bytes) {
    final parts = <String>[];
    if (resolution != null && resolution.trim().isNotEmpty) {
      parts.add(resolution.trim());
    }
    if (bytes != null && bytes > 0) {
      parts.add(formatFileSize(bytes));
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final beforeMeta = _composeMetaText(
      widget.beforeResolution,
      widget.beforeFileSizeBytes,
    );
    final afterMeta = _composeMetaText(
      widget.afterResolution,
      widget.afterFileSizeBytes,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: widget.aspectRatio,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final dividerX = width * _dividerFraction;

                return Semantics(
                  label: 'Before and after image comparison slider',
                  value: '${(_dividerFraction * 100).round()}%',
                  child: GestureDetector(
                    key: const ValueKey('before_after_slider_gesture'),
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (details) {
                      if (width <= 0) return;
                      _updateFraction(
                        _dividerFraction + (details.delta.dx / width),
                      );
                    },
                    onTapDown: (details) {
                      if (width <= 0) return;
                      _updateFraction(details.localPosition.dx / width);
                    },
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // After / replacement full background
                          _buildLayer(
                            overrideWidget: widget.afterWidget,
                            imageUrl: widget.afterImageUrl,
                            fallbackLabel: '${widget.afterLabel} preview unavailable',
                            colors: colors,
                          ),
                          // Before / current clipped to [0 .. dividerX]
                          ClipRect(
                            key: const ValueKey('before_after_clip_rect'),
                            clipper: _HorizontalSplitClipper(_dividerFraction),
                            child: _buildLayer(
                              overrideWidget: widget.beforeWidget,
                              imageUrl: widget.beforeImageUrl,
                              fallbackLabel:
                                  '${widget.beforeLabel} preview unavailable',
                              colors: colors,
                            ),
                          ),
                          // Corner label pills
                          Positioned(
                            top: 8,
                            left: 8,
                            child: AppStatusPill(
                              label: widget.beforeLabel,
                              backgroundColor: Colors.black.withValues(
                                alpha: 0.65,
                              ),
                              foregroundColor: Colors.white,
                            ),
                          ),
                          Positioned(
                            top: 8,
                            right: 8,
                            child: AppStatusPill(
                              label: widget.afterLabel,
                              backgroundColor: colors.primary.withValues(
                                alpha: 0.85,
                              ),
                              foregroundColor: colors.onPrimary,
                            ),
                          ),
                          // Vertical divider line
                          Positioned(
                            left: (dividerX - 1).clamp(0.0, width - 2),
                            top: 0,
                            bottom: 0,
                            child: Container(
                              width: 2,
                              color: Colors.white,
                            ),
                          ),
                          // Draggable circular handle
                          Positioned(
                            left: (dividerX - 18).clamp(0.0, width - 36),
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: Container(
                                key: const ValueKey(
                                  'before_after_slider_handle',
                                ),
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.primary,
                                    width: 2,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.28,
                                      ),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Icon(
                                  Icons.compare_arrows_rounded,
                                  size: 20,
                                  color: colors.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (beforeMeta.isNotEmpty || afterMeta.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (beforeMeta.isNotEmpty)
                AppStatusPill(
                  key: const ValueKey('before_after_before_meta_pill'),
                  label: '${widget.beforeLabel}: $beforeMeta',
                  backgroundColor: colors.surfaceContainerHigh,
                  foregroundColor: colors.onSurface,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                ),
              if (afterMeta.isNotEmpty)
                AppStatusPill(
                  key: const ValueKey('before_after_after_meta_pill'),
                  label: '${widget.afterLabel}: $afterMeta',
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _HorizontalSplitClipper extends CustomClipper<Rect> {
  const _HorizontalSplitClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) {
    return Rect.fromLTRB(0, 0, size.width * fraction, size.height);
  }

  @override
  bool shouldReclip(covariant _HorizontalSplitClipper oldClipper) {
    return oldClipper.fraction != fraction;
  }
}

class _ImageUnavailablePlaceholder extends StatelessWidget {
  const _ImageUnavailablePlaceholder({
    required this.label,
    required this.colors,
  });

  final String label;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: colors.surfaceContainerHighest,
      padding: const EdgeInsets.all(16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.image_outlined,
              size: 28,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens a Material 3 modal bottom sheet for viewing existing replacements
/// for [postId] with [BeforeAfterImageSlider] comparisons and submitting a
/// new file or URL replacement (`POST /post_replacements.json`).
///
/// Returns `true` if a replacement was submitted during the session.
Future<bool?> showPostReplacementsSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int postId,
  PostHistoryFlagReplacementApi? api,
  AppStorageService? storageService,
  String? currentPostImageUrl,
  int? currentPostWidth,
  int? currentPostHeight,
  int? currentPostFileSize,
  String? currentPostFileExt,
  int initialTabIndex = 0,
  VoidCallback? onReplacementSubmitted,
}) {
  return showAdaptiveModalSheet<bool>(
    context: context,
    bottomSheetHeightFactor: 0.88,
    builder: (sheetContext) => _PostReplacementsSheetBody(
      api: api ?? PostHistoryFlagReplacementApi(apiClient),
      storageService: storageService,
      account: account,
      postId: postId,
      currentPostImageUrl: currentPostImageUrl,
      currentPostWidth: currentPostWidth,
      currentPostHeight: currentPostHeight,
      currentPostFileSize: currentPostFileSize,
      currentPostFileExt: currentPostFileExt,
      initialTabIndex: initialTabIndex,
      onReplacementSubmitted: onReplacementSubmitted,
    ),
  );
}

enum _ReplacementSourceMode { localFile, directUrl }

class _PostReplacementsSheetBody extends StatefulWidget {
  const _PostReplacementsSheetBody({
    required this.api,
    required this.account,
    required this.postId,
    this.storageService,
    this.currentPostImageUrl,
    this.currentPostWidth,
    this.currentPostHeight,
    this.currentPostFileSize,
    this.currentPostFileExt,
    required this.initialTabIndex,
    this.onReplacementSubmitted,
  });

  final PostHistoryFlagReplacementApi api;
  final AppStorageService? storageService;
  final SiteAccount account;
  final int postId;
  final String? currentPostImageUrl;
  final int? currentPostWidth;
  final int? currentPostHeight;
  final int? currentPostFileSize;
  final String? currentPostFileExt;
  final int initialTabIndex;
  final VoidCallback? onReplacementSubmitted;

  @override
  State<_PostReplacementsSheetBody> createState() =>
      _PostReplacementsSheetBodyState();
}

class _PostReplacementsSheetBodyState
    extends State<_PostReplacementsSheetBody> {
  CancelToken? _cancelToken;
  late int _selectedTab;
  final List<PostReplacementItem> _replacements = [];
  bool _isLoading = true;
  String? _loadError;
  bool _didSubmitAny = false;

  // Submit form state
  _ReplacementSourceMode _sourceMode = _ReplacementSourceMode.localFile;
  PickedMediaFile? _pickedFile;
  final _filePathController = TextEditingController();
  final _directUrlController = TextEditingController();
  final _reasonController = TextEditingController();
  final _sourceController = TextEditingController();
  bool _asPending = false;
  bool _isSubmitting = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTabIndex.clamp(0, 1);
    _loadReplacements();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _filePathController.dispose();
    _directUrlController.dispose();
    _reasonController.dispose();
    _sourceController.dispose();
    super.dispose();
  }

  String? get _currentResolutionLabel {
    final w = widget.currentPostWidth;
    final h = widget.currentPostHeight;
    if (w != null && w > 0 && h != null && h > 0) {
      return '$w×$h';
    }
    return null;
  }

  Future<void> _loadReplacements() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final fetched = await widget.api.fetchPostReplacements(
        account: widget.account,
        postId: widget.postId,
        limit: 50,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _replacements
          ..clear()
          ..addAll(fetched);
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loadError = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loadError = '$error';
        _isLoading = false;
      });
    }
  }

  Future<void> _pickLocalFile() async {
    final storage = widget.storageService;
    if (storage == null) return;
    try {
      final picked = await storage.pickMediaFile();
      if (!mounted || picked == null) return;
      setState(() {
        _pickedFile = picked;
        _filePathController.text = picked.path;
        _submitError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitError = '$error');
    }
  }

  Future<void> _submitReplacement() async {
    final reason = _reasonController.text.trim();
    if (reason.isEmpty) {
      setState(
        () => _submitError =
            'Explain why this replacement improves the post (e.g. higher resolution, artist fix).',
      );
      return;
    }

    String? filePath;
    String? fileName;
    String? replacementUrl;

    if (_sourceMode == _ReplacementSourceMode.localFile) {
      final path = _pickedFile?.path.trim() ?? _filePathController.text.trim();
      if (path.isEmpty) {
        setState(
          () => _submitError = 'Choose a local media file to upload.',
        );
        return;
      }
      filePath = path;
      fileName = _pickedFile?.name;
    } else {
      final url = _directUrlController.text.trim();
      if (url.isEmpty) {
        setState(
          () => _submitError = 'Enter a direct image or video URL.',
        );
        return;
      }
      replacementUrl = url;
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    try {
      await widget.api.createPostReplacement(
        account: widget.account,
        postId: widget.postId,
        filePath: filePath,
        fileName: fileName,
        replacementUrl: replacementUrl,
        reason: reason,
        source: _sourceController.text.trim().isEmpty
            ? null
            : _sourceController.text.trim(),
        asPending: _asPending,
      );
      if (!mounted) return;
      _didSubmitAny = true;
      widget.onReplacementSubmitted?.call();
      _pickedFile = null;
      _filePathController.clear();
      _directUrlController.clear();
      _reasonController.clear();
      _sourceController.clear();
      _asPending = false;
      setState(() {
        _isSubmitting = false;
        _selectedTab = 0;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Replacement submitted.')),
      );
      await _loadReplacements();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitError = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitError = '$error';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_didSubmitAny);
        }
      },
      child: Padding(
        key: const ValueKey('post_replacements_sheet'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
              icon: Icons.compare_rounded,
              title: 'Post replacements',
              subtitle: 'Post #${widget.postId}',
              trailing: [
                if (_selectedTab == 0)
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _isLoading ? null : _loadReplacements,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ListingFilterChipStrip<int>.chips(
              key: const ValueKey('post_replacements_tab_selector'),
              chips: [
                ChoiceChip(
                  avatar: const Icon(Icons.layers_outlined, size: 18),
                  label: Text(
                    _replacements.isEmpty
                        ? 'Replacements'
                        : 'Replacements (${_replacements.length})',
                  ),
                  selected: _selectedTab == 0,
                  backgroundColor: colors.surfaceContainerHigh,
                  onSelected: (selected) {
                    if (selected) setState(() => _selectedTab = 0);
                  },
                ),
                ChoiceChip(
                  avatar: const Icon(Icons.upload_file_rounded, size: 18),
                  label: const Text('Submit replacement'),
                  selected: _selectedTab == 1,
                  backgroundColor: colors.surfaceContainerHigh,
                  onSelected: (selected) {
                    if (selected) setState(() => _selectedTab = 1);
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _selectedTab == 0
                  ? _buildReplacementsList(theme, colors)
                  : _buildSubmitForm(theme, colors),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReplacementsList(ThemeData theme, ColorScheme colors) {
    if (_isLoading && _replacements.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_loadError != null && _replacements.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: ExpressiveErrorCard(
            message: _loadError!,
            onRetry: _loadReplacements,
          ),
        ),
      );
    }

    if (_replacements.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: ExpressiveEmptyState(
            icon: Icons.compare_rounded,
            title: 'No replacements yet',
            subtitle: 'No replacements have been submitted for this post yet.',
            action: FilledButton.tonalIcon(
              onPressed: () => setState(() => _selectedTab = 1),
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: const Text('Submit replacement'),
            ),
          ),
        ),
      );
    }

    return ListView.separated(
      itemCount: _replacements.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final item = _replacements[index];
        final statusTone = _replacementStatusTone(item.status);
        final beforeUrl =
            (item.originalUrl != null && item.originalUrl!.trim().isNotEmpty)
            ? item.originalUrl
            : widget.currentPostImageUrl;
        final afterUrl = item.bestReplacementUrl;
        final creatorLabel =
            (item.creatorName != null && item.creatorName!.trim().isNotEmpty)
            ? item.creatorName!.trim()
            : 'User #${item.creatorId}';

        return Material(
          key: ValueKey('post_replacement_card_${item.id}'),
          color: colors.surfaceContainerLow,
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
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    AppStatusPill(
                      key: ValueKey('replacement_status_badge_${item.id}'),
                      label: _capitalize(item.status),
                      tone: statusTone,
                    ),
                    Text(
                      'Replacement #${item.id}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (item.fileExt.trim().isNotEmpty)
                      AppStatusPill(
                        label: item.fileExt.toUpperCase(),
                        tone: AppStatusTone.neutral,
                      ),
                    Text(
                      'by $creatorLabel',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                BeforeAfterImageSlider(
                  key: ValueKey('replacement_slider_${item.id}'),
                  beforeImageUrl: beforeUrl,
                  afterImageUrl: afterUrl,
                  beforeLabel: 'Current',
                  afterLabel: 'Replacement',
                  beforeResolution: _currentResolutionLabel,
                  afterResolution: item.resolutionLabel,
                  beforeFileSizeBytes: widget.currentPostFileSize,
                  afterFileSizeBytes: item.fileSize > 0 ? item.fileSize : null,
                ),
                if (item.reason.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Reason',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  DTextView(
                    text: item.reason,
                    baseHost: widget.account.host,
                    textStyle: theme.textTheme.bodyMedium,
                  ),
                ],
                if (item.source.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Source: ${item.source.trim()}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSubmitForm(ThemeData theme, ColorScheme colors) {
    if (widget.account.isAnonymous) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: ExpressiveBannerCard(
          icon: Icons.lock_outline,
          tone: ExpressiveBannerTone.secondary,
          message:
              'Sign in to your ${widget.account.displayHost} account to submit post replacements.',
        ),
      );
    }

    final canUseNativePicker =
        widget.storageService?.supportsNativeFilePicker == true;

    return ListView(
      children: [
        if (_submitError != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ExpressiveBannerCard(
              key: const ValueKey('replacement_submit_error'),
              tone: ExpressiveBannerTone.error,
              message: _submitError!,
            ),
          ),
        ],
        ListingFilterChipStrip<_ReplacementSourceMode>.chips(
          key: const ValueKey('replacement_source_mode_selector'),
          chips: [
            ChoiceChip(
              avatar: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('Local file'),
              selected: _sourceMode == _ReplacementSourceMode.localFile,
              backgroundColor: colors.surfaceContainerHigh,
              onSelected: _isSubmitting
                  ? null
                  : (selected) {
                      if (selected) {
                        setState(() {
                          _sourceMode = _ReplacementSourceMode.localFile;
                          _submitError = null;
                        });
                      }
                    },
            ),
            ChoiceChip(
              avatar: const Icon(Icons.link_rounded, size: 18),
              label: const Text('Direct URL'),
              selected: _sourceMode == _ReplacementSourceMode.directUrl,
              backgroundColor: colors.surfaceContainerHigh,
              onSelected: _isSubmitting
                  ? null
                  : (selected) {
                      if (selected) {
                        setState(() {
                          _sourceMode = _ReplacementSourceMode.directUrl;
                          _submitError = null;
                        });
                      }
                    },
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_sourceMode == _ReplacementSourceMode.localFile) ...[
          if (canUseNativePicker) ...[
            OutlinedButton.icon(
              key: const ValueKey('replacement_pick_file_button'),
              onPressed: _isSubmitting ? null : _pickLocalFile,
              icon: const Icon(Icons.attach_file_rounded),
              label: Text(
                _pickedFile == null
                    ? 'Choose replacement file'
                    : 'Change file (${_pickedFile!.name})',
              ),
            ),
            if (_pickedFile != null) ...[
              const SizedBox(height: 8),
              Container(
                key: const ValueKey('replacement_picked_file_card'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colors.secondaryContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.insert_drive_file_outlined,
                      size: 18,
                      color: colors.onSecondaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_pickedFile!.name} (${formatFileSize(_pickedFile!.sizeBytes)})',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Clear file',
                      onPressed: _isSubmitting
                          ? null
                          : () => setState(() {
                              _pickedFile = null;
                              _filePathController.clear();
                            }),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            ],
          ] else ...[
            TextField(
              key: const ValueKey('replacement_file_path_field'),
              controller: _filePathController,
              enabled: !_isSubmitting,
              decoration: const InputDecoration(
                labelText: 'Local file path',
                hintText: '/path/to/better_version.png',
                prefixIcon: Icon(Icons.folder_open_rounded),
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ] else ...[
          TextField(
            key: const ValueKey('replacement_direct_url_field'),
            controller: _directUrlController,
            enabled: !_isSubmitting,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Direct replacement URL',
              hintText: 'https://example.com/high_res.png',
              prefixIcon: Icon(Icons.link_rounded),
              border: OutlineInputBorder(),
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('replacement_reason_field'),
          controller: _reasonController,
          enabled: !_isSubmitting,
          minLines: 2,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Reason (required)',
            hintText: 'Higher resolution, lossless PNG, artist fix, etc.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('replacement_source_field'),
          controller: _sourceController,
          enabled: !_isSubmitting,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Source URL (optional)',
            hintText: 'https://furaffinity.net/view/...',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey('replacement_as_pending_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Submit as pending'),
          subtitle: const Text(
            'Queue replacement for staff review instead of auto-approving.',
          ),
          value: _asPending,
          onChanged: _isSubmitting
              ? null
              : (value) => setState(() => _asPending = value),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('replacement_submit_button'),
          onPressed: _isSubmitting ? null : _submitReplacement,
          icon: _isSubmitting
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.onPrimary,
                  ),
                )
              : const Icon(Icons.cloud_upload_outlined),
          label: Text(
            _isSubmitting ? 'Uploading replacement…' : 'Submit replacement',
          ),
        ),
      ],
    );
  }
}

AppStatusTone _replacementStatusTone(String status) {
  return switch (status.toLowerCase()) {
    'approved' => AppStatusTone.primary,
    'rejected' => AppStatusTone.error,
    'promoted' => AppStatusTone.tertiary,
    _ => AppStatusTone.secondary,
  };
}

String _capitalize(String value) {
  if (value.isEmpty) return value;
  return value[0].toUpperCase() + value.substring(1);
}
