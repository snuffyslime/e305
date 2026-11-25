import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/dtext/markdown_to_dtext.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import 'dtext_view.dart';
import 'expressive_ui.dart';

export '../../data/dtext/markdown_to_dtext.dart';

enum _ComposerMode { write, preview }

/// Input syntax mode supported by [DTextComposerField].
enum DTextInputMode {
  /// Write raw e621 DText markup directly.
  dtext,

  /// Write standard Markdown, which is live-converted to e621 DText with
  /// real-time compatibility warnings for unsupported Markdown features.
  markdown,
}

/// Resolves [raw] text into e621 DText right before submitting to the API.
///
/// When [isMarkdown] is omitted, uses the global
/// [DTextInputPreferences.preferMarkdown] setting (which defaults to `false`,
/// i.e. native DText). When Markdown mode is inactive, returns [raw] untouched
/// with no warnings. When active, converts [raw] via [convertMarkdownToDText].
MarkdownToDTextResult resolveDTextForSubmit(
  String raw, {
  bool? isMarkdown,
}) {
  final useMarkdown = isMarkdown ?? DTextInputPreferences.preferMarkdown;
  if (!useMarkdown) {
    return MarkdownToDTextResult(dtext: raw, warnings: const []);
  }
  return convertMarkdownToDText(raw);
}

String _wrapControllerSelection(
  TextEditingController controller,
  String prefix,
  String suffix, {
  String placeholder = '',
}) {
  final value = controller.value;
  final text = value.text;
  final selection = value.selection;
  final start = selection.isValid ? selection.start : text.length;
  final end = selection.isValid ? selection.end : text.length;
  final selectedText = start < end ? text.substring(start, end) : placeholder;
  final replacement = '$prefix$selectedText$suffix';
  final nextText = text.replaceRange(start, end, replacement);
  final cursorOffset = start + prefix.length + selectedText.length;

  controller.value = TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(
      offset: start < end ? start + replacement.length : cursorOffset,
    ),
  );
  return nextText;
}

/// Reusable Material 3 Expressive DText composer with Write/Preview switching,
/// optional Markdown input mode with live compatibility warnings and a
/// collapsible "Generated DText" section (collapsed by default), a wrapping
/// formatting toolbar, character limit chip, instant local [DTextView]
/// rendering, and optional server verification via `POST /dtext_preview.json`.
class DTextComposerField extends StatefulWidget {
  const DTextComposerField({
    super.key,
    required this.controller,
    this.labelText,
    this.hintText = 'Write using e621 DText markup…',
    this.minLines = 4,
    this.maxLines = 10,
    this.maxLength,
    this.enabled = true,
    this.allowColor = false,
    this.toolsApi,
    this.apiClient,
    this.account,
    this.onChanged,
    this.onOpenUrl,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
    this.initialInputMode,
    this.allowMarkdownMode = true,
    this.onInputModeChanged,
    this.onMarkdownChanged,
  });

  static const String _defaultHintText = 'Write using e621 DText markup…';

  final TextEditingController controller;
  final String? labelText;
  final String hintText;
  final int minLines;
  final int maxLines;

  /// Optional e621 character limit (e.g., 50,000 for post descriptions or
  /// 10,000 for comments). Displays a live counter chip when set.
  final int? maxLength;

  final bool enabled;
  final bool allowColor;
  final TaggerUploaderToolsApi? toolsApi;
  final E621ApiClient? apiClient;
  final SiteAccount? account;
  final ValueChanged<String>? onChanged;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;

  /// Optional syntax mode override. When omitted (`null`, the default),
  /// reactively follows the global [DTextInputPreferences.preferMarkdownNotifier]
  /// setting (which defaults to native DText).
  final DTextInputMode? initialInputMode;

  /// Whether this composer honors global Markdown input mode.
  final bool allowMarkdownMode;

  /// Called whenever the effective input mode changes (e.g. from Settings).
  final ValueChanged<DTextInputMode>? onInputModeChanged;

  /// Called whenever live Markdown → DText conversion runs in Markdown mode.
  final ValueChanged<MarkdownToDTextResult>? onMarkdownChanged;

  @override
  State<DTextComposerField> createState() => _DTextComposerFieldState();
}

class _DTextComposerFieldState extends State<DTextComposerField> {
  static const Duration _markdownDebounceDelay = Duration(milliseconds: 120);
  static const int _syncConversionMaxChars = 400;

