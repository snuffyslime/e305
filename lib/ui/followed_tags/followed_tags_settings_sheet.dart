import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/followed_tags/followed_tag.dart';
import '../../data/followed_tags/followed_tags_repository.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../tags/semantic_tag_search_sheet.dart';
import '../tags/tag_autocomplete.dart';
import '../tags/tag_colored_text_controller.dart';
import '../widgets/expressive_ui.dart';

/// Opens the Followed Tags settings & tag manager sheet/dialog.
Future<void> showFollowedTagsSettingsSheet({
  required BuildContext context,
  required SettingsRepository settingsRepository,
  required FollowedTagsRepository followedTagsRepository,
  TagAutocompleteService? tagAutocompleteService,
  Future<void> Function(int? intervalMinutes)? onBackgroundSyncIntervalChanged,
  Future<bool> Function()? onRequestNotificationPermission,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 580,
    maxDialogHeight: 760,
    bottomSheetHeightFactor: 0.94,
    builder: (_) => _FollowedTagsSettingsBody(
      settingsRepository: settingsRepository,
      followedTagsRepository: followedTagsRepository,
      tagAutocompleteService: tagAutocompleteService,
      onBackgroundSyncIntervalChanged: onBackgroundSyncIntervalChanged,
      onRequestNotificationPermission: onRequestNotificationPermission,
    ),
  );
}

class _FollowedTagsSettingsBody extends StatefulWidget {
  const _FollowedTagsSettingsBody({
    required this.settingsRepository,
    required this.followedTagsRepository,
    this.tagAutocompleteService,
    this.onBackgroundSyncIntervalChanged,
    this.onRequestNotificationPermission,
  });

  final SettingsRepository settingsRepository;
  final FollowedTagsRepository followedTagsRepository;
  final TagAutocompleteService? tagAutocompleteService;
  final Future<void> Function(int? intervalMinutes)?
  onBackgroundSyncIntervalChanged;
  final Future<bool> Function()? onRequestNotificationPermission;

  @override
  State<_FollowedTagsSettingsBody> createState() =>
      _FollowedTagsSettingsBodyState();
}

class _FollowedTagsSettingsBodyState extends State<_FollowedTagsSettingsBody> {
  late final TagColoredTextController _tagInputController;
  final _tagInputFocusNode = FocusNode();
  List<TagSuggestion> _suggestions = const [];
  Timer? _debounce;
  CancelToken? _autocompleteCancel;
  int _autocompleteGen = 0;
  bool _isMutatingTag = false;
  bool _isEditingTags = false;
  String? _statusMessage;
  bool _statusIsError = false;
  String _lastSyncedRepoText = '';

  static String _formatTagsForEditor(List<FollowedTag> tags) {
    return tags.map((t) => t.name).join('\n');
  }

  static Map<String, int> _extractKnownCategories(List<FollowedTag> tags) {
    final map = <String, int>{};
    for (final tag in tags) {
      if (!isCombinedFollowedTagRule(tag.name)) {
        map[tag.name.toLowerCase()] = tag.category;
      }
    }
    return map;
  }

  @override
  void initState() {
    super.initState();
    final initialTags = widget.followedTagsRepository.tags;
    final initialText = _formatTagsForEditor(initialTags);
    _lastSyncedRepoText = initialText;
    _tagInputController = TagColoredTextController(
      text: initialText,
      tagAutocompleteService: widget.tagAutocompleteService,
      accountProvider: () => widget.followedTagsRepository.activeAccount,
      initialKnownCategories: _extractKnownCategories(initialTags),
    );
    _tagInputFocusNode.addListener(_onFocusChanged);
    widget.followedTagsRepository.addListener(_onRepositoryChanged);
    unawaited(widget.followedTagsRepository.loadTags());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _autocompleteCancel?.cancel();
    _tagInputFocusNode.removeListener(_onFocusChanged);
    widget.followedTagsRepository.removeListener(_onRepositoryChanged);
    _tagInputController.dispose();
    _tagInputFocusNode.dispose();
    super.dispose();
  }

