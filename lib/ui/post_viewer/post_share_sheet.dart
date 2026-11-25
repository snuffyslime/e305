import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/share/native_share_service.dart';
import '../../data/share/post_media_share_service.dart';
import '../widgets/expressive_ui.dart';

/// Result returned when the user completes a share action from
/// [showPostShareSheet].
class PostShareResult {
  const PostShareResult({
    required this.message,
    required this.outcome,
    required this.sharedMediaDirectly,
  });

  final String message;
  final ShareOutcome outcome;
  final bool sharedMediaDirectly;
}

/// Opens an adaptive Material 3 Expressive sheet letting the user choose
/// between sharing the post URL or sharing the post's media file directly.
Future<PostShareResult?> showPostShareSheet({
  required BuildContext context,
  required PostSummary summary,
  PostDetail? detail,
  required String postUrl,
  NativeShareService? shareService,
  PostMediaShareService? mediaShareService,
}) {
  final resolvedShare = shareService ?? NativeShareService.instance;
  final resolvedMediaShare =
      mediaShareService ??
      (shareService != null
          ? PostMediaShareService(shareService: shareService)
          : PostMediaShareService.instance);
  final mediaInfo = PostShareMediaInfo.resolve(
    summary: summary,
    detail: detail,
  );

  return showAdaptiveModalSheet<PostShareResult>(
    context: context,
    maxDialogWidth: 460,
    builder: (sheetContext) => _PostShareSheetBody(
      postId: summary.id,
      postUrl: postUrl,
      mediaInfo: mediaInfo,
      shareService: resolvedShare,
      mediaShareService: resolvedMediaShare,
    ),
  );
}

class _PostShareSheetBody extends StatefulWidget {
  const _PostShareSheetBody({
    required this.postId,
    required this.postUrl,
    required this.mediaInfo,
    required this.shareService,
    required this.mediaShareService,
  });

  final int postId;
  final String postUrl;
  final PostShareMediaInfo? mediaInfo;
  final NativeShareService shareService;
  final PostMediaShareService mediaShareService;

  @override
  State<_PostShareSheetBody> createState() => _PostShareSheetBodyState();
}

class _PostShareSheetBodyState extends State<_PostShareSheetBody> {
  bool _isSharingLink = false;
  bool _isPreparingMedia = false;
  double? _mediaProgress;
  String? _errorMessage;
  CancelToken? _activeCancelToken;

  bool get _isBusy => _isSharingLink || _isPreparingMedia;

  @override
  void dispose() {
    _activeCancelToken?.cancel('Share sheet dismissed');
    _activeCancelToken = null;
    super.dispose();
  }

  Future<void> _handleShareLink() async {
    if (_isBusy) return;
    setState(() {
      _isSharingLink = true;
      _errorMessage = null;
    });
    try {
      final outcome = await widget.shareService.shareText(
        widget.postUrl,
        subject: 'Post #${widget.postId}',
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        PostShareResult(
          message: NativeShareService.confirmationMessage(
            outcome,
            sharedLabel: 'Share sheet opened',
            copiedLabel: 'Post link copied',
          ),
          outcome: outcome,
          sharedMediaDirectly: false,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSharingLink = false;
        _errorMessage = 'Could not share the post link. Please try again.';
      });
    }
  }