  _ComposerMode _mode = _ComposerMode.write;
  late DTextInputMode _inputMode;
  MarkdownToDTextResult _markdownResult = const MarkdownToDTextResult(
    dtext: '',
    warnings: [],
  );
  String _lastText = '';
  Timer? _markdownDebounceTimer;
  bool _isVerifyingServer = false;
  DTextPreviewResult? _serverPreview;
  String? _serverPreviewSourceText;
  String? _serverError;
  bool _showRawHtml = false;
  bool _showGeneratedDText = false;

  bool get _isMarkdownMode =>
      widget.allowMarkdownMode && _inputMode == DTextInputMode.markdown;

  String get _effectiveDText =>
      _isMarkdownMode ? _markdownResult.dtext : widget.controller.text;

  TaggerUploaderToolsApi? get _resolvedToolsApi =>
      widget.toolsApi ??
      (widget.apiClient != null
          ? TaggerUploaderToolsApi(widget.apiClient!)
          : null);

  bool get _canVerifyOnServer =>
      _resolvedToolsApi != null && widget.account != null;

  DTextInputMode _resolveInputMode() {
    if (!widget.allowMarkdownMode) return DTextInputMode.dtext;
    if (widget.initialInputMode != null) return widget.initialInputMode!;
    return DTextInputPreferences.preferMarkdown
        ? DTextInputMode.markdown
        : DTextInputMode.dtext;
  }

  @override
  void initState() {
    super.initState();
    _inputMode = _resolveInputMode();
    _lastText = widget.controller.text;
    if (_isMarkdownMode) {
      _markdownResult = convertMarkdownToDText(_lastText);
    }
    widget.controller.addListener(_onTextChanged);
    DTextInputPreferences.preferMarkdownNotifier.addListener(
      _onGlobalPreferenceChanged,
    );
  }