  void _onRepositoryChanged() {
    if (!mounted) return;
    final tags = widget.followedTagsRepository.tags;
    _tagInputController.registerKnownCategories(_extractKnownCategories(tags));
    final nextText = _formatTagsForEditor(tags);
    if (!_isEditingTags && nextText != _lastSyncedRepoText) {
      _lastSyncedRepoText = nextText;
      _tagInputController.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextText.length),
      );
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_tagInputFocusNode.hasFocus && !_isEditingTags) {
      _enterTagEditingMode();
    }
  }

  void _enterTagEditingMode() {
    if (_isEditingTags) return;
    setState(() {
      _isEditingTags = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isEditingTags) return;
      if (!_tagInputFocusNode.hasFocus) {
        _tagInputFocusNode.requestFocus();
      }
    });
  }

  void _cancelTagEditingMode() {
    _debounce?.cancel();
    _autocompleteCancel?.cancel();
    final syncedText = _formatTagsForEditor(widget.followedTagsRepository.tags);
    _lastSyncedRepoText = syncedText;
    _tagInputController.value = TextEditingValue(
      text: syncedText,
      selection: TextSelection.collapsed(offset: syncedText.length),
    );
    _tagInputFocusNode.unfocus();
    setState(() {
      _isEditingTags = false;
      _suggestions = const [];
    });
  }

  void _setStatus(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
  }

  void _onTagInputChanged(String value) {
    _debounce?.cancel();
    _autocompleteCancel?.cancel();

    final service = widget.tagAutocompleteService;
    final account = widget.followedTagsRepository.activeAccount;
    if (service == null || account == null) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = const []);
      return;
    }

    final token = extractCursorToken(
      value,
      _tagInputController.selection.baseOffset,
    );
    if (token == null ||
        token.cleanWord.isEmpty ||
        token.cleanWord.contains(':') ||
        (!service.isUsingLocalDatabase && token.cleanWord.length < 3)) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = const []);
      return;
    }

    final gen = ++_autocompleteGen;
    final delay = service.isUsingLocalDatabase
        ? const Duration(milliseconds: 40)
        : const Duration(milliseconds: 250);
    _debounce = Timer(delay, () async {
      final cancel = CancelToken();
      _autocompleteCancel = cancel;
      try {
        final results = await service.suggest(
          account: account,
          rawToken: token.cleanWord,
          limit: 6,
          cancelToken: cancel,
        );
        if (!mounted || cancel.isCancelled || gen != _autocompleteGen) return;
        if (results.isNotEmpty) {
          _tagInputController.registerKnownCategories({
            for (final item in results) item.name.toLowerCase(): item.category,
          });
        }
        setState(() => _suggestions = results);
      } catch (_) {
        if (!mounted || cancel.isCancelled || gen != _autocompleteGen) return;
        setState(() => _suggestions = const []);
      }
    });
  }

  Future<void> _saveFollowedTags() async {
    if (_isMutatingTag) return;

    setState(() {
      _isMutatingTag = true;
      _suggestions = const [];
    });

    final dbRepo = widget.tagAutocompleteService?.tagDatabaseRepository;
    final feedback = await widget.followedTagsRepository.replaceFollowedRules(
      _tagInputController.text,
      categoryResolver: (tagName) {
        final fromController = _tagInputController.resolveTagCategory(
          tagName,
          scheduleOnlineLookup: false,
        );
        if (fromController != null) return fromController;
        return dbRepo?.resolveLocalTag(tagName)?.category ?? 0;
      },
    );
    if (!mounted) return;

    final updatedTags = widget.followedTagsRepository.tags;
    _tagInputController.registerKnownCategories(
      _extractKnownCategories(updatedTags),
    );
    final updatedText = _formatTagsForEditor(updatedTags);

    setState(() {
      _isMutatingTag = false;
      if (feedback.succeeded) {
        _lastSyncedRepoText = updatedText;
        _tagInputController.value = TextEditingValue(
          text: updatedText,
          selection: TextSelection.collapsed(offset: updatedText.length),
        );
        _isEditingTags = false;
        _tagInputFocusNode.unfocus();
      }
    });
    _setStatus(feedback.message, isError: !feedback.succeeded);
  }

  Future<void> _openSemanticTagSearch() async {
    final service = widget.tagAutocompleteService;
    if (service == null || _isMutatingTag) return;
    final existing = parseFollowedTagLines(_tagInputController.text).toSet();
    final cursorToken = extractCursorToken(
      _tagInputController.text,
      _tagInputController.selection.baseOffset,
    );
    final selected = await showSemanticTagSearchSheet(
      context: context,
      tagAutocompleteService: service,
      account: widget.followedTagsRepository.activeAccount,
      initialQuery: cursorToken?.cleanWord ?? '',
      existingTags: existing,
      title: 'Find tags to follow',
      actionLabel: 'Follow tags',
    );
    if (!mounted || selected == null || selected.isEmpty) return;

    if (_isEditingTags) {
      final currentLines = parseFollowedTagLines(_tagInputController.text);
      final seen = currentLines.toSet();
      final nextLines = List<String>.from(currentLines);
      final catMap = <String, int>{};
      for (final rawTag in selected) {
        final clean = normalizeFollowedTagRule(rawTag);
        if (clean.isEmpty) continue;
        final resolved = service.tagDatabaseRepository?.resolveLocalTag(clean);
        if (resolved != null) {
          catMap[clean] = resolved.category;
        }
        if (seen.add(clean)) {
          nextLines.add(clean);
        }
      }
      _tagInputController.registerKnownCategories(catMap);
      final nextText = nextLines.join('\n');
      _tagInputController.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextText.length),
      );
      setState(() => _suggestions = const []);
      return;
    }

    setState(() {
      _isMutatingTag = true;
      _suggestions = const [];
    });
    var followedCount = 0;
    String? lastMessage;
    var hadError = false;
    for (final rawTag in selected) {
      final tagName = rawTag.trim();
      if (tagName.isEmpty) continue;
      final resolved = service.tagDatabaseRepository?.resolveLocalTag(tagName);
      final feedback = await widget.followedTagsRepository.followTag(
        tagName,
        category: resolved?.category ?? 0,
      );
      lastMessage = feedback.message;
      if (feedback.succeeded) {
        followedCount++;
      } else {
        hadError = true;
      }
    }
    if (!mounted) return;
    final updatedTags = widget.followedTagsRepository.tags;
    _tagInputController.registerKnownCategories(
      _extractKnownCategories(updatedTags),
    );
    final updatedText = _formatTagsForEditor(updatedTags);
    _lastSyncedRepoText = updatedText;
    _tagInputController.value = TextEditingValue(
      text: updatedText,
      selection: TextSelection.collapsed(offset: updatedText.length),
    );
    setState(() {
      _isMutatingTag = false;
    });
    if (selected.length == 1 && lastMessage != null) {
      _setStatus(lastMessage, isError: hadError);
    } else if (followedCount > 0) {
      _setStatus(
        hadError
            ? 'Followed $followedCount of ${selected.length} tags.'
            : 'Followed $followedCount tags.',
        isError: hadError,
      );
    } else if (lastMessage != null) {
      _setStatus(lastMessage, isError: true);
    }
  }

  Future<void> _selectInterval(int? minutes) async {
    if (minutes != null && minutes > 0) {
      final granted =
          await (widget.onRequestNotificationPermission?.call() ??
              Future<bool>.value(true));
      if (!granted) {
        _setStatus(
          'Background sync enabled, but notifications are disabled in system settings.',
          isError: true,
        );
      }
    }
    await widget.settingsRepository.setFollowedTagsSyncIntervalMinutes(minutes);
    await widget.onBackgroundSyncIntervalChanged?.call(minutes);
  }

  Future<void> _openCustomIntervalDialog(int? currentMinutes) async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (_) =>
          _CustomSyncIntervalDialog(initialMinutes: currentMinutes ?? 90),
    );
    if (chosen != null && mounted) {
      await _selectInterval(chosen);
    }
  }

  Widget _buildExpandedTagEditor({
    required ThemeData theme,
    required ColorScheme colors,
    required FollowedTagsRepository repo,
  }) {
    final draftCount = parseFollowedTagLines(_tagInputController.text).length;

    return Column(
      key: const ValueKey('followed_tags_expanded_editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveHeaderBar(
          icon: Icons.edit_note_rounded,
          title: 'Followed tags ($draftCount)',
          subtitle: repo.isUsingServerSync
              ? 'Server sync · one rule per line ("fox paws" = both)'
              : 'Local · one rule per line ("fox paws" = both)',
          leading: IconButton(
            key: const ValueKey('followed_editor_cancel_button'),
            tooltip: 'Back',
            onPressed: _isMutatingTag ? null : _cancelTagEditingMode,
            icon: const Icon(Icons.arrow_back),
          ),
        ),
        const Divider(height: 1),
        if (repo.isUsingServerSync)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: ExpressiveBannerCard(
              key: const ValueKey('followed_server_limits_info'),
              icon: repo.isAtSavedSearchLimit
                  ? Icons.warning_amber_rounded
                  : Icons.cloud_done_outlined,
              tone: repo.isAtSavedSearchLimit
                  ? ExpressiveBannerTone.error
                  : ExpressiveBannerTone.info,
              message: repo.isAtSavedSearchLimit
                  ? 'Official subscriptions (${repo.officialServerTagCount}/${FollowedTagsRepository.serverTagLimit}) and Saved Searches (${repo.totalSavedSearchCount}/${FollowedTagsRepository.serverSavedSearchLimit}) are full. Switch to Local mode for unlimited tags.'
                  : 'Official API stores up to ${FollowedTagsRepository.serverTagLimit} single tags; combined rules (like "fox paws") and overflow tags sync via Saved Searches (max ${FollowedTagsRepository.serverSavedSearchLimit}).',
            ),
          ),
        if (_statusMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              _statusMessage!,
              key: const ValueKey('followed_status_message'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: _statusIsError ? colors.error : colors.primary,
              ),
            ),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              key: const ValueKey('followed_tag_add_input'),
              controller: _tagInputController,
              focusNode: _tagInputFocusNode,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              onChanged: (value) {
                _onTagInputChanged(value);
                setState(() {});
              },
              decoration: const InputDecoration(
                hintText: 'One rule per line (e.g.\nfox paws\nartist_name)',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
                contentPadding: EdgeInsets.all(16),
              ),
            ),
          ),
        ),
        if (_suggestions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TagSuggestionsPanel(
              maxHeight: 150,
              suggestions: _suggestions,
              onSelected: (name) {
                final match = _suggestions
                    .where((s) => s.name == name)
                    .firstOrNull;
                if (match != null) {
                  _tagInputController.registerKnownCategories({
                    match.name.toLowerCase(): match.category,
                  });
                }
                _tagInputController.value = replaceCursorToken(
                  _tagInputController.value,
                  name,
                );
                setState(() => _suggestions = const []);
              },
            ),
          ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.tagAutocompleteService != null &&
                    widget.settingsRepository.settings
                        .isSemanticSearchButtonVisible)
                  OutlinedButton.icon(
                    key: const ValueKey('followed_tag_semantic_search_button'),
                    onPressed: _isMutatingTag ? null : _openSemanticTagSearch,
                    icon: const Icon(Icons.manage_search_rounded, size: 18),
                    label: const Text('Find tags'),
                  )
                else
                  const SizedBox.shrink(),
                FilledButton(
                  key: const ValueKey('followed_tag_add_button'),
                  onPressed: _isMutatingTag ? null : _saveFollowedTags,
                  child: _isMutatingTag
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Save'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          widget.settingsRepository,
          widget.followedTagsRepository,
        ]),
        builder: (context, _) {
          final settings = widget.settingsRepository.settings;
          final repo = widget.followedTagsRepository;
          final tags = repo.tags;
          final interval = settings.followedTagsSyncIntervalMinutes;
          final isCustomInterval =
              interval != null &&
              !AppSettings.followedTagsSyncIntervalPresets.contains(interval);
          final syncProgress = repo.syncProgress;

          if (_isEditingTags) {
            return _buildExpandedTagEditor(
              theme: theme,
              colors: colors,
              repo: repo,
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExpressiveHeaderBar(
                icon: Icons.bookmarks_outlined,
                title: 'Followed Tags',
                trailing: [
                  IconButton(
                    key: const ValueKey('followed_settings_close_button'),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. Background sync schedule (top)
                      const AppSectionHeader(title: 'Background sync'),
                      const SizedBox(height: 4),
                      Text(
                        'Checks for new posts in the background and sends a notification listing which artists posted and how many times (Android minimum: 15 min).',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            key: const ValueKey('followed_sync_off'),
                            label: const Text('Off'),
                            selected: interval == null,
                            onSelected: (_) => _selectInterval(null),
                          ),
                          for (final preset
                              in AppSettings.followedTagsSyncIntervalPresets)
                            ChoiceChip(
                              key: ValueKey('followed_sync_$preset'),
                              label: Text(formatSyncIntervalLabel(preset)),
                              selected: interval == preset,
                              onSelected: (_) => _selectInterval(preset),
                            ),
                          ChoiceChip(
                            key: const ValueKey('followed_sync_custom'),
                            label: Text(
                              isCustomInterval
                                  ? 'Custom (${formatSyncIntervalLabel(interval)})'
                                  : 'Custom…',
                            ),
                            selected: isCustomInterval,
                            onSelected: (_) =>
                                _openCustomIntervalDialog(interval),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Flexible(
                            child: OutlinedButton.icon(
                              key: const ValueKey('followed_sync_now_button'),
                              onPressed: syncProgress.isSyncing
                                  ? repo.cancelSync
                                  : () async {
                                      final res = await repo.syncNewPosts();
                                      if (!mounted) return;
                                      if (res.cancelled) {
                                        _setStatus('Sync cancelled.');
                                      } else if (res.errorMessage != null) {
                                        _setStatus(
                                          res.errorMessage!,
                                          isError: true,
                                        );
                                      } else if (res.newPostCount > 0) {
                                        _setStatus(
                                          'Found ${res.newPostCount} new: ${res.formatArtistSummary()}',
                                        );
                                      } else {
                                        _setStatus(
                                          'Up to date — no new posts.',
                                        );
                                      }
                                    },
                              icon: syncProgress.isSyncing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.sync),
                              label: Text(
                                syncProgress.isSyncing
                                    ? '${syncProgress.statusLabel} (Cancel)'
                                    : 'Sync now',
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (syncProgress.isSyncing) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: syncProgress.fraction),
                      ],
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 12),

                      // 2. Combined Sync mode & Followed tags editor section
                      const AppSectionHeader(
                        title: 'Sync mode & add followed tags',
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Server sync uses e621\'s official Tag Subscriptions (up to ${FollowedTagsRepository.serverTagLimit} single tags of any category — shown by e621 as "subscriptions" in Saved Searches). Combined rules (like "fox paws") and tags beyond ${FollowedTagsRepository.serverTagLimit} automatically overflow into Saved Searches (max ${FollowedTagsRepository.serverSavedSearchLimit} saved searches, split into ${FollowedTagsRepository.serverSavedSearchOverflowChunkSize}-tag chunks). Switch to Local mode for unlimited tags with no server caps.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            key: const ValueKey('followed_mode_server'),
                            label: const Text('Server sync'),
                            selected:
                                settings.followedTagsSyncMode ==
                                FollowedTagsSyncMode.server,
                            onSelected: (_) => widget.settingsRepository
                                .setFollowedTagsSyncMode(
                                  FollowedTagsSyncMode.server,
                                ),
                          ),
                          ChoiceChip(
                            key: const ValueKey('followed_mode_local'),
                            label: const Text('Local (unlimited)'),
                            selected:
                                settings.followedTagsSyncMode ==
                                FollowedTagsSyncMode.local,
                            onSelected: (_) => widget.settingsRepository
                                .setFollowedTagsSyncMode(
                                  FollowedTagsSyncMode.local,
                                ),
                          ),
                        ],
                      ),
                      if (repo.isForcedLocalBecauseAnonymous) ...[
                        const SizedBox(height: 12),
                        const ExpressiveBannerCard(
                          key: ValueKey('followed_anonymous_banner'),
                          icon: Icons.info_outline,
                          tone: ExpressiveBannerTone.secondary,
                          message:
                              'You are browsing anonymously, so Local mode is active. Sign in to sync subscriptions with the server.',
                        ),
                      ],
                      if (repo.isUsingServerSync) ...[
                        const SizedBox(height: 12),
                        ExpressiveBannerCard(
                          key: const ValueKey('followed_server_limit_banner'),
                          icon: repo.isAtSavedSearchLimit
                              ? Icons.error_outline_rounded
                              : (repo.isNearServerLimit ||
                                        repo.isNearSavedSearchLimit)
                              ? Icons.warning_amber_rounded
                              : Icons.cloud_done_outlined,
                          tone: repo.isAtSavedSearchLimit
                              ? ExpressiveBannerTone.error
                              : (repo.isNearServerLimit ||
                                        repo.isNearSavedSearchLimit)
                              ? ExpressiveBannerTone.warning
                              : ExpressiveBannerTone.info,
                          message: repo.isAtSavedSearchLimit
                              ? 'Official subscriptions (${repo.officialServerTagCount} / ${FollowedTagsRepository.serverTagLimit}) and Saved Searches (${repo.totalSavedSearchCount} / ${FollowedTagsRepository.serverSavedSearchLimit}) are full. Switch to Local mode completely for unlimited followed tags.'
                              : repo.isAtServerLimit
                              ? 'Official tag subscriptions full (${repo.officialServerTagCount} / ${FollowedTagsRepository.serverTagLimit} tags limit). Extra tags & combined rules overflow into Saved Searches (${repo.totalSavedSearchCount} / ${FollowedTagsRepository.serverSavedSearchLimit} used).'
                              : 'Official API: ${repo.officialServerTagCount} / ${FollowedTagsRepository.serverTagLimit} tags limit · Saved Searches: ${repo.totalSavedSearchCount} / ${FollowedTagsRepository.serverSavedSearchLimit} used${repo.savedSearchBackedTagCount > 0 ? ' (${repo.savedSearchBackedTagCount} overflow/combined rules)' : ''}.',
                        ),
                      ] else if (repo.isLargeLocalList) ...[
                        const SizedBox(height: 12),
                        ExpressiveBannerCard(
                          key: const ValueKey('followed_local_limit_banner'),
                          icon: Icons.warning_amber_rounded,
                          tone: ExpressiveBannerTone.warning,
                          message:
                              'Local list has ${tags.length} tags. Syncing very large local lists takes multiple batched requests due to e621\'s rate limit.',
                        ),
                      ],
                      if (repo.activeAccount?.isAnonymous == false) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const ValueKey('followed_copy_mode_button'),
                            onPressed: _isMutatingTag
                                ? null
                                : () async {
                                    setState(() => _isMutatingTag = true);
                                    final res = repo.isUsingServerSync
                                        ? await repo.copyLocalTagsToServer()
                                        : await repo.copyServerTagsToLocal();
                                    if (!mounted) return;
                                    setState(() => _isMutatingTag = false);
                                    _setStatus(
                                      res.message,
                                      isError: !res.succeeded,
                                    );
                                  },
                            icon: const Icon(Icons.sync_alt, size: 18),
                            label: Text(
                              repo.isUsingServerSync
                                  ? 'Upload local tags to server'
                                  : 'Import server tags to local',
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      AppSectionHeader(
                        title: 'Followed tags (${tags.length})',
                        accentColor: colors.onSurfaceVariant,
                        trailing: TextButton.icon(
                          key: const ValueKey('followed_tags_edit_all_button'),
                          onPressed: _isMutatingTag
                              ? null
                              : _enterTagEditingMode,
                          icon: const Icon(Icons.open_in_full_rounded, size: 18),
                          label: Text(
                            tags.length > 6 ? 'View & edit all' : 'Expand',
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (repo.isLoadingTags && tags.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else ...[
                        TextField(
                          key: const ValueKey('followed_tag_add_input'),
                          controller: _tagInputController,
                          focusNode: _tagInputFocusNode,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          minLines: 4,
                          maxLines: 6,
                          onTap: _enterTagEditingMode,
                          onChanged: _onTagInputChanged,
                          decoration: InputDecoration(
                            hintText:
                                'No followed tags yet. Tap to add one rule per line (e.g.\nfox paws\nartist_name)',
                            helperText: tags.length > 6
                                ? 'Showing preview of ${tags.length} followed tags — tap the box to view & edit all of them.'
                                : 'One rule per line. Tap the box to view & edit all followed tags. Separate tags with spaces on one line (like "fox paws") to match posts with all of them.',
                            helperMaxLines: 3,
                            border: const OutlineInputBorder(),
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (widget.tagAutocompleteService != null &&
                            settings.isSemanticSearchButtonVisible)
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'followed_tag_semantic_search_button',
                                  ),
                                  onPressed: _isMutatingTag
                                      ? null
                                      : _openSemanticTagSearch,
                                  icon: const Icon(
                                    Icons.manage_search_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Find tags'),
                                ),
                                FilledButton(
                                  key: const ValueKey('followed_tag_add_button'),
                                  onPressed: _isMutatingTag
                                      ? null
                                      : _saveFollowedTags,
                                  child: const Text('Save'),
                                ),
                              ],
                            ),
                          )
                        else
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton(
                              key: const ValueKey('followed_tag_add_button'),
                              onPressed: _isMutatingTag
                                  ? null
                                  : _saveFollowedTags,
                              child: const Text('Save'),
                            ),
                          ),
                      ],
                      if (repo.tagsError != null && tags.isEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          repo.tagsError!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ],
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _statusMessage!,
                          key: const ValueKey('followed_status_message'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _statusIsError
                                ? colors.error
                                : colors.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CustomSyncIntervalDialog extends StatefulWidget {
  const _CustomSyncIntervalDialog({required this.initialMinutes});

  final int initialMinutes;

  @override
  State<_CustomSyncIntervalDialog> createState() =>
      _CustomSyncIntervalDialogState();
}

class _CustomSyncIntervalDialogState extends State<_CustomSyncIntervalDialog> {
  late final TextEditingController _controller;
  bool _useHours = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    if (widget.initialMinutes >= 120 && widget.initialMinutes % 60 == 0) {
      _useHours = true;
      _controller = TextEditingController(
        text: '${widget.initialMinutes ~/ 60}',
      );
    } else {
      _controller = TextEditingController(text: '${widget.initialMinutes}');
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed <= 0) {
      setState(() => _errorText = 'Enter a positive whole number.');
      return;
    }
    final minutes = _useHours ? parsed * 60 : parsed;
    if (minutes < AppSettings.minFollowedTagsSyncIntervalMinutes ||
        minutes > AppSettings.maxFollowedTagsSyncIntervalMinutes) {
      setState(() {
        _errorText =
            'Interval must be between ${AppSettings.minFollowedTagsSyncIntervalMinutes} minutes and 30 days.';
      });
      return;
    }
    Navigator.of(context).pop(minutes);
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.timer_outlined,
      title: 'Custom sync interval',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Minutes'),
                selected: !_useHours,
                onSelected: (_) => setState(() => _useHours = false),
              ),
              ChoiceChip(
                label: const Text('Hours'),
                selected: _useHours,
                onSelected: (_) => setState(() => _useHours = true),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom_sync_interval_input'),
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: _useHours
                  ? 'Every N hours (1–720)'
                  : 'Every N minutes (min 15)',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('custom_sync_interval_save'),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
