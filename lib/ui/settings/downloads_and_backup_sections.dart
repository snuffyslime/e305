import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/api/e621_api_client.dart';
import '../../data/backup/backup_service.dart';
import '../../data/posts/download_filename_template.dart';
import '../../data/posts/download_metadata_updater.dart';
import '../../data/security/network_security.dart';
import '../../data/settings/app_settings.dart';
import '../../data/storage/app_storage_service.dart';
import '../widgets/expressive_ui.dart';

/// Downloads configuration section for [showSettingsSheet]:
/// - Customizable download folder (Android SAF picker or custom path)
/// - Customizable filename template with every available post option
/// - One-tap updater to refresh tags, favorites, score, etc. and rename files
class DownloadsSettingsSection extends StatefulWidget {
  const DownloadsSettingsSection({
    super.key,
    required this.settingsRepository,
    required this.storageService,
    this.downloadMetadataUpdater,
  });

  final SettingsRepository settingsRepository;
  final AppStorageService storageService;
  final DownloadMetadataUpdater? downloadMetadataUpdater;

  @override
  State<DownloadsSettingsSection> createState() =>
      _DownloadsSettingsSectionState();
}

class _DownloadsSettingsSectionState extends State<DownloadsSettingsSection> {
  bool _isUpdatingMetadata = false;
  DownloadMetadataUpdateProgress? _updateProgress;
  CancelToken? _updateCancelToken;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void dispose() {
    _updateCancelToken?.cancel('Settings closed');
    super.dispose();
  }