  Future<void> _handleShareMedia() async {
    final info = widget.mediaInfo;
    if (_isBusy || info == null) return;

    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;
    setState(() {
      _isPreparingMedia = true;
      _mediaProgress = null;
      _errorMessage = null;
    });

    try {
      final outcome = await widget.mediaShareService.sharePostMedia(
        info,
        cancelToken: cancelToken,
        onProgress: (progress) {
          if (!mounted || cancelToken.isCancelled) return;
          setState(() => _mediaProgress = progress);
        },
      );
      if (!mounted || cancelToken.isCancelled) return;
      _activeCancelToken = null;
      Navigator.of(context).pop(
        PostShareResult(
          message: widget.mediaShareService.confirmationMessage(outcome, info),
          outcome: outcome,
          sharedMediaDirectly: true,
        ),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      _activeCancelToken = null;
      setState(() {
        _isPreparingMedia = false;
        _mediaProgress = null;
        _errorMessage = error.isCancelled ? null : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      _activeCancelToken = null;
      setState(() {
        _isPreparingMedia = false;
        _mediaProgress = null;
        _errorMessage =
            'Could not prepare ${info.mediaKindLabel} to share. Try again or share the link instead.';
      });
    }
  }

  void _cancelMediaPreparation() {
    _activeCancelToken?.cancel('Cancelled by user');
    _activeCancelToken = null;
    if (!mounted) return;
    setState(() {
      _isPreparingMedia = false;
      _mediaProgress = null;
    });
  }

  IconData _mediaIconFor(PostShareMediaInfo? info) {
    if (info == null) return Icons.broken_image_outlined;
    if (info.isVideo) return Icons.videocam_outlined;
    if (info.isGif) return Icons.gif_box_outlined;
    if (info.isImage) return Icons.image_outlined;
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = widget.mediaInfo;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          bottomInset > 0 ? 16 : 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              icon: Icons.share_outlined,
              title: 'Share post #${widget.postId}',
              subtitle: 'Choose whether to share the link or the file itself.',
            ),
            const SizedBox(height: 16),
            _ShareOptionCard(
              key: const ValueKey('share_post_link_option'),
              icon: Icons.link_rounded,
              title: 'Share post link',
              subtitle: widget.postUrl,
              enabled: !_isBusy,
              isLoading: _isSharingLink,
              onTap: _handleShareLink,
            ),
            const SizedBox(height: 8),
            _ShareOptionCard(
              key: const ValueKey('share_post_file_option'),
              icon: _mediaIconFor(info),
              title: info?.directShareTitle ?? 'Share post file directly',
              subtitle:
                  info?.directShareSubtitle ??
                  'File unavailable for this post',
              enabled: !_isBusy && info != null,
              isLoading: _isPreparingMedia,
              onTap: info == null ? null : _handleShareMedia,
            ),
            if (_isPreparingMedia && info != null) ...[
              const SizedBox(height: 12),
              Container(
                key: const ValueKey('share_post_preparing_card'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.fromBorderSide(
                    isAmoledDarkTheme(context)
                        ? amoledHairlineBorderSide(context)
                        : BorderSide(
                            color: colors.outlineVariant.withValues(alpha: 0.4),
                          ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _mediaProgress == null
                                ? 'Preparing ${info.mediaKindLabel}…'
                                : 'Preparing ${info.mediaKindLabel}… ${(_mediaProgress! * 100).round()}%',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('share_post_cancel_button'),
                          onPressed: _cancelMediaPreparation,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(value: _mediaProgress),
                    ),
                  ],
                ),
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              ExpressiveBannerCard(
                key: const ValueKey('share_post_error_banner'),
                tone: ExpressiveBannerTone.error,
                icon: Icons.error_outline_rounded,
                message: _errorMessage!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ShareOptionCard extends StatelessWidget {
  const _ShareOptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.isLoading,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final bool isLoading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hairline = amoledHairlineBorderSide(context);

    return Material(
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: hairline,
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        enabled: enabled,
        onTap: enabled ? onTap : null,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 4,
        ),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: enabled
                ? colors.secondaryContainer
                : colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            color: enabled
                ? colors.onSecondaryContainer
                : colors.onSurfaceVariant.withValues(alpha: 0.5),
          ),
        ),
        title: Text(
          title,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: enabled
                ? colors.onSurface
                : colors.onSurface.withValues(alpha: 0.5),
          ),
        ),
        subtitle: Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: enabled
                ? colors.onSurfaceVariant
                : colors.onSurfaceVariant.withValues(alpha: 0.5),
          ),
        ),
        trailing: isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                Icons.chevron_right_rounded,
                color: enabled
                    ? colors.onSurfaceVariant
                    : colors.onSurfaceVariant.withValues(alpha: 0.4),
              ),
      ),
    );
  }
}