  @override
  void didUpdateWidget(covariant DTextComposerField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
      _lastText = widget.controller.text;
    }
    final nextMode = _resolveInputMode();
    if (nextMode != _inputMode || oldWidget.controller != widget.controller) {
      _markdownDebounceTimer?.cancel();
      _markdownDebounceTimer = null;
      _inputMode = nextMode;
      _lastText = widget.controller.text;
      _markdownResult = _isMarkdownMode
          ? convertMarkdownToDText(_lastText)
          : const MarkdownToDTextResult(dtext: '', warnings: []);
      if (!_isMarkdownMode) {
        _showGeneratedDText = false;
      }
    }
  }

  @override
  void dispose() {
    _markdownDebounceTimer?.cancel();
    _markdownDebounceTimer = null;
    DTextInputPreferences.preferMarkdownNotifier.removeListener(
      _onGlobalPreferenceChanged,
    );
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onGlobalPreferenceChanged() {
    if (!mounted) return;
    final nextMode = _resolveInputMode();
    if (nextMode == _inputMode) return;
    _markdownDebounceTimer?.cancel();
    _markdownDebounceTimer = null;
    final text = widget.controller.text;
    _lastText = text;
    MarkdownToDTextResult? updatedResult;
    if (nextMode == DTextInputMode.markdown) {
      updatedResult = convertMarkdownToDText(text);
    }
    setState(() {
      _inputMode = nextMode;
      _markdownResult =
          updatedResult ?? const MarkdownToDTextResult(dtext: '', warnings: []);
      if (nextMode != DTextInputMode.markdown) {
        _showGeneratedDText = false;
      }
      if (_serverPreviewSourceText != _effectiveDText) {
        _serverError = null;
      }
    });
    widget.onInputModeChanged?.call(nextMode);
    if (updatedResult != null) {
      widget.onMarkdownChanged?.call(updatedResult);
    }
  }

  void _applyMarkdownConversion(String text) {
    final updatedResult = convertMarkdownToDText(text);
    setState(() {
      _markdownResult = updatedResult;
      if (_serverPreviewSourceText != updatedResult.dtext) {
        _serverError = null;
      }
    });
    widget.onMarkdownChanged?.call(updatedResult);
  }

  void _flushPendingMarkdownConversion() {
    if (_markdownDebounceTimer == null) return;
    _markdownDebounceTimer!.cancel();
    _markdownDebounceTimer = null;
    if (_isMarkdownMode && mounted) {
      final text = widget.controller.text;
      _lastText = text;
      _applyMarkdownConversion(text);
    }
  }

  void _onTextChanged() {
    if (!mounted) return;
    final text = widget.controller.text;
    // Ignore cursor-only, selection-only, and IME composing updates.
    if (text == _lastText) return;
    final wasEmpty = _lastText.isEmpty;
    _lastText = text;

    if (_isMarkdownMode) {
      _markdownDebounceTimer?.cancel();
      _markdownDebounceTimer = null;
      if (text.length <= _syncConversionMaxChars) {
        _applyMarkdownConversion(text);
      } else {
        _markdownDebounceTimer = Timer(_markdownDebounceDelay, () {
          _markdownDebounceTimer = null;
          if (!mounted || !_isMarkdownMode) return;
          _applyMarkdownConversion(widget.controller.text);
        });
      }
      return;
    }

    // In native DText mode, only rebuild when visible chrome actually depends
    // on the new text (character counter, server error banner, or empty state).
    final needsRebuild =
        widget.maxLength != null ||
        _serverError != null ||
        wasEmpty != text.isEmpty ||
        _mode == _ComposerMode.preview;
    if (needsRebuild) {
      setState(() {
        if (_serverPreviewSourceText != text) {
          _serverError = null;
        }
      });
    }
  }

  void _wrapSelection(String prefix, String suffix, {String placeholder = ''}) {
    if (!widget.enabled) return;
    final nextText = _wrapControllerSelection(
      widget.controller,
      prefix,
      suffix,
      placeholder: placeholder,
    );
    widget.onChanged?.call(nextText);
  }

  Future<void> _verifyOnServer() async {
    final api = _resolvedToolsApi;
    final account = widget.account;
    if (api == null || account == null) return;
    final body = _effectiveDText;
    if (body.trim().isEmpty) {
      setState(() {
        _serverError = 'Enter some DText before verifying on the server.';
        _serverPreview = null;
      });
      return;
    }

    setState(() {
      _isVerifyingServer = true;
      _serverError = null;
    });

    try {
      final result = await api.previewDText(
        account: account,
        body: body,
        allowColor: widget.allowColor,
      );
      if (!mounted) return;
      setState(() {
        _serverPreview = result;
        _serverPreviewSourceText = body;
        _isVerifyingServer = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _serverError = error.message;
        _isVerifyingServer = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _serverError = 'Server preview failed: $error';
        _isVerifyingServer = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final effectiveDText = _effectiveDText;
    final charCount = effectiveDText.length;
    final maxLength = widget.maxLength;
    final isOverLimit = maxLength != null && charCount > maxLength;
    final isNearLimit =
        maxLength != null && !isOverLimit && charCount >= (maxLength * 0.9);
    final effectiveHintText =
        _isMarkdownMode && widget.hintText == DTextComposerField._defaultHintText
        ? 'Write in Markdown (auto-converts to e621 DText)…'
        : widget.hintText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.labelText != null && widget.labelText!.trim().isNotEmpty)
              Text(
                widget.labelText!,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (maxLength != null)
                  AppStatusPill(
                    key: const ValueKey('dtext_char_counter_chip'),
                    label: '$charCount / $maxLength',
                    tone: isOverLimit
                        ? AppStatusTone.error
                        : (isNearLimit
                              ? AppStatusTone.tertiary
                              : AppStatusTone.neutral),
                  ),
                SegmentedButton<_ComposerMode>(
                  key: const ValueKey('dtext_mode_segmented'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment<_ComposerMode>(
                      value: _ComposerMode.write,
                      label: Text('Write'),
                      icon: Icon(Icons.edit_rounded, size: 16),
                    ),
                    ButtonSegment<_ComposerMode>(
                      value: _ComposerMode.preview,
                      label: Text('Preview'),
                      icon: Icon(Icons.visibility_rounded, size: 16),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (selection) {
                    if (selection.isEmpty) return;
                    if (selection.first == _ComposerMode.preview) {
                      _flushPendingMarkdownConversion();
                    }
                    setState(() => _mode = selection.first);
                  },
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_mode == _ComposerMode.write) ...[
          if (_isMarkdownMode)
            _MarkdownFormattingToolbar(
              enabled: widget.enabled,
              onBold: () => _wrapSelection('**', '**'),
              onItalic: () => _wrapSelection('*', '*'),
              onSpoiler: () => _wrapSelection('||', '||'),
              onQuote: () => _wrapSelection('> ', ''),
              onLink: () => _wrapSelection('[', '](https://)'),
              onCode: () => _wrapSelection('```\n', '\n```'),
              onHeading: () => _wrapSelection('# ', ''),
              onWiki: () => _wrapSelection('[[', ']]'),
              onSearch: () => _wrapSelection('{{', '}}'),
              onPostShortlink: () => _wrapSelection('post #', ''),
            )
          else
            _FormattingToolbar(
              enabled: widget.enabled,
              onBold: () => _wrapSelection('[b]', '[/b]'),
              onItalic: () => _wrapSelection('[i]', '[/i]'),
              onSpoiler: () => _wrapSelection('[spoiler]', '[/spoiler]'),
              onQuote: () => _wrapSelection('[quote]\n', '\n[/quote]'),
              onWiki: () => _wrapSelection('[[', ']]'),
              onSearch: () => _wrapSelection('{{', '}}'),
              onSection: () =>
                  _wrapSelection('[section=Title]\n', '\n[/section]'),
              onPostShortlink: () => _wrapSelection('post #', ''),
            ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('dtext_composer_textfield'),
            controller: widget.controller,
            enabled: widget.enabled,
            minLines: widget.minLines,
            maxLines: widget.maxLines,
            onChanged: widget.onChanged,
            decoration: InputDecoration(
              hintText: effectiveHintText,
              border: const OutlineInputBorder(),
              errorText: isOverLimit
                  ? 'Exceeds $maxLength character limit (${charCount - maxLength} over).'
                  : null,
            ),
          ),
          if (_isMarkdownMode) ...[
            if (_markdownResult.hasWarnings) ...[
              const SizedBox(height: 8),
              _MarkdownCompatibilityWarningsCard(
                warnings: _markdownResult.warnings,
              ),
            ],
            const SizedBox(height: 8),
            _GeneratedDTextCard(
              dtext: effectiveDText,
              expanded: _showGeneratedDText,
              onToggle: () {
                if (!_showGeneratedDText) {
                  _flushPendingMarkdownConversion();
                }
                setState(() => _showGeneratedDText = !_showGeneratedDText);
              },
            ),
          ],
        ] else ...[
          Container(
            key: const ValueKey('dtext_preview_container'),
            constraints: const BoxConstraints(minHeight: 112),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.fromBorderSide(
                isAmoledDarkTheme(context)
                    ? amoledHairlineBorderSide(context)
                    : BorderSide(
                        color: colors.outlineVariant.withValues(alpha: 0.55),
                      ),
              ),
            ),
            child: effectiveDText.trim().isEmpty
                ? Text(
                    'Nothing to preview yet.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontStyle: FontStyle.italic,
                    ),
                  )
                : DTextView(
                    text: effectiveDText,
                    baseHost: widget.account?.host ?? 'https://e926.net',
                    onOpenUrl: widget.onOpenUrl,
                    onOpenTagSearch: widget.onOpenTagSearch,
                    onOpenWiki: widget.onOpenWiki,
                    onOpenPostId: widget.onOpenPostId,
                    onOpenPoolId: widget.onOpenPoolId,
                    onOpenTopicId: widget.onOpenTopicId,
                  ),
          ),
          if (_isMarkdownMode && _markdownResult.hasWarnings) ...[
            const SizedBox(height: 8),
            _MarkdownCompatibilityWarningsCard(
              warnings: _markdownResult.warnings,
            ),
          ],
          if (_isMarkdownMode) ...[
            const SizedBox(height: 8),
            _GeneratedDTextCard(
              dtext: effectiveDText,
              expanded: _showGeneratedDText,
              onToggle: () =>
                  setState(() => _showGeneratedDText = !_showGeneratedDText),
            ),
          ],
          if (_canVerifyOnServer) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('dtext_verify_server_button'),
                  onPressed: _isVerifyingServer ? null : _verifyOnServer,
                  icon: _isVerifyingServer
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_done_outlined, size: 18),
                  label: Text(
                    _isVerifyingServer ? 'Verifying…' : 'Verify on server',
                  ),
                ),
                if (_serverPreview != null &&
                    _serverPreviewSourceText == effectiveDText)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.verified_rounded,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'Server verified',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            if (_serverError != null) ...[
              const SizedBox(height: 8),
              Text(
                _serverError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.error,
                ),
              ),
            ],
            if (_serverPreview != null) ...[
              const SizedBox(height: 8),
              _ServerPreviewCard(
                result: _serverPreview!,
                isStale: _serverPreviewSourceText != effectiveDText,
                showRawHtml: _showRawHtml,
                onToggleRawHtml: () =>
                    setState(() => _showRawHtml = !_showRawHtml),
                onOpenPostId: widget.onOpenPostId,
              ),
            ],
          ],
        ],
      ],
    );
  }
}

