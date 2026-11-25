import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/ai_tagger/ai_tagger_models.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../../data/tags/tag_database_repository.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import '../ai_tagger/ai_tag_suggestions_sheet.dart';
import '../tags/semantic_tag_search_sheet.dart';
import '../tags/tag_autocomplete.dart';
import '../tags/tag_colored_text_controller.dart';
import '../tags/tag_preview_and_related_sheets.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/expressive_ui.dart';

/// Opens the Full Post Editor (adaptive dialog on wide screens, fullscreen
/// modal on phones).
///
/// [onSave] returns `null` when the edit succeeds, or a user-facing error
/// message when it fails (in which case the editor stays open and keeps the
/// user's draft intact).
Future<bool?> showPostEditorSheet({
  required BuildContext context,
  required PostDetail detail,
  required SiteAccount account,
  required UserPermissions permissions,
  required TagAutocompleteService autocompleteService,
  required Future<String?> Function(PostUpdateRequest request) onSave,
  E621ApiClient? apiClient,
  AiTaggerService? aiTaggerService,
  SettingsRepository? settingsRepository,
  TagDatabaseRepository? tagDatabaseRepository,
  Duration autocompleteDebounce = const Duration(milliseconds: 180),
  VoidCallback? onOpenNotesManager,
  int? notesCount,
  VoidCallback? onOpenVersions,
  VoidCallback? onOpenReplacements,
  VoidCallback? onAddToPool,
  VoidCallback? onFlagPost,
}) {
  final width = MediaQuery.sizeOf(context).width;
  if (width >= 600) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: amoledHairlineBorderSide(dialogContext),
        ),
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700, maxHeight: 780),
          child: _PostEditorBody(
            detail: detail,
            account: account,
            permissions: permissions,
            autocompleteService: autocompleteService,
            apiClient: apiClient,
            aiTaggerService: aiTaggerService,
            settingsRepository: settingsRepository,
            tagDatabaseRepository: tagDatabaseRepository,
            autocompleteDebounce: autocompleteDebounce,
            onSave: onSave,
            onOpenNotesManager: onOpenNotesManager,
            notesCount: notesCount,
            onOpenVersions: onOpenVersions,
            onOpenReplacements: onOpenReplacements,
            onAddToPool: onAddToPool,
            onFlagPost: onFlagPost,
          ),
        ),
      ),
    );
  }

  return Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      fullscreenDialog: true,
      builder: (_) => _PostEditorBody(
        detail: detail,
        account: account,
        permissions: permissions,
        autocompleteService: autocompleteService,
        apiClient: apiClient,
        aiTaggerService: aiTaggerService,
        settingsRepository: settingsRepository,
        tagDatabaseRepository: tagDatabaseRepository,
        autocompleteDebounce: autocompleteDebounce,
        onSave: onSave,
        onOpenNotesManager: onOpenNotesManager,
        notesCount: notesCount,
        onOpenVersions: onOpenVersions,
        onOpenReplacements: onOpenReplacements,
        onAddToPool: onAddToPool,
        onFlagPost: onFlagPost,
      ),
    ),
  );
}

class _PostEditorBody extends StatefulWidget {
  const _PostEditorBody({
    required this.detail,
    required this.account,
    required this.permissions,
    required this.autocompleteService,
    this.apiClient,
    this.aiTaggerService,
    this.settingsRepository,
    this.tagDatabaseRepository,
    required this.autocompleteDebounce,
    required this.onSave,
    this.onOpenNotesManager,
    this.notesCount,
    this.onOpenVersions,
    this.onOpenReplacements,
    this.onAddToPool,
    this.onFlagPost,
  });

  final PostDetail detail;
  final SiteAccount account;
  final UserPermissions permissions;
  final TagAutocompleteService autocompleteService;
  final E621ApiClient? apiClient;
  final AiTaggerService? aiTaggerService;
  final SettingsRepository? settingsRepository;
  final TagDatabaseRepository? tagDatabaseRepository;
  final Duration autocompleteDebounce;
  final Future<String?> Function(PostUpdateRequest request) onSave;
  final VoidCallback? onOpenNotesManager;
  final int? notesCount;
  final VoidCallback? onOpenVersions;
  final VoidCallback? onOpenReplacements;
  final VoidCallback? onAddToPool;
  final VoidCallback? onFlagPost;