  Future<void> _chooseDownloadDirectory() async {
    try {
      if (widget.storageService.supportsNativeDirectoryPicker) {
        final picked = await widget.storageService.pickDirectory();
        if (picked != null) {
          await widget.settingsRepository.setDownloadDirectory(
            picked.location,
            label: picked.label,
          );
          if (mounted) {
            setState(() {
              _statusMessage = 'Download folder set to ${picked.label}.';
              _statusIsError = false;
            });
          }
        }
        return;
      }

      final current = widget.settingsRepository.settings.downloadDirectory;
      final entered = await _showDirectoryPathDialog(
        context: context,
        title: 'Custom download folder',
        hintText: '/path/to/downloads/e305',
        initialValue: current ?? '',
      );
      if (entered != null) {
        final trimmed = entered.trim();
        await widget.settingsRepository.setDownloadDirectory(
          trimmed.isEmpty ? null : trimmed,
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _statusMessage = NetworkSecurity.sanitizeErrorMessage(error);
          _statusIsError = true;
        });
      }
    }
  }

  Future<void> _openTemplateEditor() async {
    final current = widget.settingsRepository.settings.downloadFilenameTemplate;
    final updated = await showDialog<String>(
      context: context,
      builder: (_) => _DownloadFilenameTemplateDialog(initialTemplate: current),
    );
    if (updated != null) {
      await widget.settingsRepository.setDownloadFilenameTemplate(updated);
    }
  }

  Future<void> _runMetadataUpdate() async {
    final updater = widget.downloadMetadataUpdater;
    if (updater == null || _isUpdatingMetadata) return;

    final token = CancelToken();
    setState(() {
      _isUpdatingMetadata = true;
      _updateCancelToken = token;
      _updateProgress = const DownloadMetadataUpdateProgress(
        processed: 0,
        total: 0,
        statusLabel: 'Starting update…',
      );
      _statusMessage = null;
      _statusIsError = false;
    });

    try {
      final result = await updater.updateDownloadedFilenames(
        cancelToken: token,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _updateProgress = progress);
        },
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = result.buildSummaryMessage();
        _statusIsError = result.failed > 0 && result.renamed == 0;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = error.message;
        _statusIsError = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not update filenames: $error';
        _statusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isUpdatingMetadata = false;
          _updateProgress = null;
          _updateCancelToken = null;
        });
      }
    }
  }

  void _cancelMetadataUpdate() {
    _updateCancelToken?.cancel('Cancelled by user');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final settings = widget.settingsRepository.settings;
    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final defaultDownloadLabel = isMobile
        ? 'Default (Photos / e305 album)'
        : 'Default (Downloads / e305)';
    final folderDescription = widget.storageService.describeDirectory(
      settings.downloadDirectory,
      label: settings.downloadDirectoryLabel,
      defaultDescription: defaultDownloadLabel,
    );
    final hasCustomFolder =
        settings.downloadDirectory != null &&
        settings.downloadDirectory!.isNotEmpty;
    final previewName = sampleDownloadFilenamePreview(
      settings.downloadFilenameTemplate,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Download folder', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        Text(
          folderDescription,
          key: const ValueKey('download_directory_value'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('download_directory_choose_button'),
              onPressed: _chooseDownloadDirectory,
              icon: const Icon(Icons.folder_open_outlined, size: 18),
              label: const Text('Choose folder'),
            ),
            if (hasCustomFolder)
              TextButton(
                key: const ValueKey('download_directory_reset_button'),
                onPressed: () =>
                    widget.settingsRepository.setDownloadDirectory(null),
                child: const Text('Use default'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Filename format', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        Text(
          settings.downloadFilenameTemplate,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Preview: $previewName',
          key: const ValueKey('download_filename_preview_inline'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('download_filename_template_tile'),
            onPressed: _openTemplateEditor,
            icon: const Icon(Icons.drive_file_rename_outline_rounded, size: 18),
            label: const Text('Edit filename format'),
          ),
        ),
        if (widget.downloadMetadataUpdater != null) ...[
          const SizedBox(height: 16),
          Text(
            'Refresh tags, favorites & score in filenames',
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Fetches latest tags, artists, favorite counts, and scores for downloaded files and renames them to match your filename format.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (_isUpdatingMetadata) ...[
            LinearProgressIndicator(
              value: _updateProgress?.fraction,
              minHeight: 4,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _updateProgress?.statusLabel ?? 'Updating filenames…',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('update_download_names_cancel_button'),
                  onPressed: _cancelMetadataUpdate,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ] else
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('update_download_names_button'),
                onPressed: _runMetadataUpdate,
                icon: const Icon(Icons.sync_rounded, size: 18),
                label: const Text('Update downloaded filenames'),
              ),
            ),
        ],
        if (_statusMessage != null) ...[
          const SizedBox(height: 12),
          ExpressiveBannerCard(
            key: const ValueKey('download_settings_status_banner'),
            message: _statusMessage!,
            tone: _statusIsError
                ? ExpressiveBannerTone.error
                : ExpressiveBannerTone.secondary,
            icon: _statusIsError
                ? Icons.error_outline
                : Icons.check_circle_outline,
          ),
        ],
      ],
    );
  }
}

/// Backup & Restore section for [showSettingsSheet]:
/// - Single fixed backup file (`e305_backup.json`)
/// - Customizable backup folder
/// - Include API keys toggle (off by default) with prominent security warning
/// - Back up now & Restore backup actions
class BackupSettingsSection extends StatefulWidget {
  const BackupSettingsSection({
    super.key,
    required this.settingsRepository,
    required this.storageService,
    required this.backupService,
    this.onBackupRestored,
  });

  final SettingsRepository settingsRepository;
  final AppStorageService storageService;
  final BackupService backupService;
  final VoidCallback? onBackupRestored;

  @override
  State<BackupSettingsSection> createState() => _BackupSettingsSectionState();
}