/// Compact reusable drop-in helper that follows the global
/// [DTextInputPreferences.preferMarkdownNotifier] setting.
///
/// - When global mode is **DText** (`false`, default), renders
///   `const SizedBox.shrink()` so composers stay completely clean with zero
///   extra chrome.
/// - When global mode is **Markdown** (`true`), displays a wrapping Markdown
///   formatting toolbar, live compatibility warnings, and a collapsible
///   `"Generated DText"` section (collapsed by default) right above or below
///   any standard [TextField] in the app. Submitted text auto-converts via
///   [resolveDTextForSubmit].
class MarkdownDTextHelper extends StatefulWidget {
  const MarkdownDTextHelper({
    super.key = const ValueKey('markdown_dtext_helper'),
    required this.controller,
    this.isMarkdownMode,
    this.onMarkdownModeChanged,
    this.enabled = true,
    this.showFormattingToolbar = true,
    this.scrollableToolbar = false,
    this.padding = EdgeInsets.zero,
    this.onMarkdownChanged,
    this.onConvertedToDText,
  });

  final TextEditingController controller;

  /// Optional override for Markdown mode. When `null` (the default), follows
  /// [DTextInputPreferences.preferMarkdownNotifier] reactively.
  final bool? isMarkdownMode;

  /// Optional callback notified whenever the global Markdown preference changes.
  final ValueChanged<bool>? onMarkdownModeChanged;

