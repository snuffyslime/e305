import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/ai_tagger/ai_tagger_models.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/posts/post_detail.dart';
import '../../data/settings/app_settings.dart';
import '../../data/tags/tag_database_repository.dart';
import '../post_viewer/tag_category_colors.dart';
import '../settings/ai_tagger_settings_section.dart';
import '../widgets/expressive_ui.dart';
import 'ai_tagging_warning_dialog.dart';

/// Selected tags (and optional rating) returned when the user confirms AI suggestions.
class AiTagSelectionResult {
  const AiTagSelectionResult({required this.tags, this.rating});

  final List<String> tags;
  final String? rating;
}

/// Opens the AI Auto-Tag review sheet/dialog, runs the active AI provider on
/// [image], verifies tags against the local SQLite database, shows pros/cons
/// warnings, and lets the user pick which tags to add.
Future<AiTagSelectionResult?> showAiTagSuggestionsSheet({
  required BuildContext context,
  required AiImageInput image,
  required AiTaggerService aiTaggerService,
  required SettingsRepository settingsRepository,
  TagDatabaseRepository? tagDatabaseRepository,
  Set<String> existingTags = const {},
  bool allowRatingApply = true,
  Duration warningCountdownDuration = const Duration(seconds: 10),
}) async {
  if (!settingsRepository.settings.hasAcknowledgedAiTaggingWarning) {
    final confirmed = await showAiTaggingWarningDialog(
      context,
      countdownDuration: warningCountdownDuration,
    );
    if (confirmed != true || !context.mounted) return null;
    await settingsRepository.setHasAcknowledgedAiTaggingWarning(true);
    if (!context.mounted) return null;
  }

  return showAdaptiveModalSheet<AiTagSelectionResult>(
    context: context,
    maxDialogWidth: 560,
    maxDialogHeight: 720,
    bottomSheetHeightFactor: null,
    builder: (_) => _AiTagSuggestionsBody(
      image: image,
      aiTaggerService: aiTaggerService,
      settingsRepository: settingsRepository,
      tagDatabaseRepository: tagDatabaseRepository,
      existingTags: existingTags,
      allowRatingApply: allowRatingApply,
    ),
  );
}

class _AiTagSuggestionsBody extends StatefulWidget {
  const _AiTagSuggestionsBody({
    required this.image,
    required this.aiTaggerService,
    required this.settingsRepository,
    this.tagDatabaseRepository,
    required this.existingTags,
    required this.allowRatingApply,
  });

  final AiImageInput image;
  final AiTaggerService aiTaggerService;
  final SettingsRepository settingsRepository;
  final TagDatabaseRepository? tagDatabaseRepository;
  final Set<String> existingTags;
  final bool allowRatingApply;

  @override
  State<_AiTagSuggestionsBody> createState() => _AiTagSuggestionsBodyState();
}

class _AiTagSuggestionsBodyState extends State<_AiTagSuggestionsBody> {
  CancelToken? _cancelToken;
  bool _loading = true;
  AiTaggingResult? _result;
  String? _errorMessage;
  bool _errorIsSafetyBlock = false;
  bool _errorNeedsConfig = false;

  final Set<String> _selectedTags = {};
  bool _applySuggestedRating = false;

  @override
  void initState() {
    super.initState();
    _runAnalysis();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _runAnalysis() async {
    _cancelToken?.cancel('Restarted');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _loading = true;
      _result = null;
      _errorMessage = null;
      _errorIsSafetyBlock = false;
      _errorNeedsConfig = false;
      _selectedTags.clear();
      _applySuggestedRating = false;
    });