class _BackupSettingsSectionState extends State<BackupSettingsSection> {
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  Future<void> _chooseBackupDirectory() async {
    try {
      if (widget.storageService.supportsNativeDirectoryPicker) {
        final picked = await widget.storageService.pickDirectory();
        if (picked != null) {
          await widget.settingsRepository.setBackupDirectory(
            picked.location,
            label: picked.label,
          );
          if (mounted) {
            setState(() {
              _statusMessage = 'Backup folder set to ${picked.label}.';
              _statusIsError = false;
            });
          }
        }
        return;
      }

      final current = widget.settingsRepository.settings.backupDirectory;
      final entered = await _showDirectoryPathDialog(
        context: context,
        title: 'Custom backup folder',
        hintText: '/path/to/backup/folder',
        initialValue: current ?? '',
      );
      if (entered != null) {
        final trimmed = entered.trim();
        await widget.settingsRepository.setBackupDirectory(
          trimmed.isEmpty ? null : trimmed,
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _statusMessage = NetworkSecurity.sanitizeErrorMessage(error);
          _statusIsError = true;
        });
      }
    }
  }

  Future<void> _createBackup() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final result = await widget.backupService.createBackup();
      if (!mounted) return;
      final keyNote = result.includedApiKeys
          ? 'API keys included'
          : 'API keys excluded';
      final tagsSummary = result.isServerFollowedSync
          ? '${result.followedTagsCount} local / ${result.serverFollowedTagsCount} server followed tags'
          : '${result.followedTagsCount} followed tags';
      setState(() {
        _statusMessage =
            'Saved ${result.fileName} (${result.accountCount} account${result.accountCount == 1 ? '' : 's'}, ${result.historyCount} history, $tagsSummary; $keyNote).';
        _statusIsError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Backup failed: ${NetworkSecurity.sanitizeErrorMessage(error)}';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndRestoreBackup() async {
    if (_busy) return;
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Restore backup?',
      message:
          'Restoring from ${BackupService.backupFileName} will replace your current settings, accounts, viewed history, and local followed tags.',
      confirmLabel: 'Restore',
      icon: Icons.restore_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('backup_restore_confirm_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final result = await widget.backupService.restoreBackup();
      widget.onBackupRestored?.call();
      if (!mounted) return;
      setState(() {
        _statusMessage = result.buildSummaryMessage();
        _statusIsError = false;
      });
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = error.message;
        _statusIsError = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Restore failed: ${NetworkSecurity.sanitizeErrorMessage(error)}';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final settings = widget.settingsRepository.settings;
    final folderDescription = widget.storageService.describeDirectory(
      settings.backupDirectory,
      label: settings.backupDirectoryLabel,
      defaultDescription: 'Default app folder',
    );
    final hasCustomFolder =
        settings.backupDirectory != null &&
        settings.backupDirectory!.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Backup folder', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        Text(
          '$folderDescription / ${BackupService.backupFileName}',
          key: const ValueKey('backup_directory_value'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('backup_directory_choose_button'),
              onPressed: _busy ? null : _chooseBackupDirectory,
              icon: const Icon(Icons.folder_open_outlined, size: 18),
              label: const Text('Choose folder'),
            ),
            if (hasCustomFolder)
              TextButton(
                key: const ValueKey('backup_directory_reset_button'),
                onPressed: _busy
                    ? null
                    : () => widget.settingsRepository.setBackupDirectory(null),
                child: const Text('Use default'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey('backup_include_api_keys_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Include API keys in backup'),
          subtitle: const Text(
            'Off by default. When off, accounts are backed up without API keys.',
          ),
          value: settings.includeApiKeysInBackup,
          onChanged: _busy
              ? null
              : widget.settingsRepository.setIncludeApiKeysInBackup,
        ),
        ExpressiveBannerCard(
          key: const ValueKey('backup_api_key_warning'),
          icon: Icons.warning_amber_rounded,
          tone: settings.includeApiKeysInBackup
              ? ExpressiveBannerTone.error
              : ExpressiveBannerTone.warning,
          message: settings.includeApiKeysInBackup
              ? 'Warning: Your API keys will be saved in plain text inside ${BackupService.backupFileName}. Keep this file private and never share it.'
              : 'Security notice: Enabling API key backup stores your credentials in plain text inside ${BackupService.backupFileName}. Anyone with that file can access your account.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              key: const ValueKey('backup_create_button'),
              onPressed: _busy ? null : _createBackup,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.backup_outlined, size: 18),
              label: const Text('Back up now'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('backup_restore_button'),
              onPressed: _busy ? null : _confirmAndRestoreBackup,
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: const Text('Restore backup'),
            ),
          ],
        ),
        if (_statusMessage != null) ...[
          const SizedBox(height: 12),
          ExpressiveBannerCard(
            key: const ValueKey('backup_status_banner'),
            message: _statusMessage!,
            tone: _statusIsError
                ? ExpressiveBannerTone.error
                : ExpressiveBannerTone.secondary,
            icon: _statusIsError
                ? Icons.error_outline
                : Icons.check_circle_outline,
          ),
        ],
      ],
    );
  }
}