  final bool enabled;
  final bool showFormattingToolbar;

  /// When `true`, renders the formatting shortcuts as a compact single-row
  /// horizontally scrollable strip (e.g. pinned bottom reply bars like Forums)
  /// instead of wrapping across multiple rows.
  final bool scrollableToolbar;
  final EdgeInsetsGeometry padding;
  final ValueChanged<MarkdownToDTextResult>? onMarkdownChanged;

  /// Retained for source compatibility; Markdown now auto-converts on submit.
  final ValueChanged<String>? onConvertedToDText;

  /// Converts [raw] to DText when [isMarkdown] is `true` (or when omitted and
  /// [DTextInputPreferences.preferMarkdown] is `true`), or returns [raw]
  /// untouched otherwise.
  static MarkdownToDTextResult resolveDTextForSubmit(
    String raw, {
    bool? isMarkdown,
  }) => _resolveSubmit(raw, isMarkdown: isMarkdown);

  @override
  State<MarkdownDTextHelper> createState() => _MarkdownDTextHelperState();
}

MarkdownToDTextResult _resolveSubmit(String raw, {bool? isMarkdown}) =>
    resolveDTextForSubmit(raw, isMarkdown: isMarkdown);

class _MarkdownDTextHelperState extends State<MarkdownDTextHelper> {
  static const Duration _markdownDebounceDelay = Duration(milliseconds: 120);
  static const int _syncConversionMaxChars = 400;

  MarkdownToDTextResult _result = const MarkdownToDTextResult(
    dtext: '',
    warnings: [],
  );
  String _lastText = '';
  Timer? _debounceTimer;
  bool _showGeneratedDText = false;

  bool get _isMarkdown =>
      widget.isMarkdownMode ?? DTextInputPreferences.preferMarkdown;

  @override
  void initState() {
    super.initState();
    _lastText = widget.controller.text;
    if (_isMarkdown) {
      _result = convertMarkdownToDText(_lastText);
    }
    widget.controller.addListener(_onControllerChanged);
    DTextInputPreferences.preferMarkdownNotifier.addListener(
      _onPreferenceChanged,
    );
  }