    try {
      final result = await widget.aiTaggerService.analyzeImage(
        image: widget.image,
        existingTags: widget.existingTags,
        cancelToken: token,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _result = result;
        for (final suggestion in result.suggestions) {
          if (!suggestion.alreadyPresent &&
              (suggestion.matchedInDatabase || !result.databaseChecked)) {
            _selectedTags.add(suggestion.tag);
          }
        }
      });
    } on AiTaggerException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = e.message;
        _errorIsSafetyBlock = e.isSafetyBlock;
        _errorNeedsConfig = e.needsConfiguration;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'AI tagging failed: $e';
      });
    }
  }

  Future<void> _openSettings() async {
    await showAiTaggerSettingsSheet(
      context: context,
      settingsRepository: widget.settingsRepository,
      aiTaggerService: widget.aiTaggerService,
      tagDatabaseRepository: widget.tagDatabaseRepository,
    );
    if (mounted) {
      await _runAnalysis();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final provider = widget.settingsRepository.settings.aiTaggerProvider;
    final guidance = guidanceForProvider(provider);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.auto_awesome,
            title: 'AI Tag Suggestions',
            subtitle: guidance.title,
            trailing: [
              IconButton(
                key: const ValueKey('ai_suggestions_settings_button'),
                tooltip: 'AI Model Settings',
                onPressed: _openSettings,
                icon: const Icon(Icons.tune_rounded),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ExpressiveBannerCard(
                    key: const ValueKey('ai_suggestions_disclaimer_card'),
                    tone: guidance.nsfwFriendly
                        ? ExpressiveBannerTone.info
                        : ExpressiveBannerTone.warning,
                    message: guidance.nsfwFriendly
                        ? 'Review every tag before adding — e621 requires accurate human-verified tags (local model: ${guidance.nsfwSupportLabel}, ${guidance.privacyLabel}).'
                        : 'Heads-up: ${guidance.shortLabel} (${guidance.nsfwSupportLabel}) enforces safety filters on NSFW art and may miss e621-specific tags. Always verify tags before saving.',
                  ),
                  const SizedBox(height: 12),
                  if (_loading)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Column(
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(
                            'Analyzing image with ${guidance.shortLabel}…',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    )
                  else if (_errorMessage != null)
                    ExpressiveBannerCard(
                      key: const ValueKey('ai_suggestions_error_card'),
                      tone: ExpressiveBannerTone.error,
                      title: _errorIsSafetyBlock
                          ? 'Blocked by Model Safety Filter'
                          : 'Could Not Suggest Tags',
                      message: _errorMessage!,
                      action: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (_errorNeedsConfig || _errorIsSafetyBlock)
                            FilledButton.tonalIcon(
                              key: const ValueKey(
                                'ai_error_open_settings_button',
                              ),
                              onPressed: _openSettings,
                              icon: const Icon(Icons.tune_rounded, size: 18),
                              label: const Text('Change Model / Settings'),
                            ),
                          OutlinedButton.icon(
                            key: const ValueKey('ai_error_retry_button'),
                            onPressed: _runAnalysis,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    )
                  else if (_result != null) ...[
                    _buildResultContent(theme, colors, _result!),
                  ],
                ],
              ),
            ),
          ),
          if (!_loading && _result != null) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 4,
                      children: [
                        TextButton(
                          onPressed: () {
                            setState(() {
                              for (final s in _result!.suggestions) {
                                if (!s.alreadyPresent) {
                                  _selectedTags.add(s.tag);
                                }
                              }
                            });
                          },
                          child: const Text('All'),
                        ),
                        TextButton(
                          onPressed: () =>
                              setState(() => _selectedTags.clear()),
                          child: const Text('None'),
                        ),
                      ],
                    ),
                    FilledButton.icon(
                      key: const ValueKey('ai_apply_tags_button'),
                      onPressed: _selectedTags.isEmpty && !_applySuggestedRating
                          ? null
                          : () {
                              Navigator.of(context).pop(
                                AiTagSelectionResult(
                                  tags: _selectedTags.toList(growable: false),
                                  rating: _applySuggestedRating
                                      ? _result!.suggestedRating
                                      : null,
                                ),
                              );
                            },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text('Add ${_selectedTags.length} Tag(s)'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildResultContent(
    ThemeData theme,
    ColorScheme colors,
    AiTaggingResult result,
  ) {
    final brightness = theme.brightness;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final warning in result.warnings) ...[
          ExpressiveBannerCard(
            tone: ExpressiveBannerTone.warning,
            message: warning,
          ),
          const SizedBox(height: 8),
        ],
        Text(
          '${result.modelLabel} · ${result.suggestions.length} tag(s)'
          '${result.databaseChecked ? ' verified in local tag DB' : ''}'
          '${result.filteredOutCount > 0 ? ' (${result.filteredOutCount} unknown dropped)' : ''}',
          key: const ValueKey('ai_suggestions_summary_text'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        if (widget.allowRatingApply && result.suggestedRating != null) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('ai_apply_rating_checkbox'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _applySuggestedRating,
            onChanged: (v) =>
                setState(() => _applySuggestedRating = v ?? false),
            title: Text(
              'Also apply suggested rating: ${_ratingLabel(result.suggestedRating!)}',
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (result.suggestions.isEmpty)
          Text(
            'No matching tags met the current threshold. Try lowering the confidence threshold or switching models.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in result.suggestions)
                _buildTagChip(theme, colors, brightness, s),
            ],
          ),
      ],
    );
  }

  Widget _buildTagChip(
    ThemeData theme,
    ColorScheme colors,
    Brightness brightness,
    AiTagSuggestion suggestion,
  ) {
    final categoryColor = tagCategoryColor(
      PostTagCategory.fromApiId(suggestion.category),
      brightness,
    );
    final selected = _selectedTags.contains(suggestion.tag);
    final parts = <String>[suggestion.tag];
    if (suggestion.confidence != null) {
      parts.add('${(suggestion.confidence! * 100).round()}%');
    }
    if (suggestion.resolvedFromAlias != null) {
      parts.add('← ${suggestion.resolvedFromAlias}');
    }
    if (suggestion.alreadyPresent) {
      parts.add('added');
    }

    return FilterChip(
      key: ValueKey('ai_tag_chip_${suggestion.tag}'),
      selected: selected,
      onSelected: suggestion.alreadyPresent
          ? null
          : (value) {
              setState(() {
                if (value) {
                  _selectedTags.add(suggestion.tag);
                } else {
                  _selectedTags.remove(suggestion.tag);
                }
              });
            },
      label: Text(
        parts.join(' · '),
        style: theme.textTheme.labelMedium?.copyWith(
          color: suggestion.alreadyPresent
              ? colors.onSurfaceVariant
              : categoryColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _ratingLabel(String code) => switch (code) {
    's' => 'Safe (s)',
    'q' => 'Questionable (q)',
    'e' => 'Explicit (e)',
    _ => code,
  };
}
