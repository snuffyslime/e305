import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/ai_tagger/ai_tagger_models.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/ai_tagger/huggingface_model_manager.dart';
import '../../data/ai_tagger/native_ai_tagger_bridge.dart';
import '../../data/downloads/background_download_notifier.dart';
import '../../data/security/network_security.dart';
import '../../data/settings/app_settings.dart';
import '../../data/tags/tag_database_repository.dart';
import '../ai_tagger/ai_tagging_warning_dialog.dart';
import '../widgets/expressive_ui.dart';

/// Opens the standalone AI Auto-Tagging configuration sheet/dialog so users
/// can pick models, read pros/cons, download HuggingFace taggers, or enter API
/// keys directly from Upload Post or Edit Post.
Future<void> showAiTaggerSettingsSheet({
  required BuildContext context,
  required SettingsRepository settingsRepository,
  required AiTaggerService aiTaggerService,
  TagDatabaseRepository? tagDatabaseRepository,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 560,
    maxDialogHeight: 740,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.auto_awesome_outlined,
            title: 'AI Auto-Tagging Settings',
            trailing: [
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(sheetContext).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: AiTaggerSettingsSection(
                settingsRepository: settingsRepository,
                aiTaggerService: aiTaggerService,
                tagDatabaseRepository: tagDatabaseRepository,
                showSectionHeader: false,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Settings section for configuring AI image auto-tagging providers, reading
/// model pros/cons warnings, managing HuggingFace ONNX downloads, and entering
/// Gemini / Claude / OpenAI / HuggingFace API keys.
class AiTaggerSettingsSection extends StatefulWidget {
  const AiTaggerSettingsSection({
    super.key,
    required this.settingsRepository,
    required this.aiTaggerService,
    this.tagDatabaseRepository,
    this.showSectionHeader = true,
    this.warningCountdownDuration = const Duration(seconds: 10),
  });

  final SettingsRepository settingsRepository;
  final AiTaggerService aiTaggerService;
  final TagDatabaseRepository? tagDatabaseRepository;
  final bool showSectionHeader;
  final Duration warningCountdownDuration;

  @override
  State<AiTaggerSettingsSection> createState() =>
      _AiTaggerSettingsSectionState();
}

class _AiTaggerSettingsSectionState extends State<AiTaggerSettingsSection> {
  late final TextEditingController _customRepoController;
  late final TextEditingController _customModelFileController;
  late final TextEditingController _customTagsFileController;
  late final TextEditingController _hfTokenController;
  late final TextEditingController _geminiKeyController;
  late final TextEditingController _geminiModelController;
  late final TextEditingController _claudeKeyController;
  late final TextEditingController _claudeModelController;
  late final TextEditingController _openaiKeyController;
  late final TextEditingController _openaiModelController;
  late final TextEditingController _openaiBaseUrlController;

  bool _showSecrets = false;

  // Native availability states
  bool? _onnxSupported;
  NativeAiAvailability? _geminiNanoStatus;
  NativeAiAvailability? _appleStatus;
  bool _downloadingGeminiNano = false;

  // HuggingFace model management
  DownloadedHfModelInfo? _downloadedModel;
  HfInterruptedDownloadInfo? _interruptedDownload;
  bool _checkingDownload = false;
  bool _inspectingCustomRepo = false;
  HuggingFaceModelSpec? _inspectedCustomSpec;
  bool _resolvingSpecForDownload = false;
  bool _wasManagerDownloading = false;
  String? _statusMessage;
  bool _statusIsError = false;
  double? _draftConfidenceThreshold;
  int? _draftMaxSuggestedTags;

  @override
  void initState() {
    super.initState();
    final s = widget.settingsRepository.settings;
    _customRepoController = TextEditingController(
      text: s.aiCustomHuggingFaceRepo ?? '',
    );
    _customModelFileController = TextEditingController(
      text: s.aiCustomHuggingFaceModelFile ?? '',
    );
    _customTagsFileController = TextEditingController(
      text: s.aiCustomHuggingFaceTagsFile ?? '',
    );
    _hfTokenController = TextEditingController(
      text: s.aiHuggingFaceToken ?? '',
    );
    _geminiKeyController = TextEditingController(text: s.geminiApiKey ?? '');
    _geminiModelController = TextEditingController(text: s.geminiModel);
    _claudeKeyController = TextEditingController(text: s.claudeApiKey ?? '');
    _claudeModelController = TextEditingController(text: s.claudeModel);
    _openaiKeyController = TextEditingController(text: s.openaiApiKey ?? '');
    _openaiModelController = TextEditingController(text: s.openaiModel);
    _openaiBaseUrlController = TextEditingController(text: s.openaiBaseUrl);

    final hfManager = widget.aiTaggerService.huggingFaceManager;
    _wasManagerDownloading = hfManager.isDownloading;
    hfManager.addListener(_onHfManagerChanged);
    final outcome = hfManager.lastOutcome;
    if (outcome != null && outcome.repoId == _activeHfRepoId(s)) {
      _statusMessage = outcome.message;
      _statusIsError = outcome.status == HfDownloadOutcomeStatus.failed;
    }

    _refreshPlatformStatuses();
    _refreshDownloadedModel();
  }

  @override
  void dispose() {
    // Do NOT cancel active model downloads on dispose — they continue in the
    // background inside HuggingFaceModelManager with foreground notifications.
    widget.aiTaggerService.huggingFaceManager.removeListener(
      _onHfManagerChanged,
    );
    _customRepoController.dispose();
    _customModelFileController.dispose();
    _customTagsFileController.dispose();
    _hfTokenController.dispose();
    _geminiKeyController.dispose();
    _geminiModelController.dispose();
    _claudeKeyController.dispose();
    _claudeModelController.dispose();
    _openaiKeyController.dispose();
    _openaiModelController.dispose();
    _openaiBaseUrlController.dispose();
    super.dispose();
  }

  void _onHfManagerChanged() {
    if (!mounted) return;
    final hfManager = widget.aiTaggerService.huggingFaceManager;
    final nowDownloading = hfManager.isDownloading;
    final finishedDownload = _wasManagerDownloading && !nowDownloading;
    _wasManagerDownloading = nowDownloading;

    if (finishedDownload) {
      final outcome = hfManager.lastOutcome;
      if (outcome != null) {
        setState(() {
          _statusMessage = outcome.message;
          _statusIsError = outcome.status == HfDownloadOutcomeStatus.failed;
          if (outcome.status == HfDownloadOutcomeStatus.completed &&
              outcome.repoId ==
                  _activeHfRepoId(widget.settingsRepository.settings)) {
            _downloadedModel = outcome.downloadedInfo;
            _interruptedDownload = null;
          }
        });
      }
      unawaited(_refreshDownloadedModel());
      return;
    }

    setState(() {});
  }

  Future<void> _refreshPlatformStatuses() async {
    try {
      final bridge = widget.aiTaggerService.nativeBridge;
      final results = await Future.wait([
        bridge.isOnnxSupported(),
        bridge.checkGeminiNanoStatus(),
        bridge.checkAppleIntelligenceStatus(),
      ]);
      if (!mounted) return;
      setState(() {
        _onnxSupported = results[0] as bool;
        _geminiNanoStatus = results[1] as NativeAiAvailability;
        _appleStatus = results[2] as NativeAiAvailability;
      });
    } catch (_) {
      // Gracefully ignore missing plugin implementations (e.g., unit/widget tests).
    }
  }

  String _activeHfRepoId(AppSettings settings) {
    final preset = HuggingFaceTaggerPreset.byId(settings.aiHuggingFacePresetId);
    if (preset != null) return preset.repoId;
    return HuggingFaceModelManager.normalizeRepoId(
      _customRepoController.text.isNotEmpty
          ? _customRepoController.text
          : (settings.aiCustomHuggingFaceRepo ?? ''),
    );
  }

  Future<void> _refreshDownloadedModel() async {
    final repoId = _activeHfRepoId(widget.settingsRepository.settings);
    if (repoId.isEmpty) {
      if (mounted) {
        setState(() {
          _downloadedModel = null;
          _interruptedDownload = null;
          _checkingDownload = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _checkingDownload = true);
    final manager = widget.aiTaggerService.huggingFaceManager;
    DownloadedHfModelInfo? info;
    HfInterruptedDownloadInfo? interrupted;
    try {
      info = await manager.getDownloadedModel(repoId);
      if (manager.activeDownload?.repoId != repoId) {
        interrupted = await manager.getInterruptedDownload(repoId);
      }
    } catch (_) {
      info = null;
      interrupted = null;
    }
    if (!mounted) return;
    setState(() {
      _downloadedModel = info;
      _interruptedDownload = interrupted;
      _checkingDownload = false;
    });
  }

  Future<void> _saveCustomHfConfig() async {
    await widget.settingsRepository.setAiCustomHuggingFaceConfig(
      repo: _customRepoController.text,
      modelFile: _customModelFileController.text,
      tagsFile: _customTagsFileController.text,
      token: _hfTokenController.text,
      updateToken: true,
    );
    await _refreshDownloadedModel();
  }

  Future<void> _inspectCustomRepository() async {
    await _saveCustomHfConfig();
    if (!mounted) return;
    setState(() {
      _inspectingCustomRepo = true;
      _inspectedCustomSpec = null;
      _statusMessage = null;
    });
    try {
      final s = widget.settingsRepository.settings;
      final spec = await widget.aiTaggerService.huggingFaceManager
          .inspectRepository(
            s.aiCustomHuggingFaceRepo ?? '',
            preferredModelFile: s.aiCustomHuggingFaceModelFile,
            preferredTagsFile: s.aiCustomHuggingFaceTagsFile,
            preprocessMode: s.aiCustomHuggingFacePreprocess,
            accessToken: s.aiHuggingFaceToken,
          );
      if (!mounted) return;
      setState(() {
        _inspectingCustomRepo = false;
        _inspectedCustomSpec = spec;
        _statusIsError = false;
        _statusMessage =
            'Detected ${spec.modelFile}${spec.externalDataFile != null ? ' + ${spec.externalDataFile}' : ''} and ${spec.tagsFile}.';
      });
    } on AiTaggerException catch (e) {
      if (!mounted) return;
      setState(() {
        _inspectingCustomRepo = false;
        _statusIsError = true;
        _statusMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _inspectingCustomRepo = false;
        _statusIsError = true;
        _statusMessage =
            'Could not inspect repository: ${NetworkSecurity.sanitizeErrorMessage(e)}';
      });
    }
  }

  Future<void> _downloadActiveHfModel({
    HuggingFaceModelSpec? resumeSpec,
  }) async {
    final s = widget.settingsRepository.settings;
    if (resumeSpec == null &&
        s.aiHuggingFacePresetId == HuggingFaceTaggerPreset.customPresetId) {
      await _saveCustomHfConfig();
    }
    if (!mounted) return;

    // Best-effort, non-blocking Android 13+ notification permission request so
    // background foreground progress notifications can appear cleanly.
    unawaited(BackgroundDownloadNotifier.instance.requestNotificationPermission());

    setState(() {
      _resolvingSpecForDownload = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    try {
      final latest = widget.settingsRepository.settings;
      final manager = widget.aiTaggerService.huggingFaceManager;
      final spec =
          resumeSpec ??
          await manager.resolveSpec(
            presetId: latest.aiHuggingFacePresetId,
            customRepo: latest.aiCustomHuggingFaceRepo,
            customModelFile: latest.aiCustomHuggingFaceModelFile,
            customTagsFile: latest.aiCustomHuggingFaceTagsFile,
            customPreprocessMode: latest.aiCustomHuggingFacePreprocess,
            accessToken: latest.aiHuggingFaceToken,
          );
      if (mounted) {
        setState(() => _resolvingSpecForDownload = false);
      }
      final downloaded = await manager.startBackgroundDownload(
        spec,
        accessToken: latest.aiHuggingFaceToken,
      );
      if (!mounted) return;
      setState(() {
        _downloadedModel = downloaded;
        _interruptedDownload = null;
        _statusIsError = false;
        _statusMessage =
            'Downloaded ${spec.repoId} (${_formatBytes(downloaded.totalBytes)}).';
      });
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _resolvingSpecForDownload = false;
        _statusIsError = e.type != DioExceptionType.cancel;
        _statusMessage = e.type == DioExceptionType.cancel
            ? 'Download cancelled. Partial progress was saved.'
            : 'Download failed: ${NetworkSecurity.sanitizeErrorMessage(e)}';
      });
      await _refreshDownloadedModel();
    } on AiTaggerException catch (e) {
      if (!mounted) return;
      setState(() {
        _resolvingSpecForDownload = false;
        _statusIsError = true;
        _statusMessage = NetworkSecurity.redactSensitiveText(e.message);
      });
      await _refreshDownloadedModel();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resolvingSpecForDownload = false;
        _statusIsError = true;
        _statusMessage =
            'Download failed: ${NetworkSecurity.sanitizeErrorMessage(e)}';
      });
      await _refreshDownloadedModel();
    }
  }

  Future<void> _discardInterruptedDownload() async {
    final repoId = _activeHfRepoId(widget.settingsRepository.settings);
    if (repoId.isEmpty) return;
    await widget.aiTaggerService.huggingFaceManager.discardInterruptedDownload(
      repoId,
    );
    if (!mounted) return;
    setState(() {
      _interruptedDownload = null;
      _statusIsError = false;
      _statusMessage = 'Discarded partial download for $repoId.';
    });
    await _refreshDownloadedModel();
  }

  Future<void> _deleteActiveHfModel() async {
    final repoId = _activeHfRepoId(widget.settingsRepository.settings);
    if (repoId.isEmpty) return;
    await widget.aiTaggerService.nativeBridge.unloadOnnxModel();
    await widget.aiTaggerService.huggingFaceManager.deleteModel(repoId);
    if (!mounted) return;
    setState(() {
      _downloadedModel = null;
      _interruptedDownload = null;
      _statusIsError = false;
      _statusMessage = 'Deleted local model files for $repoId.';
    });
  }

  Future<void> _downloadGeminiNano() async {
    setState(() {
      _downloadingGeminiNano = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final status = await widget.aiTaggerService.nativeBridge
          .downloadGeminiNano();
      if (!mounted) return;
      setState(() {
        _downloadingGeminiNano = false;
        _geminiNanoStatus = status;
        _statusIsError = false;
        _statusMessage = 'Gemini Nano is ready on this device.';
      });
    } on AiTaggerException catch (e) {
      if (!mounted) return;
      setState(() {
        _downloadingGeminiNano = false;
        _statusIsError = true;
        _statusMessage = e.message;
      });
    }
  }

  Future<void> _onToggleAiEnabled(bool enable) async {
    if (!enable) {
      await widget.settingsRepository.setAiTaggingEnabled(false);
      return;
    }
    if (!widget.settingsRepository.settings.hasAcknowledgedAiTaggingWarning) {
      final confirmed = await showAiTaggingWarningDialog(
        context,
        countdownDuration: widget.warningCountdownDuration,
      );
      if (confirmed != true || !mounted) return;
      await widget.settingsRepository.setHasAcknowledgedAiTaggingWarning(true);
    }
    await widget.settingsRepository.setAiTaggingEnabled(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.settingsRepository,
      builder: (context, _) {
        final settings = widget.settingsRepository.settings;
        final aiEnabled = settings.aiTaggingEnabled;
        final provider = settings.aiTaggerProvider;
        final guidance = guidanceForProvider(provider);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showSectionHeader) ...[
              const AppSectionHeader(
                title: 'AI Auto-Tagging',
                subtitle:
                    'Optional helper that suggests tags from images and resolves them against the local e621 SQLite tag database.',
              ),
              const SizedBox(height: 8),
            ],
            SwitchListTile(
              key: const ValueKey('ai_tagging_enabled_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable AI Auto-Tagging'),
              subtitle: Text(
                aiEnabled
                    ? 'Enabled — AI Suggest Tags appears in Upload Post, Batch Review, and Post Editor.'
                    : 'Disabled by default. Turn on to configure local models or API keys and show AI Suggest Tags.',
              ),
              value: aiEnabled,
              onChanged: (value) {
                unawaited(_onToggleAiEnabled(value));
              },
            ),
            if (aiEnabled) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in AiTaggerProvider.values)
                    ChoiceChip(
                      key: ValueKey('ai_provider_chip_${item.name}'),
                      label: Text(guidanceForProvider(item).shortLabel),
                      selected: provider == item,
                      onSelected: (_) {
                        setState(() => _statusMessage = null);
                        unawaited(
                          widget.settingsRepository.setAiTaggerProvider(item),
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _buildProviderGuidanceCard(theme, colors, guidance),
              const SizedBox(height: 12),
              switch (provider) {
                AiTaggerProvider.huggingfaceOnnx => _buildHuggingFacePanel(
                  theme,
                  colors,
                  settings,
                ),
                AiTaggerProvider.geminiNano => _buildGeminiNanoPanel(
                  theme,
                  colors,
                ),
                AiTaggerProvider.appleIntelligence =>
                  _buildAppleIntelligencePanel(theme, colors),
                AiTaggerProvider.geminiCloud => _buildGeminiCloudPanel(
                  theme,
                  colors,
                ),
                AiTaggerProvider.claude => _buildClaudePanel(theme, colors),
                AiTaggerProvider.openai => _buildOpenAiPanel(theme, colors),
              },
              if (_statusMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  _statusMessage!,
                  key: const ValueKey('ai_settings_status_text'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _statusIsError ? colors.error : colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _buildSharedDatabaseOptions(theme, colors, settings),
            ],
          ],
        );
      },
    );
  }

  Widget _buildProviderGuidanceCard(
    ThemeData theme,
    ColorScheme colors,
    AiProviderGuidance guidance,
  ) {
    final bgColor = guidance.nsfwFriendly
        ? colors.secondaryContainer.withValues(alpha: 0.55)
        : colors.errorContainer.withValues(alpha: 0.45);
    final fgColor = guidance.nsfwFriendly
        ? colors.onSecondaryContainer
        : colors.onErrorContainer;

    return Card(
      key: const ValueKey('ai_provider_guidance_card'),
      elevation: 0,
      color: bgColor,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  guidance.nsfwFriendly
                      ? Icons.verified_user_outlined
                      : Icons.warning_amber_rounded,
                  size: 18,
                  color: fgColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    guidance.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: fgColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AppStatusPill(
                  label: guidance.nsfwSupportLabel,
                  backgroundColor: Colors.transparent,
                  foregroundColor: fgColor,
                  borderColor: fgColor.withValues(alpha: 0.45),
                ),
                AppStatusPill(
                  label: guidance.privacyLabel,
                  backgroundColor: Colors.transparent,
                  foregroundColor: fgColor,
                  borderColor: fgColor.withValues(alpha: 0.45),
                ),
                AppStatusPill(
                  label: guidance.costLabel,
                  backgroundColor: Colors.transparent,
                  foregroundColor: fgColor,
                  borderColor: fgColor.withValues(alpha: 0.45),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              guidance.summary,
              style: theme.textTheme.bodySmall?.copyWith(color: fgColor),
            ),
            const SizedBox(height: 8),
            Text(
              'Pros',
              style: theme.textTheme.labelMedium?.copyWith(
                color: fgColor,
                fontWeight: FontWeight.w700,
              ),
            ),
            for (final pro in guidance.pros)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '+ ',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        pro,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: fgColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Text(
              'Cons & Warnings',
              style: theme.textTheme.labelMedium?.copyWith(
                color: fgColor,
                fontWeight: FontWeight.w700,
              ),
            ),
            for (final con in guidance.cons)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '! ',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        con,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: fgColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHuggingFacePanel(
    ThemeData theme,
    ColorScheme colors,
    AppSettings settings,
  ) {
    final presetId = settings.aiHuggingFacePresetId;
    final selectedPreset = HuggingFaceTaggerPreset.byId(presetId);
    final isCustom = selectedPreset == null;
    final hfManager = widget.aiTaggerService.huggingFaceManager;
    final activeDownload = hfManager.activeDownload;
    final isDownloading = _resolvingSpecForDownload || activeDownload != null;
    final downloadProgress = activeDownload?.progress;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_onnxSupported == false) ...[
          const ExpressiveBannerCard(
            tone: ExpressiveBannerTone.info,
            message:
                'Native ONNX Runtime inference is currently enabled on Android. On this platform, choose Apple Intelligence, Gemini, Claude, or an OpenAI-compatible server.',
          ),
          const SizedBox(height: 12),
        ],
        Text(
          'HuggingFace e621 Model',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in HuggingFaceTaggerPreset.builtInPresets)
              ChoiceChip(
                key: ValueKey('ai_hf_preset_${preset.id}'),
                label: Text('${preset.name} (${preset.approximateSizeLabel})'),
                selected: presetId == preset.id,
                onSelected: isDownloading
                    ? null
                    : (_) async {
                        await widget.settingsRepository.setAiHuggingFacePresetId(
                          preset.id,
                        );
                        await widget.settingsRepository
                            .setAiConfidenceThreshold(
                              preset.recommendedThreshold,
                            );
                        if (!mounted) return;
                        setState(() {
                          _draftConfidenceThreshold = null;
                          _statusMessage = null;
                        });
                        await _refreshDownloadedModel();
                      },
              ),
            ChoiceChip(
              key: const ValueKey('ai_hf_preset_custom'),
              label: const Text('Custom HuggingFace Repo'),
              selected: isCustom,
              onSelected: isDownloading
                  ? null
                  : (_) async {
                      await widget.settingsRepository.setAiHuggingFacePresetId(
                        HuggingFaceTaggerPreset.customPresetId,
                      );
                      if (!mounted) return;
                      setState(() => _statusMessage = null);
                      await _refreshDownloadedModel();
                    },
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (selectedPreset != null)
          Card(
            key: const ValueKey('ai_hf_model_guidance_card'),
            elevation: 0,
            color: colors.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${selectedPreset.repoId} · ${selectedPreset.approximateSizeLabel}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    selectedPreset.tagVocabularySummary,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final p in selectedPreset.pros)
                    Text('+ $p', style: theme.textTheme.bodySmall),
                  for (final c in selectedPreset.cons)
                    Text(
                      '! $c',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                ],
              ),
            ),
          )
        else ...[
          Card(
            key: const ValueKey('ai_hf_custom_warning_card'),
            elevation: 0,
            color: colors.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Custom HuggingFace ONNX Repository',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Enter any HuggingFace repo containing an .onnx image tagger and a tag CSV/JSON file (e.g. toynya/Z3D-E621-Convnext or Camais03/camie-tagger-v2). Note: Very large models (> 1.5 GB) or custom multi-input graphs may fail or exceed mobile RAM.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('ai_hf_custom_repo_input'),
                    controller: _customRepoController,
                    decoration: const InputDecoration(
                      labelText: 'Repository ID or URL',
                      hintText: 'owner/model-repo',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, fieldConstraints) {
                      final stackVertically =
                          fieldConstraints.maxWidth < 360 ||
                          MediaQuery.textScalerOf(context).scale(16) > 22;
                      final modelField = TextField(
                        key: const ValueKey('ai_hf_custom_model_file_input'),
                        controller: _customModelFileController,
                        decoration: const InputDecoration(
                          labelText: 'ONNX file (optional)',
                          hintText: 'Auto-detect',
                          border: OutlineInputBorder(),
                        ),
                      );
                      final tagsField = TextField(
                        key: const ValueKey('ai_hf_custom_tags_file_input'),
                        controller: _customTagsFileController,
                        decoration: const InputDecoration(
                          labelText: 'Tags file (optional)',
                          hintText: 'Auto-detect',
                          border: OutlineInputBorder(),
                        ),
                      );
                      if (stackVertically) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            modelField,
                            const SizedBox(height: 8),
                            tagsField,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: modelField),
                          const SizedBox(width: 8),
                          Expanded(child: tagsField),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<HuggingFacePreprocessMode>(
                    key: const ValueKey('ai_hf_custom_preprocess_dropdown'),
                    initialValue: settings.aiCustomHuggingFacePreprocess,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Image preprocessing',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: HuggingFacePreprocessMode.auto,
                        child: Text(
                          'Auto (preprocess.json / info.json)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: HuggingFacePreprocessMode.wd14NhwcBgr255,
                        child: Text(
                          'WD14 / Z3D (NHWC BGR 0..255)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: HuggingFacePreprocessMode.nchwRgb01,
                        child: Text(
                          'PyTorch / timm (NCHW RGB 0..1)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: HuggingFacePreprocessMode.nchwRgbNeg1To1,
                        child: Text(
                          'SigLIP / JTP (NCHW RGB -1..1)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: (mode) {
                      if (mode == null) return;
                      unawaited(
                        widget.settingsRepository.setAiCustomHuggingFaceConfig(
                          repo: _customRepoController.text,
                          modelFile: _customModelFileController.text,
                          tagsFile: _customTagsFileController.text,
                          preprocessMode: mode,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('ai_hf_token_input'),
                    controller: _hfTokenController,
                    obscureText: !_showSecrets,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'HuggingFace Token (optional, for gated repos)',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () =>
                            setState(() => _showSecrets = !_showSecrets),
                        icon: Icon(
                          _showSecrets
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('ai_hf_inspect_repo_button'),
                        onPressed: _inspectingCustomRepo || isDownloading
                            ? null
                            : _inspectCustomRepository,
                        icon: _inspectingCustomRepo
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.search, size: 18),
                        label: const Text('Inspect Repo'),
                      ),
                      FilledButton.tonal(
                        key: const ValueKey('ai_hf_save_custom_button'),
                        onPressed: isDownloading
                            ? null
                            : () async {
                                await _saveCustomHfConfig();
                                if (mounted) {
                                  setState(() {
                                    _statusIsError = false;
                                    _statusMessage =
                                        'Saved custom HuggingFace model settings.';
                                  });
                                }
                              },
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                  if (_inspectedCustomSpec != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Ready to download: ${_inspectedCustomSpec!.modelFile} & ${_inspectedCustomSpec!.tagsFile}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (isDownloading) ...[
          LinearProgressIndicator(value: downloadProgress?.fraction),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      activeDownload?.statusNote ??
                          (downloadProgress == null
                              ? 'Preparing HuggingFace download…'
                              : 'Downloading ${downloadProgress.currentFile} '
                                    '(${downloadProgress.fileIndex + 1}/${downloadProgress.totalFiles}) '
                                    '${_formatBytes(downloadProgress.receivedBytes)}'
                                    '${downloadProgress.totalBytes > 0 ? ' / ${_formatBytes(downloadProgress.totalBytes)}' : ''}'),
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Continues in the background if you close Settings.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                key: const ValueKey('ai_hf_cancel_download_button'),
                onPressed: hfManager.cancelActiveDownload,
                child: const Text('Cancel'),
              ),
            ],
          ),
        ] else ...[
          if (_interruptedDownload != null) ...[
            ExpressiveBannerCard(
              key: const ValueKey('ai_hf_interrupted_banner'),
              tone: ExpressiveBannerTone.warning,
              title: _interruptedDownload!.savedBytes > 0
                  ? 'Interrupted download found (${_formatBytes(_interruptedDownload!.savedBytes)} saved)'
                  : 'Interrupted download found',
              message:
                  'Resume where you left off without re-downloading saved bytes, or discard partial files.',
              action: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('ai_hf_resume_download_button'),
                    onPressed: () => _downloadActiveHfModel(
                      resumeSpec: _interruptedDownload?.spec,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(
                      _interruptedDownload!.savedBytes > 0
                          ? 'Resume download (${_formatBytes(_interruptedDownload!.savedBytes)} saved)'
                          : 'Resume download',
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('ai_hf_discard_download_button'),
                    onPressed: _discardInterruptedDownload,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Discard'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('ai_hf_download_button'),
                onPressed: _checkingDownload ? null : _downloadActiveHfModel,
                icon: Icon(
                  _downloadedModel != null
                      ? Icons.refresh_rounded
                      : Icons.download_rounded,
                  size: 18,
                ),
                label: Text(
                  _downloadedModel != null
                      ? 'Re-download (${_formatBytes(_downloadedModel!.totalBytes)})'
                      : 'Download Model',
                ),
              ),
              if (_downloadedModel != null)
                OutlinedButton.icon(
                  key: const ValueKey('ai_hf_delete_button'),
                  onPressed: _deleteActiveHfModel,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Delete'),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Confidence threshold: ${((_draftConfidenceThreshold ?? settings.aiConfidenceThreshold) * 100).round()}%',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
        Slider(
          key: const ValueKey('ai_confidence_slider'),
          min: AppSettings.minAiConfidenceThreshold,
          max: AppSettings.maxAiConfidenceThreshold,
          divisions: 16,
          value: (_draftConfidenceThreshold ?? settings.aiConfidenceThreshold)
              .clamp(
                AppSettings.minAiConfidenceThreshold,
                AppSettings.maxAiConfidenceThreshold,
              ),
          onChanged: (value) {
            setState(() => _draftConfidenceThreshold = value);
          },
          onChangeEnd: (value) {
            setState(() => _draftConfidenceThreshold = null);
            unawaited(widget.settingsRepository.setAiConfidenceThreshold(value));
          },
        ),
      ],
    );
  }

  Widget _buildGeminiNanoPanel(ThemeData theme, ColorScheme colors) {
    final statusText = switch (_geminiNanoStatus) {
      NativeAiAvailability.available => 'Available & downloaded on this device',
      NativeAiAvailability.downloadable =>
        'Supported — ready to download via Android AICore',
      NativeAiAvailability.downloading => 'Currently downloading via AICore…',
      NativeAiAvailability.unavailable ||
      NativeAiAvailability.requiresOs27 =>
        'Not supported on this device (requires AICore / Gemini Nano hardware)',
      null => 'Checking device support…',
    };

    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Device status: $statusText',
              key: const ValueKey('ai_gemini_nano_status_text'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('ai_gemini_nano_check_button'),
                  onPressed: _refreshPlatformStatuses,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Check Status'),
                ),
                if (_geminiNanoStatus == NativeAiAvailability.downloadable)
                  FilledButton.tonalIcon(
                    key: const ValueKey('ai_gemini_nano_download_button'),
                    onPressed: _downloadingGeminiNano
                        ? null
                        : _downloadGeminiNano,
                    icon: _downloadingGeminiNano
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Download Gemini Nano'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppleIntelligencePanel(ThemeData theme, ColorScheme colors) {
    final statusText = switch (_appleStatus) {
      NativeAiAvailability.available =>
        'Available on this Apple device (multimodal ready)',
      NativeAiAvailability.requiresOs27 =>
        'Detected iOS/macOS 26 (text-only Foundation Models). Update to iOS/macOS 27+ for image analysis.',
      NativeAiAvailability.unavailable ||
      NativeAiAvailability.downloadable ||
      NativeAiAvailability.downloading =>
        'Unavailable on this device (requires Apple Intelligence on iOS 27 / macOS 27+)',
      null => 'Checking Apple Intelligence status…',
    };

    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Device status: $statusText',
              key: const ValueKey('ai_apple_status_text'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _refreshPlatformStatuses,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Re-check Status'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGeminiCloudPanel(ThemeData theme, ColorScheme colors) {
    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('ai_gemini_key_input'),
              controller: _geminiKeyController,
              obscureText: !_showSecrets,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Google Gemini API Key',
                hintText: 'AIza...',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _showSecrets = !_showSecrets),
                  icon: Icon(
                    _showSecrets
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('ai_gemini_model_input'),
              controller: _geminiModelController,
              decoration: const InputDecoration(
                labelText: 'Gemini Model',
                hintText: AppSettings.defaultGeminiModel,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                key: const ValueKey('ai_gemini_save_button'),
                onPressed: () async {
                  await widget.settingsRepository.setGeminiCloudConfig(
                    apiKey: _geminiKeyController.text,
                    model: _geminiModelController.text,
                  );
                  if (mounted) {
                    setState(() {
                      _statusIsError = false;
                      _statusMessage = 'Saved Gemini API settings.';
                    });
                  }
                },
                child: const Text('Save Gemini Key'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClaudePanel(ThemeData theme, ColorScheme colors) {
    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('ai_claude_key_input'),
              controller: _claudeKeyController,
              obscureText: !_showSecrets,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Anthropic Claude API Key',
                hintText: 'sk-ant-...',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _showSecrets = !_showSecrets),
                  icon: Icon(
                    _showSecrets
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('ai_claude_model_input'),
              controller: _claudeModelController,
              decoration: const InputDecoration(
                labelText: 'Claude Model',
                hintText: AppSettings.defaultClaudeModel,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                key: const ValueKey('ai_claude_save_button'),
                onPressed: () async {
                  await widget.settingsRepository.setClaudeConfig(
                    apiKey: _claudeKeyController.text,
                    model: _claudeModelController.text,
                  );
                  if (mounted) {
                    setState(() {
                      _statusIsError = false;
                      _statusMessage = 'Saved Claude API settings.';
                    });
                  }
                },
                child: const Text('Save Claude Key'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOpenAiPanel(ThemeData theme, ColorScheme colors) {
    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('ai_openai_key_input'),
              controller: _openaiKeyController,
              obscureText: !_showSecrets,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'OpenAI API Key (optional for local Ollama/LM Studio)',
                hintText: 'sk-...',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _showSecrets = !_showSecrets),
                  icon: Icon(
                    _showSecrets
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('ai_openai_model_input'),
              controller: _openaiModelController,
              decoration: const InputDecoration(
                labelText: 'Vision Model',
                hintText: AppSettings.defaultOpenAiModel,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('ai_openai_base_url_input'),
              controller: _openaiBaseUrlController,
              decoration: const InputDecoration(
                labelText: 'API Base URL (OpenAI or Ollama / LM Studio)',
                hintText: AppSettings.defaultOpenAiBaseUrl,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                key: const ValueKey('ai_openai_save_button'),
                onPressed: () async {
                  try {
                    await widget.settingsRepository.setOpenAiConfig(
                      apiKey: _openaiKeyController.text,
                      model: _openaiModelController.text,
                      baseUrl: _openaiBaseUrlController.text,
                    );
                    if (mounted) {
                      setState(() {
                        _statusIsError = false;
                        _statusMessage =
                            'Saved OpenAI / Compatible API settings.';
                      });
                    }
                  } catch (e) {
                    if (mounted) {
                      setState(() {
                        _statusIsError = true;
                        _statusMessage = NetworkSecurity.sanitizeErrorMessage(e);
                      });
                    }
                  }
                },
                child: const Text('Save OpenAI Settings'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSharedDatabaseOptions(
    ThemeData theme,
    ColorScheme colors,
    AppSettings settings,
  ) {
    final dbRepo = widget.tagDatabaseRepository;
    final hasDb = dbRepo?.hasOpenLocalDatabase ?? false;
    final tagCount = dbRepo?.state.tagCount ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('ai_only_db_verified_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Verify tags against local e621 database'),
          subtitle: Text(
            hasDb
                ? 'Local SQLite tag DB ready ($tagCount tags). Aliases auto-resolve and unknown AI tags are filtered out.'
                : 'Local tag DB is not synced yet. Sync it in "Tag autocomplete database" below to enable automatic alias & tag verification.',
          ),
          value: settings.aiOnlyDatabaseVerifiedTags,
          onChanged: (value) {
            unawaited(
              widget.settingsRepository.setAiOnlyDatabaseVerifiedTags(value),
            );
          },
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'Max suggested tags per image: ${_draftMaxSuggestedTags ?? settings.aiMaxSuggestedTags}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
        Slider(
          key: const ValueKey('ai_max_tags_slider'),
          min: AppSettings.minAiMaxSuggestedTags.toDouble(),
          max: AppSettings.maxAiMaxSuggestedTags.toDouble(),
          label: '${_draftMaxSuggestedTags ?? settings.aiMaxSuggestedTags}',
          value: (_draftMaxSuggestedTags ?? settings.aiMaxSuggestedTags)
              .clamp(
                AppSettings.minAiMaxSuggestedTags,
                AppSettings.maxAiMaxSuggestedTags,
              )
              .toDouble(),
          onChanged: (value) {
            final snapped = ((value / 5).round() * 5).clamp(
              AppSettings.minAiMaxSuggestedTags,
              AppSettings.maxAiMaxSuggestedTags,
            );
            setState(() => _draftMaxSuggestedTags = snapped);
          },
          onChangeEnd: (value) {
            final snapped = ((value / 5).round() * 5).clamp(
              AppSettings.minAiMaxSuggestedTags,
              AppSettings.maxAiMaxSuggestedTags,
            );
            setState(() => _draftMaxSuggestedTags = null);
            unawaited(
              widget.settingsRepository.setAiMaxSuggestedTags(snapped),
            );
          },
        ),
      ],
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }
}