  @override
  void didUpdateWidget(covariant MarkdownDTextHelper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastText = widget.controller.text;
    }
    final wasMarkdown =
        oldWidget.isMarkdownMode ?? DTextInputPreferences.preferMarkdown;
    if (_isMarkdown &&
        (!wasMarkdown || oldWidget.controller != widget.controller)) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      _lastText = widget.controller.text;
      _result = convertMarkdownToDText(_lastText);
    } else if (!_isMarkdown && wasMarkdown) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      _result = const MarkdownToDTextResult(dtext: '', warnings: []);
      _showGeneratedDText = false;
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    DTextInputPreferences.preferMarkdownNotifier.removeListener(
      _onPreferenceChanged,
    );
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onPreferenceChanged() {
    if (!mounted || widget.isMarkdownMode != null) return;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final enabled = DTextInputPreferences.preferMarkdown;
    final text = widget.controller.text;
    _lastText = text;
    if (enabled) {
      final next = convertMarkdownToDText(text);
      setState(() => _result = next);
      widget.onMarkdownChanged?.call(next);
    } else {
      setState(() {
        _result = const MarkdownToDTextResult(dtext: '', warnings: []);
        _showGeneratedDText = false;
      });
    }
    widget.onMarkdownModeChanged?.call(enabled);
  }

  void _onControllerChanged() {
    if (!mounted || !_isMarkdown) return;
    final text = widget.controller.text;
    if (text == _lastText) return;
    _lastText = text;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (text.length <= _syncConversionMaxChars) {
      final next = convertMarkdownToDText(text);
      setState(() => _result = next);
      widget.onMarkdownChanged?.call(next);
    } else {
      _debounceTimer = Timer(_markdownDebounceDelay, () {
        _debounceTimer = null;
        if (!mounted || !_isMarkdown) return;
        final next = convertMarkdownToDText(widget.controller.text);
        setState(() => _result = next);
        widget.onMarkdownChanged?.call(next);
      });
    }
  }

  void _wrapSelection(String prefix, String suffix, {String placeholder = ''}) {
    if (!widget.enabled || !_isMarkdown) return;
    _wrapControllerSelection(
      widget.controller,
      prefix,
      suffix,
      placeholder: placeholder,
    );
  }

  void _flushPendingConversion() {
    if (_debounceTimer == null) return;
    _debounceTimer!.cancel();
    _debounceTimer = null;
    if (_isMarkdown && mounted) {
      final text = widget.controller.text;
      _lastText = text;
      final next = convertMarkdownToDText(text);
      setState(() => _result = next);
      widget.onMarkdownChanged?.call(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isMarkdown) {
      return const SizedBox.shrink();
    }

    final result = _result;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showFormattingToolbar) ...[
          _MarkdownFormattingToolbar(
            enabled: widget.enabled,
            scrollable: widget.scrollableToolbar,
            onBold: () => _wrapSelection('**', '**'),
            onItalic: () => _wrapSelection('*', '*'),
            onSpoiler: () => _wrapSelection('||', '||'),
            onQuote: () => _wrapSelection('> ', ''),
            onLink: () => _wrapSelection('[', '](https://)'),
            onCode: () => _wrapSelection('```\n', '\n```'),
            onHeading: () => _wrapSelection('# ', ''),
            onWiki: () => _wrapSelection('[[', ']]'),
            onSearch: () => _wrapSelection('{{', '}}'),
            onPostShortlink: () => _wrapSelection('post #', ''),
          ),
          const SizedBox(height: 8),
        ],
        if (result.hasWarnings) ...[
          _MarkdownCompatibilityWarningsCard(warnings: result.warnings),
          const SizedBox(height: 8),
        ],
        _GeneratedDTextCard(
          dtext: result.dtext,
          expanded: _showGeneratedDText,
          onToggle: () {
            if (!_showGeneratedDText) {
              _flushPendingConversion();
            }
            setState(() => _showGeneratedDText = !_showGeneratedDText);
          },
        ),
      ],
    );

    if (widget.padding == EdgeInsets.zero) {
      return content;
    }
    return Padding(padding: widget.padding, child: content);
  }
}

class _MarkdownCompatibilityWarningsCard extends StatelessWidget {
  const _MarkdownCompatibilityWarningsCard({required this.warnings});

  final List<MarkdownCompatibilityWarning> warnings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bgColor = colors.tertiaryContainer;
    final borderColor = colors.tertiary.withValues(alpha: 0.45);
    final titleColor = colors.onTertiaryContainer;
    final bodyColor = colors.onTertiaryContainer;
    final chipBg = colors.tertiary.withValues(alpha: 0.16);

    final count = warnings.length;
    final hasUnsupported = warnings.any(
      (w) => w.severity == MarkdownCompatibilitySeverity.unsupported,
    );
    final headerText = hasUnsupported
        ? "$count Markdown ${count == 1 ? 'feature' : 'features'} can't be converted to DText"
        : '$count Markdown ${count == 1 ? 'feature' : 'features'} partially converted to DText';

    return Container(
      key: const ValueKey('dtext_markdown_warnings_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.fromBorderSide(
          isAmoledDarkTheme(context)
              ? amoledHairlineBorderSide(context)
              : BorderSide(color: borderColor),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, size: 18, color: titleColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headerText,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < warnings.length; i++) ...[
            if (i > 0)
              Divider(
                height: 12,
                color: borderColor.withValues(alpha: 0.35),
              ),
            _WarningRow(
              warning: warnings[i],
              titleColor: titleColor,
              bodyColor: bodyColor,
              chipBg: chipBg,
            ),
          ],
        ],
      ),
    );
  }
}

class _WarningRow extends StatelessWidget {
  const _WarningRow({
    required this.warning,
    required this.titleColor,
    required this.bodyColor,
    required this.chipBg,
  });

