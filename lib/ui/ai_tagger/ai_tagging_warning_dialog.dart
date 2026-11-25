import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../widgets/expressive_ui.dart';

/// Mandatory notice explaining the responsible purpose of AI auto-tagging.
const String kAiTaggingPurposeWarning =
    "The purpose of this feature is to make janitors' jobs easier by speeding up "
    "tagging and making uploaders' jobs easier if they don't know tags well. "
    'NOT making things harder by blindly uploading tags. Please review tags '
    'carefully before uploading.';

/// Displays a one-time, countdown-gated warning dialog explaining responsible
/// AI tag review.
///
/// The confirm button stays disabled until [countdownDuration] elapses so users
/// must pause and read the notice before acknowledging it. Returns `true` if
/// the user confirmed ("I understand — don't show again"), or `false`/`null` if
/// cancelled.
Future<bool?> showAiTaggingWarningDialog(
  BuildContext context, {
  Duration countdownDuration = const Duration(seconds: 10),
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _AiTaggingWarningDialog(countdownDuration: countdownDuration),
  );
}

class _AiTaggingWarningDialog extends StatefulWidget {
  const _AiTaggingWarningDialog({required this.countdownDuration});

  final Duration countdownDuration;

  @override
  State<_AiTaggingWarningDialog> createState() =>
      _AiTaggingWarningDialogState();
}

class _AiTaggingWarningDialogState extends State<_AiTaggingWarningDialog> {
  late int _remainingSeconds;
  late int _totalSeconds;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _totalSeconds = widget.countdownDuration.inSeconds.clamp(0, 60);
    _remainingSeconds = _totalSeconds;
    if (_remainingSeconds > 0) {
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          _remainingSeconds = (_remainingSeconds - 1).clamp(0, _totalSeconds);
          if (_remainingSeconds == 0) {
            timer.cancel();
          }
        });
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canAcknowledge = _remainingSeconds == 0;
    final progress = _totalSeconds == 0
        ? 1.0
        : ((_totalSeconds - _remainingSeconds) / _totalSeconds).clamp(0.0, 1.0);

    return ExpressiveDialog(
      key: const ValueKey('ai_tagging_warning_dialog'),
      icon: Icons.warning_amber_rounded,
      isDestructive: true,
      title: 'Please read before using AI Auto-Tagging',
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveBannerCard(
              tone: ExpressiveBannerTone.error,
              message: kAiTaggingPurposeWarning,
            ),
            const SizedBox(height: 16),
            LinearProgressIndicator(
              key: const ValueKey('ai_tagging_warning_progress'),
              value: progress,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 8),
            Text(
              canAcknowledge
                  ? 'You can now dismiss this warning permanently.'
                  : 'Please read carefully before continuing (${_remainingSeconds}s)…',
              key: const ValueKey('ai_tagging_warning_timer_text'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('ai_warning_cancel_button'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('ai_warning_acknowledge_button'),
          onPressed: canAcknowledge
              ? () => Navigator.of(context).pop(true)
              : null,
          child: Text(
            canAcknowledge
                ? "I understand — don't show again"
                : 'Wait ${_remainingSeconds}s…',
          ),
        ),
      ],
    );
  }
}
