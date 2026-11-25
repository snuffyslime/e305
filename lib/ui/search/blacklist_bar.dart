import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/blacklist/blacklist_engine.dart';
import '../../data/blacklist/blacklist_repository.dart';
import '../../data/tags/tag_database_repository.dart';
import '../tags/tag_colored_text_controller.dart';
import '../widgets/expressive_ui.dart';

/// Compact, collapsible Material 3 Expressive bar shown at the top of a post
/// feed whenever at least one post on the current page matched a blacklist rule.
class BlacklistBar extends StatefulWidget {
  const BlacklistBar({
    super.key,
    required this.evaluation,
    required this.onToggleRule,
    this.displayMode = BlacklistDisplayMode.hide,
    this.disabledRuleLines = const {},
    this.onShowAll,
    this.onRehideAll,
    this.onEditBlacklist,
    this.initiallyExpanded = false,
    this.margin = const EdgeInsets.fromLTRB(12, 4, 12, 4),
  });

  /// Evaluation result for the currently loaded page of posts.
  final BlacklistEvaluation evaluation;

  /// Current display mode (`hide` or `blur`), used to tailor the summary label.
  final BlacklistDisplayMode displayMode;

  /// Rule lines currently disabled temporarily in this session.
  final Set<String> disabledRuleLines;

  /// Called when the user taps an individual rule chip to reveal or re-hide it.
  final ValueChanged<String> onToggleRule;

  /// Called when the user taps **Show all** to temporarily disable all rules.
  final VoidCallback? onShowAll;

  /// Called when the user taps **Re-hide** to re-enable all temporarily
  /// disabled rules.
  final VoidCallback? onRehideAll;

  /// Called when the user taps **Edit** to open the blacklist editor.
  final VoidCallback? onEditBlacklist;

  /// Whether the per-rule chip panel starts expanded.
  final bool initiallyExpanded;

  /// Outer spacing around the collapsible pill.
  final EdgeInsetsGeometry margin;

  @override
  State<BlacklistBar> createState() => _BlacklistBarState();
}