  final MarkdownCompatibilityWarning warning;
  final Color titleColor;
  final Color bodyColor;
  final Color chipBg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPartial =
        warning.severity == MarkdownCompatibilitySeverity.partial;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppStatusPill(
              label: 'Line ${warning.lineNumber}',
              backgroundColor: chipBg,
              foregroundColor: titleColor,
            ),
            AppStatusPill(
              label: warning.feature,
              backgroundColor: titleColor.withValues(
                alpha: isPartial ? 0.12 : 0.18,
              ),
              foregroundColor: titleColor,
            ),
            if (warning.snippet.isNotEmpty)
              Text(
                warning.snippet,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: bodyColor.withValues(alpha: 0.9),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          warning.message,
          style: theme.textTheme.bodySmall?.copyWith(color: bodyColor),
        ),
      ],
    );
  }
}

class _GeneratedDTextCard extends StatelessWidget {
  const _GeneratedDTextCard({
    required this.dtext,
    required this.expanded,
    required this.onToggle,
  });

  final String dtext;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final isAmoled = isAmoledDarkTheme(context);

    return Card(
      key: const ValueKey('dtext_generated_dtext_box'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: isAmoled ? 0.42 : 0.35),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 12, expanded ? 12 : 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              key: const ValueKey('dtext_generated_dtext_toggle'),
              borderRadius: BorderRadius.circular(12),
              onTap: onToggle,
              child: Row(
                children: [
                  Icon(Icons.code_rounded, size: 16, color: colors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Generated DText',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            if (expanded) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  dtext.isEmpty ? '(empty)' : dtext,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FormattingToolbar extends StatelessWidget {
  const _FormattingToolbar({
    required this.enabled,
    required this.onBold,
    required this.onItalic,
    required this.onSpoiler,
    required this.onQuote,
    required this.onWiki,
    required this.onSearch,
    required this.onSection,
    required this.onPostShortlink,
  });

  final bool enabled;
  final VoidCallback onBold;
  final VoidCallback onItalic;
  final VoidCallback onSpoiler;
  final VoidCallback onQuote;
  final VoidCallback onWiki;
  final VoidCallback onSearch;
  final VoidCallback onSection;
  final VoidCallback onPostShortlink;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      key: const ValueKey('dtext_formatting_toolbar'),
      spacing: 8,
      runSpacing: 4,
      children: [
        _ToolbarChip(
          key: const ValueKey('dtext_tool_bold'),
          label: 'B',
          tooltip: 'Bold ([b]...[/b])',
          bold: true,
          enabled: enabled,
          onPressed: onBold,
        ),
        _ToolbarChip(
          key: const ValueKey('dtext_tool_italic'),
          label: 'I',
          tooltip: 'Italic ([i]...[/i])',
          italic: true,
          enabled: enabled,
          onPressed: onItalic,
        ),
        _ToolbarChip(
          key: const ValueKey('dtext_tool_spoiler'),
          label: 'Spoiler',
          tooltip: 'Spoiler ([spoiler]...[/spoiler])',
          enabled: enabled,
          onPressed: onSpoiler,
        ),
        _ToolbarChip(
          key: const ValueKey('dtext_tool_quote'),
          label: 'Quote',
          tooltip: 'Quote block ([quote]...[/quote])',
          enabled: enabled,
          onPressed: onQuote,
        ),
        _ToolbarChip(
          key: const ValueKey('dtext_tool_wiki'),
          label: '[[Wiki]]',
          tooltip: 'Wiki link ([[page]])',
          enabled: enabled,
          onPressed: onWiki,
        ),
        _ToolbarChip(
          key: const ValueKey('dtext_tool_search'),
          label: '{{Search}}',
          tooltip: 'Tag search link ({{tags}})',
          enabled: enabled,
          onPressed: onSearch,
        ),
        _ToolbarChip(
          key: const ValueKey('dtext_tool_section'),
          label: 'Section',
          tooltip: 'Collapsible section ([section=Title]...[/section])',
          enabled: enabled,
          onPressed: onSection,
        ),
        _ToolbarChip(
          key: const ValueKey('dtext_tool_post'),
          label: 'post #',
          tooltip: 'Post shortlink (post #12345)',
          enabled: enabled,
          accentColor: colors.primary,
          onPressed: onPostShortlink,
        ),
      ],
    );
  }
}

class _MarkdownFormattingToolbar extends StatelessWidget {
  const _MarkdownFormattingToolbar({
    required this.enabled,
    this.scrollable = false,
    required this.onBold,
    required this.onItalic,
    required this.onSpoiler,
    required this.onQuote,
    required this.onLink,
    required this.onCode,
    required this.onHeading,
    required this.onWiki,
    required this.onSearch,
    required this.onPostShortlink,
  });

  final bool enabled;
  final bool scrollable;
  final VoidCallback onBold;
  final VoidCallback onItalic;
  final VoidCallback onSpoiler;
  final VoidCallback onQuote;
  final VoidCallback onLink;
  final VoidCallback onCode;
  final VoidCallback onHeading;
  final VoidCallback onWiki;
  final VoidCallback onSearch;
  final VoidCallback onPostShortlink;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final chips = <Widget>[
      _ToolbarChip(
        key: const ValueKey('dtext_tool_bold'),
        label: 'B',
        tooltip: 'Bold (**text**)',
        bold: true,
        enabled: enabled,
        onPressed: onBold,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_italic'),
        label: 'I',
        tooltip: 'Italic (*text*)',
        italic: true,
        enabled: enabled,
        onPressed: onItalic,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_spoiler'),
        label: 'Spoiler',
        tooltip: 'Spoiler (||text||)',
        enabled: enabled,
        onPressed: onSpoiler,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_quote'),
        label: 'Quote',
        tooltip: 'Blockquote (> text)',
        enabled: enabled,
        onPressed: onQuote,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_link'),
        label: 'Link',
        tooltip: 'Link ([text](https://))',
        enabled: enabled,
        onPressed: onLink,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_code'),
        label: 'Code',
        tooltip: 'Code block (```code```)',
        enabled: enabled,
        onPressed: onCode,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_heading'),
        label: 'H1',
        tooltip: 'Heading (# Heading)',
        enabled: enabled,
        onPressed: onHeading,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_wiki'),
        label: '[[Wiki]]',
        tooltip: 'Wiki link ([[page]])',
        enabled: enabled,
        onPressed: onWiki,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_search'),
        label: '{{Search}}',
        tooltip: 'Tag search link ({{tags}})',
        enabled: enabled,
        onPressed: onSearch,
      ),
      _ToolbarChip(
        key: const ValueKey('dtext_tool_post'),
        label: 'post #',
        tooltip: 'Post shortlink (post #12345)',
        enabled: enabled,
        accentColor: colors.primary,
        onPressed: onPostShortlink,
      ),
    ];

    if (scrollable) {
      return SingleChildScrollView(
        key: const ValueKey('dtext_formatting_toolbar'),
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              chips[i],
            ],
          ],
        ),
      );
    }

    return Wrap(
      key: const ValueKey('dtext_formatting_toolbar'),
      spacing: 8,
      runSpacing: 4,
      children: chips,
    );
  }
}