  @override
  State<_PostEditorBody> createState() => _PostEditorBodyState();
}

class _PostEditorBodyState extends State<_PostEditorBody> {
  late final TextEditingController _tagsController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _sourcesController;
  late final TextEditingController _parentIdController;
  late final TextEditingController _reasonController;
  late final TextEditingController _lockedTagsController;
  late final TextEditingController _bgColorController;

  late final String _initialTagsNormalized;
  late final String _initialSources;
  late final String _initialLockedTagsNormalized;
  late final String _initialBgColor;

  late String _rating;
  late bool _isRatingLocked;
  late bool _isNoteLocked;
  late bool _isStatusLocked;
  late bool _isCommentLocked;
  late bool _isCommentDisabled;
  late bool _hideFromAnonymous;
  late bool _hideFromSearchEngines;
  late bool _hideFavoritesList;

  final FocusNode _tagsFocus = FocusNode();
  final FocusNode _lockedTagsFocus = FocusNode();

  List<TagSuggestion> _tagSuggestions = const [];
  List<TagSuggestion> _lockedTagSuggestions = const [];
  Timer? _tagDebounce;
  Timer? _lockedTagDebounce;
  CancelToken? _tagCancel;
  CancelToken? _lockedTagCancel;
  int _tagGen = 0;
  int _lockedTagGen = 0;

  bool _isSaving = false;
  String? _parentIdError;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    final d = widget.detail;
    final initialEditorTags = d.allTagsForEditor();
    _initialTagsNormalized = _normalizeTags(initialEditorTags);
    _initialSources = d.sources.join('\n');
    _initialLockedTagsNormalized = _normalizeTags(d.lockedTags.join(' '));
    _initialBgColor = d.bgColor ?? '';

    final knownCategories = <String, int>{};
    for (final entry in d.tagsByCategory.entries) {
      final apiId = entry.key.apiId;
      for (final tag in entry.value) {
        knownCategories[tag.toLowerCase()] = apiId;
      }
    }

    _tagsController = TagColoredTextController(
      text: initialEditorTags,
      tagDatabaseRepository: widget.tagDatabaseRepository,
      tagAutocompleteService: widget.autocompleteService,
      apiClient: widget.apiClient,
      accountProvider: () => widget.account,
      initialKnownCategories: knownCategories,
    );
    _descriptionController = TextEditingController(text: d.description);
    _sourcesController = TextEditingController(text: _initialSources);
    _parentIdController = TextEditingController(
      text: d.parentId != null ? '${d.parentId}' : '',
    );
    _reasonController = TextEditingController();
    _lockedTagsController = TagColoredTextController(
      text: d.lockedTags.join(' '),
      tagDatabaseRepository: widget.tagDatabaseRepository,
      tagAutocompleteService: widget.autocompleteService,
      apiClient: widget.apiClient,
      accountProvider: () => widget.account,
      initialKnownCategories: knownCategories,
    );
    _bgColorController = TextEditingController(text: _initialBgColor);