class _BlacklistBarState extends State<BlacklistBar> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  String _summaryLabel() {
    final hidden = widget.evaluation.hiddenCount;
    if (hidden > 0) {
      return switch (widget.displayMode) {
        BlacklistDisplayMode.hide => '$hidden hidden by blacklist',
        BlacklistDisplayMode.blur => '$hidden blurred',
      };
    }
    return '${widget.evaluation.totalMatchedCount} revealed';
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.evaluation.hasAnyMatches) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasHidden = widget.evaluation.hiddenCount > 0;
    final matchedEntries = widget.evaluation.allMatchedRuleCounts.entries
        .toList(growable: false);

    return Padding(
      padding: widget.margin,
      child: Material(
        color: hasHidden
            ? colors.surfaceContainerHigh
            : colors.secondaryContainer.withValues(alpha: 0.45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: isAmoledDarkTheme(context)
              ? amoledHairlineBorderSide(context)
              : BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.55),
                ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: const ValueKey('blacklist_bar_header'),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: LayoutBuilder(
                  builder: (context, headerConstraints) {
                    final effectiveScale =
                        MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                    final showToggle =
                        (hasHidden && widget.onShowAll != null) ||
                        (!hasHidden && widget.onRehideAll != null);
                    final showEdit = widget.onEditBlacklist != null;
                    final estimatedActionsWidth =
                        (showToggle
                            ? (hasHidden ? 104.0 : 96.0) * effectiveScale
                            : 0.0) +
                        (showEdit ? 60.0 * effectiveScale : 0.0) +
                        24.0;
                    final minLabelWidth = 56.0 * effectiveScale;
                    final useTwoRowHeader =
                        18.0 +
                            8.0 +
                            minLabelWidth +
                            4.0 +
                            estimatedActionsWidth >
                        headerConstraints.maxWidth;

                    final leadingIcon = Icon(
                      hasHidden
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 18,
                      color: hasHidden
                          ? colors.onSurfaceVariant
                          : colors.onSecondaryContainer,
                    );
                    final summaryText = Text(
                      _summaryLabel(),
                      maxLines: useTwoRowHeader ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: hasHidden
                            ? colors.onSurface
                            : colors.onSecondaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    );
                    final compactButtonStyle = TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    );
                    final Widget? toggleButton =
                        (hasHidden && widget.onShowAll != null)
                        ? TextButton(
                            key: const ValueKey('blacklist_bar_toggle_all'),
                            onPressed: widget.onShowAll,
                            style: compactButtonStyle,
                            child: const Text(
                              'Show all',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          )
                        : ((!hasHidden && widget.onRehideAll != null)
                              ? TextButton(
                                  key: const ValueKey(
                                    'blacklist_bar_toggle_all',
                                  ),
                                  onPressed: widget.onRehideAll,
                                  style: compactButtonStyle,
                                  child: const Text(
                                    'Re-hide',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                )
                              : null);
                    final Widget? editButton = widget.onEditBlacklist != null
                        ? TextButton(
                            key: const ValueKey('blacklist_bar_edit'),
                            onPressed: widget.onEditBlacklist,
                            style: compactButtonStyle,
                            child: const Text(
                              'Edit',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          )
                        : null;
                    final expandIcon = AnimatedRotation(
                      turns: _expanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        Icons.expand_more_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    );

                    if (!useTwoRowHeader) {
                      return Row(
                        children: [
                          leadingIcon,
                          const SizedBox(width: 8),
                          Expanded(child: summaryText),
                          const SizedBox(width: 4),
                          ?toggleButton,
                          ?editButton,
                          expandIcon,
                        ],
                      );
                    }

                    final maxActionWidth = math.max(
                      0.0,
                      headerConstraints.maxWidth,
                    );
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            leadingIcon,
                            const SizedBox(width: 8),
                            Expanded(child: summaryText),
                            const SizedBox(width: 4),
                            expandIcon,
                          ],
                        ),
                        if (toggleButton != null || editButton != null) ...[
                          const SizedBox(height: 4),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (toggleButton != null)
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: maxActionWidth,
                                    ),
                                    child: toggleButton,
                                  ),
                                if (editButton != null)
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: maxActionWidth,
                                    ),
                                    child: editButton,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
            AnimatedCrossFade(
              firstChild: const SizedBox.shrink(),
              secondChild: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(
                      height: 1,
                      color: colors.outlineVariant.withValues(alpha: 0.4),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final entry in matchedEntries)
                          _BlacklistRuleChip(
                            rawLine: entry.key,
                            matchCount: entry.value,
                            isActive: !widget.disabledRuleLines.contains(
                              entry.key,
                            ),
                            onTap: () => widget.onToggleRule(entry.key),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              crossFadeState: _expanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 200),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlacklistRuleChip extends StatelessWidget {
  const _BlacklistRuleChip({
    required this.rawLine,
    required this.matchCount,
    required this.isActive,
    required this.onTap,
  });

  final String rawLine;
  final int matchCount;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FilterChip(
      key: ValueKey('blacklist_rule_chip_$rawLine'),
      selected: isActive,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      avatar: Icon(
        isActive ? Icons.visibility_off_rounded : Icons.visibility_rounded,
        size: 16,
        color: isActive ? colors.onSecondaryContainer : colors.onSurfaceVariant,
      ),
      label: Text(
        '$rawLine ($matchCount)',
        style: theme.textTheme.labelLarge?.copyWith(
          decoration: isActive ? null : TextDecoration.lineThrough,
          color: isActive ? null : colors.onSurfaceVariant,
        ),
      ),
      onSelected: (_) => onTap(),
    );
  }
}

/// Opens [BlacklistEditorSheet] adaptively: as a centered dialog on wide
/// screens (`>= 600dp`) and a scrollable bottom sheet on compact screens.
///
/// Returns `true` if changes were saved, or `null`/`false` if cancelled.
Future<bool?> showBlacklistEditorSheet({
  required BuildContext context,
  required BlacklistRepository repository,
  required SiteAccount account,
  E621ApiClient? apiClient,
  TagDatabaseRepository? tagDatabaseRepository,
}) {
  return showAdaptiveModalSheet<bool>(
    context: context,
    maxDialogHeight: 720,
    builder: (_) => BlacklistEditorSheet(
      repository: repository,
      account: account,
      apiClient: apiClient,
      tagDatabaseRepository: tagDatabaseRepository,
    ),
  );
}

/// Adaptive sheet/dialog body for editing blacklist rules, toggling the
/// client-side blacklist, and switching between `Hide` and `Blur` display modes.
class BlacklistEditorSheet extends StatefulWidget {
  const BlacklistEditorSheet({
    super.key,
    required this.repository,
    required this.account,
    this.apiClient,
    this.tagDatabaseRepository,
  });

  final BlacklistRepository repository;
  final SiteAccount account;
  final E621ApiClient? apiClient;
  final TagDatabaseRepository? tagDatabaseRepository;

  @override
  State<BlacklistEditorSheet> createState() => _BlacklistEditorSheetState();
}

class _BlacklistEditorSheetState extends State<BlacklistEditorSheet> {
  final GlobalKey _headerKey = GlobalKey();
  final GlobalKey _bodyKey = GlobalKey();
  final GlobalKey _footerKey = GlobalKey();
  final FocusNode _rulesFocusNode = FocusNode();
  late final TagColoredTextController _rulesController;
  late bool _enabled;
  late BlacklistDisplayMode _displayMode;
  late bool _localOnly;
  bool _saving = false;
  String? _errorMessage;
  int _parsedRuleCount = 0;

  @override
  void initState() {
    super.initState();
    final initialText = widget.repository.activeAccountId == widget.account.id
        ? widget.repository.rawRules
        : widget.repository.rawRulesForAccount(widget.account.id);
    _rulesController = TagColoredTextController(
      text: initialText,
      tagDatabaseRepository: widget.tagDatabaseRepository,
      apiClient: widget.apiClient,
      accountProvider: () => _localOnly ? null : widget.account,
      supportBlacklistSyntax: true,
    );
    _enabled = widget.repository.enabled;
    _displayMode = widget.repository.displayMode;
    _localOnly = widget.repository.localOnly;
    _parsedRuleCount = BlacklistEngine.parseRules(initialText).length;
    _rulesController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _rulesController.removeListener(_onTextChanged);
    _rulesController.dispose();
    _rulesFocusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final nextCount = BlacklistEngine.parseRules(_rulesController.text).length;
    if (nextCount != _parsedRuleCount) {
      setState(() => _parsedRuleCount = nextCount);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      await widget.repository.setEnabled(_enabled);
      await widget.repository.setDisplayMode(_displayMode);
      await widget.repository.setLocalOnly(_localOnly);
      await widget.repository.saveRules(
        widget.account,
        _rulesController.text,
        apiClient: widget.apiClient,
        syncToServer:
            !_localOnly &&
            !widget.account.isAnonymous &&
            widget.apiClient != null,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorMessage =
            'Saved locally, but syncing to ${widget.account.displayHost} failed: $error';
      });
    }
  }

  bool _shouldUseSingleScrollable(
    BuildContext context,
    BoxConstraints constraints,
    ThemeData theme,
  ) {
    if (!constraints.hasBoundedHeight) {
      return true;
    }
    final bottomViewInset = MediaQuery.viewInsetsOf(context).bottom;
    if (bottomViewInset > 0) {
      return true;
    }

    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final bottomSafeInset = MediaQuery.paddingOf(context).bottom;

    // ExpressiveHeaderBar: padding(16+12) + badge(40) + gap(12) + close(48).
    final headerAvailableWidth = math.max(
      0.0,
      constraints.maxWidth - 16 - 12 - 40 - 12 - 48,
    );
    final titlePainter = TextPainter(
      text: TextSpan(
        text: 'Blacklist',
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 2,
    )..layout(maxWidth: headerAvailableWidth);
    final subtitlePainter = TextPainter(
      text: TextSpan(
        text: widget.account.displayLabel,
        style: theme.textTheme.bodySmall,
      ),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 2,
    )..layout(maxWidth: headerAvailableWidth);
    final headerHeight =
        24.0 +
        math.max(40.0, titlePainter.height + 4.0 + subtitlePainter.height);
    titlePainter.dispose();
    subtitlePainter.dispose();

    // Footer OverflowBar: padding(16+16) + Cancel + Save + 8dp spacing.
    final footerAvailableWidth = math.max(0.0, constraints.maxWidth - 32.0);
    final labelStyle = theme.textTheme.labelLarge;
    final cancelPainter = TextPainter(
      text: TextSpan(text: 'Cancel', style: labelStyle),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final savePainter = TextPainter(
      text: TextSpan(text: 'Save', style: labelStyle),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final buttonsStacked =
        (cancelPainter.width + 32.0) + (savePainter.width + 48.0) + 8.0 >
        footerAvailableWidth;
    final singleButtonHeight = math.max(
      48.0,
      math.max(cancelPainter.height, savePainter.height) + 20.0,
    );
    cancelPainter.dispose();
    savePainter.dispose();

    final footerHeight =
        28.0 +
        bottomSafeInset +
        (buttonsStacked ? singleButtonHeight * 2 + 8.0 : singleButtonHeight);

    const dividerHeights = 2.0;
    const minUsableBodyHeight = 80.0;
    final remainingBodyHeight =
        constraints.maxHeight - headerHeight - dividerHeights - footerHeight;
    return remainingBodyHeight < minUsableBodyHeight;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canSyncToServer =
        !_localOnly && !widget.account.isAnonymous && widget.apiClient != null;

    final header = ExpressiveHeaderBar(
      key: _headerKey,
      icon: Icons.visibility_off_outlined,
      title: 'Blacklist',
      subtitle: widget.account.displayLabel,
      trailing: [
        IconButton(
          tooltip: 'Close',
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );

    final body = Padding(
      key: _bodyKey,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: const ValueKey('blacklist_editor_enable_switch'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Enable blacklist'),
            subtitle: Text(
              _enabled
                  ? 'Matching posts are filtered on feed pages.'
                  : 'All posts are shown without blacklist filtering.',
            ),
            value: _enabled,
            onChanged: _saving
                ? null
                : (value) => setState(() => _enabled = value),
          ),
          SwitchListTile(
            key: const ValueKey('blacklist_editor_local_only_switch'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Local-only blacklist'),
            subtitle: const Text(
              'Pros: No e621 character/size limit for large blacklists and instant offline edits.\n'
              'Cons: Rules stay on this device only and will not sync with e621/e926 or your other devices.',
            ),
            value: _localOnly,
            onChanged: _saving
                ? null
                : (value) {
                    if (value) {
                      _rulesController.cancelPendingOnlineLookups();
                    }
                    setState(() => _localOnly = value);
                  },
          ),
          const SizedBox(height: 12),
          Text(
            'Display mode',
            style: theme.textTheme.labelLarge?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<BlacklistDisplayMode>(
            key: const ValueKey('blacklist_editor_display_mode'),
            segments: const [
              ButtonSegment<BlacklistDisplayMode>(
                value: BlacklistDisplayMode.hide,
                icon: Icon(Icons.visibility_off_outlined),
                label: Text('Hide'),
              ),
              ButtonSegment<BlacklistDisplayMode>(
                value: BlacklistDisplayMode.blur,
                icon: Icon(Icons.blur_on_rounded),
                label: Text('Blur'),
              ),
            ],
            selected: {_displayMode},
            onSelectionChanged: _saving
                ? null
                : (selection) => setState(
                    () => _displayMode = selection.first,
                  ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Blacklist rules',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              AppStatusPill(
                label: _parsedRuleCount == 1
                    ? '1 rule'
                    : '$_parsedRuleCount rules',
                tone: AppStatusTone.secondary,
              ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () {
                        _rulesController.text =
                            BlacklistRepository.e621DefaultBlacklist;
                      },
                child: const Text('Defaults'),
              ),
              TextButton(
                onPressed: _saving ? null : _rulesController.clear,
                child: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('blacklist_editor_rules_field'),
            controller: _rulesController,
            focusNode: _rulesFocusNode,
            enabled: !_saving,
            maxLines: 10,
            minLines: 6,
            keyboardType: TextInputType.multiline,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: 'monospace',
            ),
            decoration: const InputDecoration(
              hintText:
                  '# Comment\ngore\nfox feral\nyoung -rating:s\n~wolf ~lion -fox\nscore:<=0',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'One rule per line (separate lines act independently). Put '
            'multiple tags on one line separated by spaces to hide a post '
            'only when all of them are present (e.g. "fox feral" hides '
            'posts only when both tags are present). Also supports '
            '-exclude, ~or, * wildcards, # comments, and metatags '
            '(rating:, score:, favcount:, type:, id:, status:, user:, '
            'userid:, pool:, width:, height:, duration:).',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                canSyncToServer
                    ? Icons.cloud_sync_outlined
                    : Icons.phone_android_rounded,
                size: 16,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _localOnly
                      ? 'Local-only mode is enabled: rules are saved locally on this device only (not synced to e621).'
                      : canSyncToServer
                      ? 'Changes save locally and sync to your e621 account.'
                      : 'Changes are saved locally on this device.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 12),
            ExpressiveBannerCard(
              tone: ExpressiveBannerTone.error,
              message: _errorMessage!,
            ),
          ],
        ],
      ),
    );

    final footer = SafeArea(
      key: _footerKey,
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 8,
          overflowSpacing: 8,
          overflowAlignment: OverflowBarAlignment.end,
          children: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('blacklist_editor_save'),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (_shouldUseSingleScrollable(context, constraints, theme)) {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const Divider(height: 1),
                body,
                const Divider(height: 1),
                footer,
              ],
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const Divider(height: 1),
            Expanded(child: SingleChildScrollView(child: body)),
            const Divider(height: 1),
            footer,
          ],
        );
      },
    );
  }
}