class _ToolbarChip extends StatelessWidget {
  const _ToolbarChip({
    super.key,
    required this.label,
    required this.tooltip,
    required this.enabled,
    required this.onPressed,
    this.bold = false,
    this.italic = false,
    this.accentColor,
  });

  final String label;
  final String tooltip;
  final bool enabled;
  final VoidCallback onPressed;
  final bool bold;
  final bool italic;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAmoled = isAmoledDarkTheme(context);
    return Tooltip(
      message: tooltip,
      child: ActionChip(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: colors.surfaceContainerHigh,
        side: BorderSide(
          color: colors.outlineVariant.withValues(
            alpha: isAmoled ? 0.42 : 0.35,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
        label: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 16),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
                fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                color: accentColor,
              ),
            ),
          ),
        ),
        onPressed: enabled ? onPressed : null,
      ),
    );
  }
}

class _ServerPreviewCard extends StatelessWidget {
  const _ServerPreviewCard({
    required this.result,
    required this.isStale,
    required this.showRawHtml,
    required this.onToggleRawHtml,
    this.onOpenPostId,
  });

  final DTextPreviewResult result;
  final bool isStale;
  final bool showRawHtml;
  final VoidCallback onToggleRawHtml;
  final void Function(int postId)? onOpenPostId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final plainText = result.plainTextPreview;
    return Card(
      key: const ValueKey('dtext_server_preview_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.dns_outlined, size: 16, color: colors.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        isStale
                            ? 'Server HTML Preview (edited since last check)'
                            : 'Server HTML Preview',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                TextButton(
                  onPressed: onToggleRawHtml,
                  child: Text(showRawHtml ? 'Rendered text' : 'Raw HTML'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              showRawHtml
                  ? result.html
                  : (plainText.isEmpty ? '(empty output)' : plainText),
              style: showRawHtml
                  ? theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')
                  : theme.textTheme.bodyMedium,
            ),
            if (result.deferredPostIds.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final postId in result.deferredPostIds)
                    ActionChip(
                      avatar: const Icon(Icons.image_outlined, size: 15),
                      label: Text('post #$postId'),
                      onPressed: onOpenPostId != null
                          ? () => onOpenPostId!(postId)
                          : null,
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