    _rating = d.rating.toLowerCase();
    _isRatingLocked = d.isRatingLocked;
    _isNoteLocked = d.isNoteLocked;
    _isStatusLocked = d.isStatusLocked;
    _isCommentLocked = d.isCommentLocked;
    _isCommentDisabled = d.isCommentDisabled;
    _hideFromAnonymous = d.hideFromAnonymous;
    _hideFromSearchEngines = d.hideFromSearchEngines;
    _hideFavoritesList = d.hideFavoritesList;
  }

  @override
  void dispose() {
    _tagDebounce?.cancel();
    _lockedTagDebounce?.cancel();
    _tagCancel?.cancel();
    _lockedTagCancel?.cancel();
    _tagsController.dispose();
    _descriptionController.dispose();
    _sourcesController.dispose();
    _parentIdController.dispose();
    _reasonController.dispose();
    _lockedTagsController.dispose();
    _bgColorController.dispose();
    _tagsFocus.dispose();
    _lockedTagsFocus.dispose();
    super.dispose();
  }

  static String _normalizeTags(String raw) {
    return raw
        .trim()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .join(' ');
  }

  bool get _canEditRating =>
      !widget.detail.isRatingLocked || widget.permissions.isStaff;

  String get _resolvedDescription =>
      resolveDTextForSubmit(_descriptionController.text).dtext;

  bool get _hasUnsavedChanges {
    final d = widget.detail;
    if (_normalizeTags(_tagsController.text) != _initialTagsNormalized) {
      return true;
    }
    if (_rating != d.rating.toLowerCase()) return true;
    if (_resolvedDescription != d.description) return true;
    if (_sourcesController.text.trim() != _initialSources.trim()) return true;
    final parentText = _parentIdController.text.trim();
    final initialParentText = d.parentId != null ? '${d.parentId}' : '';
    if (parentText != initialParentText) return true;
    if (_reasonController.text.trim().isNotEmpty) return true;

    if (widget.permissions.isStaff) {
      if (_normalizeTags(_lockedTagsController.text) !=
          _initialLockedTagsNormalized) {
        return true;
      }
      if (_bgColorController.text.trim() != _initialBgColor.trim()) {
        return true;
      }
      if (_isRatingLocked != d.isRatingLocked ||
          _isNoteLocked != d.isNoteLocked ||
          _isStatusLocked != d.isStatusLocked ||
          _isCommentLocked != d.isCommentLocked ||
          _isCommentDisabled != d.isCommentDisabled ||
          _hideFromAnonymous != d.hideFromAnonymous ||
          _hideFromSearchEngines != d.hideFromSearchEngines ||
          _hideFavoritesList != d.hideFavoritesList) {
        return true;
      }
    }
    return false;
  }

  void _onTagTextChanged(String text, {required bool forLockedTags}) {
    final controller = forLockedTags ? _lockedTagsController : _tagsController;
    final cursor = controller.selection.baseOffset;
    final token = extractCursorToken(text, cursor);

    if (forLockedTags) {
      _lockedTagDebounce?.cancel();
      _lockedTagCancel?.cancel();
    } else {
      _tagDebounce?.cancel();
      _tagCancel?.cancel();
    }

    if (token == null ||
        token.cleanWord.isEmpty ||
        token.cleanWord.contains(':')) {
      _setSuggestions(const [], forLockedTags: forLockedTags);
      return;
    }

    final usingLocal = widget.autocompleteService.isUsingLocalDatabase;
    if (!usingLocal && token.cleanWord.length < 3) {
      _setSuggestions(const [], forLockedTags: forLockedTags);
      return;
    }

    final gen = forLockedTags ? ++_lockedTagGen : ++_tagGen;
    final delay = usingLocal
        ? (widget.autocompleteDebounce < const Duration(milliseconds: 50)
              ? widget.autocompleteDebounce
              : const Duration(milliseconds: 50))
        : widget.autocompleteDebounce;

    Future<void> run() => _fetchSuggestions(
      token.word,
      gen,
      forLockedTags: forLockedTags,
    );

    if (delay == Duration.zero) {
      unawaited(run());
    } else {
      final timer = Timer(delay, () => unawaited(run()));
      if (forLockedTags) {
        _lockedTagDebounce = timer;
      } else {
        _tagDebounce = timer;
      }
    }
  }

  Future<void> _fetchSuggestions(
    String rawToken,
    int gen, {
    required bool forLockedTags,
  }) async {
    final cancelToken = CancelToken();
    if (forLockedTags) {
      _lockedTagCancel = cancelToken;
    } else {
      _tagCancel = cancelToken;
    }

    try {
      final results = await widget.autocompleteService.suggest(
        account: widget.account,
        rawToken: rawToken,
        cancelToken: cancelToken,
      );
      if (!mounted || cancelToken.isCancelled) return;
      final currentGen = forLockedTags ? _lockedTagGen : _tagGen;
      if (gen != currentGen) return;
      _setSuggestions(results, forLockedTags: forLockedTags);
    } on ApiException {
      if (!mounted || cancelToken.isCancelled) return;
      _setSuggestions(const [], forLockedTags: forLockedTags);
    }
  }

  void _setSuggestions(
    List<TagSuggestion> next, {
    required bool forLockedTags,
  }) {
    if (!mounted) return;
    setState(() {
      if (forLockedTags) {
        _lockedTagSuggestions = next;
      } else {
        _tagSuggestions = next;
      }
    });
  }

  void _applySuggestion(String tagName, {required bool forLockedTags}) {
    final controller = forLockedTags ? _lockedTagsController : _tagsController;
    final focus = forLockedTags ? _lockedTagsFocus : _tagsFocus;
    controller.value = replaceCursorToken(controller.value, tagName);
    _setSuggestions(const [], forLockedTags: forLockedTags);
    focus.requestFocus();
  }

  Future<void> _handleClose() async {
    if (_isSaving) return;
    if (!_hasUnsavedChanges) {
      Navigator.of(context).pop(false);
      return;
    }
    final discard = await confirmExpressiveActionDialog(
      context: context,
      icon: Icons.warning_amber_rounded,
      title: 'Discard changes?',
      message: 'You have unsaved edits to this post. Discard them?',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
    );
    if (discard == true && mounted) {
      Navigator.of(context).pop(false);
    }
  }

  Future<void> _handleSave() async {
    if (_isSaving) return;

    final d = widget.detail;
    final rawParent = _parentIdController.text.trim();
    int? parsedParent;
    var clearParent = false;

    if (rawParent.isEmpty) {
      if (d.parentId != null) {
        clearParent = true;
      }
    } else {
      parsedParent = int.tryParse(rawParent);
      if (parsedParent == null || parsedParent <= 0) {
        setState(() {
          _parentIdError = 'Parent post ID must be a positive whole number.';
        });
        return;
      }
    }

    setState(() {
      _parentIdError = null;
      _saveError = null;
    });

    final nextTags = _normalizeTags(_tagsController.text);
    final tagsChanged = nextTags != _initialTagsNormalized;
    final ratingChanged = _canEditRating && _rating != d.rating.toLowerCase();
    final resolvedDescription = _resolvedDescription;
    final descChanged = resolvedDescription != d.description;
    final nextSources = _sourcesController.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
    final sourcesChanged = nextSources != _initialSources.trim();
    final parentChanged = clearParent || parsedParent != d.parentId;

    String? lockedTags;
    String? bgColor;
    bool? isRatingLocked;
    bool? isNoteLocked;
    bool? isStatusLocked;
    bool? isCommentLocked;
    bool? isCommentDisabled;
    bool? hideFromAnonymous;
    bool? hideFromSearchEngines;
    bool? hideFavoritesList;

    if (widget.permissions.isStaff) {
      final nextLocked = _normalizeTags(_lockedTagsController.text);
      if (nextLocked != _initialLockedTagsNormalized) {
        lockedTags = nextLocked;
      }
      final nextBg = _bgColorController.text.trim();
      if (nextBg != _initialBgColor.trim()) {
        bgColor = nextBg;
      }
      if (_isRatingLocked != d.isRatingLocked) {
        isRatingLocked = _isRatingLocked;
      }
      if (_isNoteLocked != d.isNoteLocked) {
        isNoteLocked = _isNoteLocked;
      }
      if (widget.permissions.isModeratorPlus) {
        if (_isCommentLocked != d.isCommentLocked) {
          isCommentLocked = _isCommentLocked;
        }
        if (_isCommentDisabled != d.isCommentDisabled) {
          isCommentDisabled = _isCommentDisabled;
        }
        if (_hideFromAnonymous != d.hideFromAnonymous) {
          hideFromAnonymous = _hideFromAnonymous;
        }
        if (_hideFromSearchEngines != d.hideFromSearchEngines) {
          hideFromSearchEngines = _hideFromSearchEngines;
        }
      }
      if (widget.permissions.isAdmin) {
        if (_isStatusLocked != d.isStatusLocked) {
          isStatusLocked = _isStatusLocked;
        }
        if (_hideFavoritesList != d.hideFavoritesList) {
          hideFavoritesList = _hideFavoritesList;
        }
      }
    }

    final request = PostUpdateRequest(
      tagString: tagsChanged ? nextTags : null,
      oldTagString: tagsChanged ? _initialTagsNormalized : null,
      rating: ratingChanged ? _rating : null,
      oldRating: ratingChanged ? d.rating.toLowerCase() : null,
      description: descChanged ? resolvedDescription : null,
      oldDescription: descChanged ? d.description : null,
      source: sourcesChanged ? nextSources : null,
      oldSource: sourcesChanged ? _initialSources : null,
      parentId: (parentChanged && !clearParent) ? parsedParent : null,
      oldParentId: parentChanged ? d.parentId : null,
      clearParent: clearParent,
      editReason: _reasonController.text.trim(),
      lockedTags: lockedTags,
      bgColor: bgColor,
      isRatingLocked: isRatingLocked,
      isNoteLocked: isNoteLocked,
      isStatusLocked: isStatusLocked,
      isCommentLocked: isCommentLocked,
      isCommentDisabled: isCommentDisabled,
      hideFromAnonymous: hideFromAnonymous,
      hideFromSearchEngines: hideFromSearchEngines,
      hideFavoritesList: hideFavoritesList,
    );

    if (request.isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }

    setState(() => _isSaving = true);
    final error = await widget.onSave(request);
    if (!mounted) return;

    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isSaving = false;
        _saveError = error;
      });
    }
  }

  Future<void> _openSemanticTagSearch() async {
    final existing = _tagsController.text
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toSet();
    final selected = await showSemanticTagSearchSheet(
      context: context,
      tagAutocompleteService: widget.autocompleteService,
      account: widget.account,
      existingTags: existing,
      title: 'Find tags for post',
      actionLabel: 'Add tags',
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    appendTagsToController(_tagsController, selected);
  }

  Future<void> _openTagPreview() async {
    final client = widget.apiClient;
    if (client == null) return;
    await showTagPreviewSheet(
      context: context,
      toolsApi: TaggerUploaderToolsApi(client),
      account: widget.account,
      tags: _normalizeTags(_tagsController.text),
    );
  }

  Future<void> _openRelatedTags() async {
    final client = widget.apiClient;
    if (client == null) return;
    final tokens = _tagsController.text
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final existing = tokens.toSet();
    final cursorToken = extractCursorToken(
      _tagsController.text,
      _tagsController.selection.baseOffset,
    );
    final seedQuery =
        (cursorToken != null && cursorToken.cleanWord.isNotEmpty)
        ? cursorToken.cleanWord
        : tokens.take(5).join(' ');
    final selected = await showRelatedTagsSheet(
      context: context,
      toolsApi: TaggerUploaderToolsApi(client),
      account: widget.account,
      query: seedQuery,
      existingTags: existing,
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    appendTagsToController(_tagsController, selected);
  }

  bool get _hasPostTools =>
      widget.onOpenNotesManager != null ||
      widget.onOpenVersions != null ||
      widget.onOpenReplacements != null ||
      widget.onAddToPool != null ||
      widget.onFlagPost != null;

  Widget _buildPostToolsCard(ThemeData theme, ColorScheme colors) {
    final notesLabel =
        (widget.notesCount != null && widget.notesCount! > 0)
        ? 'Notes (${widget.notesCount})'
        : 'Notes';
    return Card(
      key: const ValueKey('editor_post_tools_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (widget.onOpenNotesManager != null)
              ActionChip(
                key: const ValueKey('post_action_notes'),
                avatar: const Icon(Icons.sticky_note_2_outlined, size: 17),
                label: Text(notesLabel),
                onPressed: _isSaving
                    ? null
                    : () {
                        final openNotes = widget.onOpenNotesManager!;
                        if (!_hasUnsavedChanges) {
                          Navigator.of(context).pop(false);
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            openNotes();
                          });
                        } else {
                          openNotes();
                        }
                      },
              ),
            if (widget.onOpenVersions != null)
              ActionChip(
                key: const ValueKey('post_action_history'),
                avatar: const Icon(Icons.history_rounded, size: 17),
                label: const Text('History'),
                onPressed: _isSaving ? null : widget.onOpenVersions,
              ),
            if (widget.onOpenReplacements != null)
              ActionChip(
                key: const ValueKey('post_action_replacements'),
                avatar: const Icon(Icons.compare_rounded, size: 17),
                label: const Text('Replace'),
                onPressed: _isSaving ? null : widget.onOpenReplacements,
              ),
            if (widget.onAddToPool != null)
              ActionChip(
                key: const ValueKey('post_action_add_to_pool'),
                avatar: const Icon(Icons.library_add_outlined, size: 17),
                label: const Text('Pool'),
                onPressed: _isSaving ? null : widget.onAddToPool,
              ),
            if (widget.onFlagPost != null)
              ActionChip(
                key: const ValueKey('post_action_flag'),
                avatar: const Icon(Icons.flag_outlined, size: 17),
                label: const Text('Flag'),
                onPressed: _isSaving ? null : widget.onFlagPost,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleClose();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const ValueKey('editor_close_button'),
            tooltip: 'Close',
            onPressed: _isSaving ? null : _handleClose,
            icon: const Icon(Icons.close),
          ),
          title: Text('Edit Post #${widget.detail.id}'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                key: const ValueKey('editor_save_button'),
                onPressed: _isSaving ? null : _handleSave,
                child: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save'),
              ),
            ),
          ],
        ),
        body: ListView(
          key: const ValueKey('editor_scroll_view'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (_saveError != null) ...[
              ExpressiveBannerCard(
                tone: ExpressiveBannerTone.error,
                icon: Icons.error_outline,
                message: _saveError!,
              ),
              const SizedBox(height: 12),
            ],
            if (_hasPostTools) ...[
              _buildPostToolsCard(theme, colors),
              const SizedBox(height: 12),
            ],
            Text('Tags', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'All post tags (including artists). Separate with spaces or new lines.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.settingsRepository?.settings
                        .isSemanticSearchButtonVisible ==
                    true)
                  OutlinedButton.icon(
                    key: const ValueKey('editor_semantic_tags_button'),
                    onPressed: _isSaving ? null : _openSemanticTagSearch,
                    icon: const Icon(Icons.manage_search_rounded, size: 18),
                    label: const Text('Find Tags'),
                  ),
                if (widget.apiClient != null) ...[
                  OutlinedButton.icon(
                    key: const ValueKey('editor_preview_tags_button'),
                    onPressed: _isSaving ? null : _openTagPreview,
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: const Text('Preview tags'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('editor_related_tags_button'),
                    onPressed: _isSaving ? null : _openRelatedTags,
                    icon: const Icon(Icons.hub_outlined, size: 18),
                    label: const Text('Related tags'),
                  ),
                ],
                if (widget.aiTaggerService != null &&
                    widget.settingsRepository != null &&
                    (widget.detail.sampleUrl ??
                            widget.detail.fileUrl ??
                            widget.detail.previewUrl) !=
                        null)
                  ListenableBuilder(
                    listenable: widget.settingsRepository!,
                    builder: (context, _) {
                      if (!widget
                          .settingsRepository!
                          .settings
                          .aiTaggingEnabled) {
                        return const SizedBox.shrink();
                      }
                      return FilledButton.tonalIcon(
                        key: const ValueKey(
                          'editor_ai_suggest_tags_button',
                        ),
                        onPressed: _isSaving
                            ? null
                            : () async {
                                final imageUrl =
                                    widget.detail.sampleUrl ??
                                    widget.detail.fileUrl ??
                                    widget.detail.previewUrl;
                                if (imageUrl == null) return;
                                final currentTags = _tagsController.text
                                    .trim()
                                    .split(RegExp(r'\s+'))
                                    .where((t) => t.isNotEmpty)
                                    .toSet();
                                final selection =
                                    await showAiTagSuggestionsSheet(
                                      context: context,
                                      image: AiImageInput(
                                        remoteUrl: imageUrl,
                                      ),
                                      aiTaggerService:
                                          widget.aiTaggerService!,
                                      settingsRepository:
                                          widget.settingsRepository!,
                                      tagDatabaseRepository:
                                          widget.tagDatabaseRepository,
                                      existingTags: currentTags,
                                      allowRatingApply: _canEditRating,
                                    );
                                if (!mounted || selection == null) return;
                                if (selection.tags.isNotEmpty) {
                                  final toAdd = selection.tags
                                      .where(
                                        (t) => !currentTags.contains(t),
                                      )
                                      .toList();
                                  if (toAdd.isNotEmpty) {
                                    final current = _tagsController.text
                                        .trim();
                                    _tagsController.text = current.isEmpty
                                        ? toAdd.join(' ')
                                        : '$current ${toAdd.join(' ')}';
                                  }
                                }
                                if (selection.rating != null &&
                                    _canEditRating) {
                                  setState(
                                    () => _rating = selection.rating!,
                                  );
                                }
                              },
                        icon: const Icon(
                          Icons.auto_awesome_outlined,
                          size: 18,
                        ),
                        label: const Text('AI Suggest Tags'),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (widget.settingsRepository != null)
              ListenableBuilder(
                listenable: widget.settingsRepository!,
                builder: (context, _) {
                  final quickTags =
                      widget.settingsRepository!.settings.quickEditTags;
                  if (quickTags.isEmpty) return const SizedBox.shrink();
                  final currentTags = _tagsController.text
                      .split(RegExp(r'\s+'))
                      .map((t) => t.trim().toLowerCase())
                      .where((t) => t.isNotEmpty)
                      .toSet();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      key: const ValueKey('editor_quick_edit_tags'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Quick add tags',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final quickTag in quickTags)
                              InputChip(
                                key: ValueKey('quick_edit_tag_chip_$quickTag'),
                                selected: currentTags.contains(quickTag),
                                avatar: Icon(
                                  currentTags.contains(quickTag)
                                      ? Icons.check_rounded
                                      : Icons.add_rounded,
                                  size: 16,
                                ),
                                label: Text(quickTag),
                                onPressed: _isSaving
                                    ? null
                                    : () {
                                        final tokens = _tagsController.text
                                            .split(RegExp(r'\s+'))
                                            .map((t) => t.trim())
                                            .where((t) => t.isNotEmpty)
                                            .toList();
                                        final existingIndex = tokens.indexWhere(
                                          (t) => t.toLowerCase() == quickTag,
                                        );
                                        setState(() {
                                          if (existingIndex >= 0) {
                                            tokens.removeAt(existingIndex);
                                            _tagsController.text = tokens.join(
                                              ' ',
                                            );
                                          } else {
                                            appendTagsToController(
                                              _tagsController,
                                              [quickTag],
                                            );
                                          }
                                        });
                                      },
                                onDeleted: _isSaving
                                    ? null
                                    : () => widget.settingsRepository!
                                          .removeQuickEditTag(quickTag),
                                deleteButtonTooltipMessage:
                                    'Remove from quick edit tags',
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            TextField(
              key: const ValueKey('editor_tags_field'),
              controller: _tagsController,
              focusNode: _tagsFocus,
              minLines: 4,
              maxLines: 10,
              keyboardType: TextInputType.multiline,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'artist_name species_tag general_tag...',
              ),
              onChanged: (value) =>
                  _onTagTextChanged(value, forLockedTags: false),
            ),
            if (_tagSuggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              TagSuggestionsPanel(
                suggestions: _tagSuggestions,
                maxHeight: 200,
                onSelected: (name) =>
                    _applySuggestion(name, forLockedTags: false),
              ),
            ],
            const SizedBox(height: 16),
            Text('Rating', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in const [
                  ('s', 'Safe'),
                  ('q', 'Questionable'),
                  ('e', 'Explicit'),
                ])
                  ChoiceChip(
                    label: Text(option.$2),
                    selected: _rating == option.$1,
                    onSelected: _canEditRating
                        ? (selected) {
                            if (selected) {
                              setState(() => _rating = option.$1);
                            }
                          }
                        : null,
                  ),
              ],
            ),
            if (!_canEditRating) ...[
              const SizedBox(height: 8),
              Text(
                'Rating is locked by staff and cannot be changed.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text('Description', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('editor_description_field'),
              controller: _descriptionController,
              minLines: 3,
              maxLines: 8,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'Post description (DText supported)',
              ),
            ),
            MarkdownDTextHelper(
              key: const ValueKey('editor_description_markdown_helper'),
              controller: _descriptionController,
              enabled: !_isSaving,
              padding: const EdgeInsets.only(top: 8),
            ),
            const SizedBox(height: 16),
            Text('Sources', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'One URL or source line per row.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('editor_sources_field'),
              controller: _sourcesController,
              minLines: 2,
              maxLines: 6,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'https://...',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('editor_parent_id_field'),
                    controller: _parentIdController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      labelText: 'Parent post ID',
                      hintText: 'Blank to clear',
                      errorText: _parentIdError,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const ValueKey('editor_reason_field'),
                    controller: _reasonController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Edit reason',
                      hintText: 'Optional note',
                    ),
                  ),
                ),
              ],
            ),
            if (widget.permissions.isStaff) ...[
              const SizedBox(height: 24),
              Card(
                key: const ValueKey('editor_staff_controls_card'),
                elevation: 0,
                margin: EdgeInsets.zero,
                color: colors.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: amoledHairlineBorderSide(context),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            color: colors.primary,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Staff controls',
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(
                                  widget.permissions.levelString,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('editor_locked_tags_field'),
                        controller: _lockedTagsController,
                        focusNode: _lockedTagsFocus,
                        minLines: 2,
                        maxLines: 4,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          labelText: 'Locked tags',
                          hintText: 'tag -removed_tag',
                        ),
                        onChanged: (value) =>
                            _onTagTextChanged(value, forLockedTags: true),
                      ),
                      if (_lockedTagSuggestions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        TagSuggestionsPanel(
                          suggestions: _lockedTagSuggestions,
                          maxHeight: 180,
                          onSelected: (name) =>
                              _applySuggestion(name, forLockedTags: true),
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('editor_bg_color_field'),
                        controller: _bgColorController,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          labelText: 'Background color (hex)',
                          hintText: 'e.g. 112233',
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Rating locked'),
                        value: _isRatingLocked,
                        onChanged: (v) => setState(() => _isRatingLocked = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Notes locked'),
                        value: _isNoteLocked,
                        onChanged: (v) => setState(() => _isNoteLocked = v),
                      ),
                      if (widget.permissions.isModeratorPlus) ...[
                        const Divider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Comments locked'),
                          value: _isCommentLocked,
                          onChanged: (v) =>
                              setState(() => _isCommentLocked = v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Comments disabled'),
                          value: _isCommentDisabled,
                          onChanged: (v) =>
                              setState(() => _isCommentDisabled = v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Hide from anonymous'),
                          value: _hideFromAnonymous,
                          onChanged: (v) =>
                              setState(() => _hideFromAnonymous = v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Hide from search engines'),
                          value: _hideFromSearchEngines,
                          onChanged: (v) =>
                              setState(() => _hideFromSearchEngines = v),
                        ),
                      ],
                      if (widget.permissions.isAdmin) ...[
                        const Divider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Status locked'),
                          value: _isStatusLocked,
                          onChanged: (v) => setState(() => _isStatusLocked = v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Hide favorites list'),
                          value: _hideFavoritesList,
                          onChanged: (v) =>
                              setState(() => _hideFavoritesList = v),
                        ),
                      ],
                    ],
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