Future<String?> _showDirectoryPathDialog({
  required BuildContext context,
  required String title,
  required String hintText,
  required String initialValue,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _DirectoryPathDialog(
      title: title,
      hintText: hintText,
      initialValue: initialValue,
    ),
  );
}

class _DirectoryPathDialog extends StatefulWidget {
  const _DirectoryPathDialog({
    required this.title,
    required this.hintText,
    required this.initialValue,
  });

  final String title;
  final String hintText;
  final String initialValue;

  @override
  State<_DirectoryPathDialog> createState() => _DirectoryPathDialogState();
}

class _DirectoryPathDialogState extends State<_DirectoryPathDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.folder_open_outlined,
      title: widget.title,
      content: TextField(
        key: const ValueKey('custom_directory_path_input'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: 'Folder path',
          hintText: widget.hintText,
          helperText: 'Leave empty to use the default folder.',
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('custom_directory_path_save'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _DownloadFilenameTemplateDialog extends StatefulWidget {
  const _DownloadFilenameTemplateDialog({required this.initialTemplate});

  final String initialTemplate;

  @override
  State<_DownloadFilenameTemplateDialog> createState() =>
      _DownloadFilenameTemplateDialogState();
}

class _DownloadFilenameTemplateDialogState
    extends State<_DownloadFilenameTemplateDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTemplate);
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  void _insertToken(String placeholder) {
    final text = _controller.text;
    final selection = _controller.selection;
    final start = selection.isValid && selection.start >= 0
        ? selection.start
        : text.length;
    final end = selection.isValid && selection.end >= 0
        ? selection.end
        : text.length;

    final needsSeparator =
        start > 0 &&
        !RegExp(r'[\s_\-./]$').hasMatch(text.substring(0, start)) &&
        !placeholder.startsWith('.');
    final insertion = needsSeparator ? '-$placeholder' : placeholder;
    final nextText = text.replaceRange(start, end, insertion);
    final nextOffset = start + insertion.length;
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preview = sampleDownloadFilenamePreview(_controller.text);

    return ExpressiveDialog(
      icon: Icons.drive_file_rename_outline_rounded,
      title: 'Download filename format',
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('download_filename_template_input'),
              controller: _controller,
              decoration: const InputDecoration(
                labelText: 'Template',
                hintText: '{artist}/e305_{artist}_{id}',
                helperText:
                    'Supports {token} or <token>. Use / to create subfolders (e.g. {artist}/e305_{artist}_{id}). File extension is added automatically.',
                helperMaxLines: 3,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Live preview',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      preview,
                      key: const ValueKey(
                        'download_filename_template_preview',
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Presets', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in downloadFilenamePresets)
                  ChoiceChip(
                    key: ValueKey('filename_preset_${preset.label}'),
                    label: Text(preset.label),
                    selected: _controller.text.trim() == preset.template,
                    onSelected: (_) {
                      _controller.text = preset.template;
                      _controller.selection = TextSelection.collapsed(
                        offset: preset.template.length,
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Tap any option to insert',
              style: theme.textTheme.labelLarge,
            ),
            for (final group in DownloadTokenGroup.values) ...[
              const SizedBox(height: 12),
              Text(
                group.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final token in allDownloadNameTokens.where(
                    (t) => t.group == group,
                  ))
                    Tooltip(
                      message: token.description,
                      child: ActionChip(
                        key: ValueKey('filename_token_${token.key}'),
                        label: Text(token.placeholder),
                        onPressed: () => _insertToken(token.placeholder),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('download_filename_template_reset'),
          onPressed: () {
            _controller.text = defaultDownloadFilenameTemplate;
          },
          child: const Text('Reset'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('download_filename_template_save'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
