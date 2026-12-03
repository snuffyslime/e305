import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/ai_tagger/ai_tagger_models.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../../data/social/user_profile_api.dart';
import '../../data/storage/app_storage_service.dart';
import '../../data/tags/tag_database_repository.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import '../../data/uploads/post_upload_models.dart';
import '../../data/uploads/upload_url_rules.dart';
import '../accounts/account_switcher_sheet.dart';
import '../ai_tagger/ai_tag_suggestions_sheet.dart';
import '../artists/artist_profile_and_editor_sheets.dart';
import '../post_viewer/tag_category_colors.dart';
import '../tags/semantic_tag_search_sheet.dart';
import '../tags/tag_autocomplete.dart';
import '../tags/tag_colored_text_controller.dart';
import '../tags/tag_preview_and_related_sheets.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/scroll_to_top_scope.dart';
import '../wiki/help_pages_screen.dart';
import 'avoid_posting_banner.dart';
import 'batch_upload_section.dart';
import 'my_uploads_and_karma_sheets.dart';
import 'url_fix_banner.dart';

enum _UploadMediaMode { localFile, directUrl }

enum _UploadScreenMode { single, batch }

/// Screen for uploading a new post to e621/e926 via `POST /uploads.json` with
/// uploading-guidelines acknowledgement, IQDB duplicate check, whitelist check,
/// tag autocomplete, and live upload progress.
class UploadPostScreen extends StatefulWidget {
  const UploadPostScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    required this.storageService,
    this.settingsRepository,
    this.permissionsController,
    this.tagDatabaseRepository,
    this.tagAutocompleteService,
    this.aiTaggerService,
    this.onOpenUrl,
    this.onOpenPost,
    this.autocompleteDebounce = const Duration(milliseconds: 220),
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final AppStorageService storageService;
  final SettingsRepository? settingsRepository;
  final UserPermissionsController? permissionsController;
  final TagDatabaseRepository? tagDatabaseRepository;
  final TagAutocompleteService? tagAutocompleteService;
  final AiTaggerService? aiTaggerService;

  /// Optional URL launcher override (defaults to `launchUrl` in external browser).
  final Future<bool> Function(Uri url)? onOpenUrl;

  /// Optional callback invoked when the user taps an IQDB match, duplicate, or
  /// newly uploaded post ID.
  final Future<void> Function(int postId, PostSummary? summary)? onOpenPost;

  final Duration autocompleteDebounce;

  @override
  State<UploadPostScreen> createState() => _UploadPostScreenState();
}

class _UploadPostScreenState extends State<UploadPostScreen>
    with AppScrollToTopStateMixin {
  final _scrollController = ScrollController();

  @override
  bool scrollToTop() => jumpScrollControllerToTop(_scrollController);
  final _directUrlController = TextEditingController();
  late final TagColoredTextController _tagsController;
  final _sourcesController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _parentIdController = TextEditingController();
  late final TagColoredTextController _lockedTagsController;

  _UploadScreenMode _screenMode = _UploadScreenMode.single;
  _UploadMediaMode _mediaMode = _UploadMediaMode.localFile;
  PickedMediaFile? _pickedFile;
  String? _selectedRating;
  bool _guidelinesAcknowledged = false;
  bool _asPending = false;
  bool _lockedRating = false;

  // Upload quota
  UserUploadLimit? _uploadLimit;
  bool _loadingLimit = false;
  String? _lastLimitAccountKey;

  // Favorite / recent upload tags presets (GET /users/upload_tags.json)
  UserUploadTagsPreset? _uploadTagsPreset;
  String? _lastUploadTagsAccountKey;
  bool _uploadTagsExpanded = true;
  CancelToken? _uploadTagsCancelToken;

  // Whitelist check
  bool _checkingWhitelist = false;
  UploadWhitelistCheck? _whitelistResult;
  String? _whitelistError;

  // IQDB duplicate check
  bool _checkingIqdb = false;
  List<IqdbMatch>? _iqdbMatches;
  String? _iqdbError;

  // Tag autocomplete
  Timer? _autocompleteTimer;
  CancelToken? _autocompleteCancelToken;
  List<TagSuggestion> _tagSuggestions = const [];

  // Silent Avoid Posting / Conditional DNP checks
  late final AvoidPostingDetailsFetcher _avoidPostingDetails;
  List<AvoidPostingMatch> _avoidPostingMatches = const [];

  // Upload submission
  bool _isUploading = false;
  double? _uploadProgress;
  String _uploadStatusLabel = '';
  CancelToken? _uploadCancelToken;
  PostUploadResponse? _uploadResult;
  String? _uploadError;

  SiteAccount? get _activeAccount => widget.accountRepository.activeAccount;

  bool get _isSignedIn =>
      _activeAccount != null && !_activeAccount!.isAnonymous;

  bool get _isStaff =>
      widget.permissionsController?.permissions.isStaff == true;

  List<String> get _parsedTags => _tagsController.text
      .trim()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList(growable: false);

  bool get _hasMedia => _mediaMode == _UploadMediaMode.localFile
      ? _pickedFile != null
      : _directUrlController.text.trim().isNotEmpty;

  bool get _hasBlockedAvoidPosting =>
      _avoidPostingMatches.any((match) => match.isBlocked);

  bool get _canSubmit =>
      !_isUploading &&
      _isSignedIn &&
      _guidelinesAcknowledged &&
      _hasMedia &&
      _selectedRating != null &&
      _parsedTags.isNotEmpty &&
      !_hasBlockedAvoidPosting;

  @override
  void initState() {
    super.initState();
    _tagsController = TagColoredTextController(
      tagDatabaseRepository: widget.tagDatabaseRepository,
      tagAutocompleteService: widget.tagAutocompleteService,
      apiClient: widget.apiClient,
      accountProvider: () => _activeAccount,
    );
    _lockedTagsController = TagColoredTextController(
      tagDatabaseRepository: widget.tagDatabaseRepository,
      tagAutocompleteService: widget.tagAutocompleteService,
      apiClient: widget.apiClient,
      accountProvider: () => _activeAccount,
    );
    _avoidPostingDetails = AvoidPostingDetailsFetcher(
      apiClient: widget.apiClient,
    );
    _guidelinesAcknowledged =
        widget.settingsRepository?.settings.hasAcknowledgedUploadGuidelines ??
        false;
    widget.accountRepository.addListener(_onAccountChanged);
    widget.tagDatabaseRepository?.addListener(_onTagDatabaseChanged);
    _directUrlController.addListener(_onFormChanged);
    _sourcesController.addListener(_onFormChanged);
    _tagsController.addListener(_onTagsChanged);
    _refreshAvoidPostingMatches();
    _refreshUploadLimit();
    _refreshUploadTagsPreset();
    _ensureUploadRulesLoaded();
  }

  Future<void> _ensureUploadRulesLoaded() async {
    final account = _activeAccount;
    if (account == null) return;
    if (UploadUrlRulesCache.instance.hasLoaded(account.host)) return;
    try {
      final whitelists = await widget.apiClient.fetchUploadWhitelists(
        account: account,
      );
      final remoteRules = await widget.apiClient.fetchUploadUrlRules(
        account: account,
      );
      UploadUrlRulesCache.instance.store(
        account.host,
        whitelists: whitelists,
        rewriteRules: remoteRules,
      );
      if (mounted) setState(() {});
    } catch (_) {
      // Built-in art-site URL fixers still work offline even if fetch fails.
    }
  }

  void _acknowledgeGuidelines() {
    if (_guidelinesAcknowledged) return;
    setState(() => _guidelinesAcknowledged = true);
    final settingsRepo = widget.settingsRepository;
    if (settingsRepo != null) {
      unawaited(settingsRepo.setHasAcknowledgedUploadGuidelines(true));
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    widget.tagDatabaseRepository?.removeListener(_onTagDatabaseChanged);
    _directUrlController.removeListener(_onFormChanged);
    _tagsController.removeListener(_onTagsChanged);
    _scrollController.dispose();
    _autocompleteTimer?.cancel();
    _autocompleteCancelToken?.cancel('Disposed');
    _uploadTagsCancelToken?.cancel('Disposed');
    _avoidPostingDetails.dispose();
    _uploadCancelToken?.cancel('Disposed');
    _directUrlController.dispose();
    _tagsController.dispose();
    _sourcesController.dispose();
    _descriptionController.dispose();
    _parentIdController.dispose();
    _lockedTagsController.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    _refreshUploadLimit();
    _refreshUploadTagsPreset();
    _refreshAvoidPostingMatches();
    if (mounted) setState(() {});
  }

  void _onTagDatabaseChanged() {
    _refreshAvoidPostingMatches();
    if (mounted) setState(() {});
  }

  void _onFormChanged() {
    if (_whitelistResult != null || _whitelistError != null) {
      _whitelistResult = null;
      _whitelistError = null;
    }
    if (mounted) setState(() {});
  }

  void _onTagsChanged() {
    _refreshAvoidPostingMatches();
    setState(() {});
    _scheduleAutocomplete();
  }

  void _refreshAvoidPostingMatches() {
    final repo = widget.tagDatabaseRepository;
    if (repo == null) {
      _avoidPostingMatches = const [];
      return;
    }
    final matches = repo.checkAvoidPostingsLocal(_parsedTags);
    _avoidPostingMatches = matches;
    if (matches.isNotEmpty) {
      _avoidPostingDetails.ensureFetched(
        account: _activeAccount,
        matches: matches,
        onUpdated: () {
          if (mounted) setState(() {});
        },
      );
    }
  }

  void _removeAvoidPostingTag(AvoidPostingMatch match) {
    removeAvoidPostingMatchFromController(_tagsController, match);
  }

  Future<void> _refreshUploadLimit() async {
    final account = _activeAccount;
    final key = account == null
        ? null
        : '${account.id}|${account.host}|${account.username ?? ''}';
    if (key == _lastLimitAccountKey) return;
    _lastLimitAccountKey = key;

    if (account == null || account.isAnonymous) {
      if (mounted) {
        setState(() {
          _uploadLimit = null;
          _loadingLimit = false;
        });
      }
      return;
    }

    if (mounted) setState(() => _loadingLimit = true);
    try {
      final limit = await widget.apiClient.fetchUploadLimit(account: account);
      if (!mounted || key != _lastLimitAccountKey) return;
      setState(() {
        _uploadLimit = limit;
        _loadingLimit = false;
      });
    } catch (_) {
      if (!mounted || key != _lastLimitAccountKey) return;
      setState(() => _loadingLimit = false);
    }
  }

  void _scheduleAutocomplete() {
    _autocompleteTimer?.cancel();
    final service = widget.tagAutocompleteService;
    final account = _activeAccount;
    if (service == null || account == null) return;

    final token = extractCursorToken(
      _tagsController.text,
      _tagsController.selection.baseOffset,
    );
    if (token == null || token.cleanWord.length < 2) {
      if (_tagSuggestions.isNotEmpty) {
        setState(() => _tagSuggestions = const []);
      }
      return;
    }

    _autocompleteTimer = Timer(widget.autocompleteDebounce, () async {
      _autocompleteCancelToken?.cancel('Superseded');
      final cancelToken = CancelToken();
      _autocompleteCancelToken = cancelToken;
      try {
        final results = await service.suggest(
          account: account,
          rawToken: token.cleanWord,
          limit: 8,
          cancelToken: cancelToken,
        );
        if (!mounted || cancelToken.isCancelled) return;
        setState(() => _tagSuggestions = results);
      } catch (_) {
        // Ignore transient autocomplete failures.
      }
    });
  }

  void _applyTagSuggestion(TagSuggestion suggestion) {
    _tagsController.value = replaceCursorToken(
      _tagsController.value,
      suggestion.name,
    );
    setState(() => _tagSuggestions = const []);
  }

  Future<void> _refreshUploadTagsPreset() async {
    final account = _activeAccount;
    final key = account == null
        ? null
        : '${account.id}|${account.host}|${account.username ?? ''}';
    if (key == _lastUploadTagsAccountKey) return;
    _lastUploadTagsAccountKey = key;

    _uploadTagsCancelToken?.cancel('Account changed');
    if (account == null || account.isAnonymous) {
      if (mounted) setState(() => _uploadTagsPreset = null);
      return;
    }

    final token = CancelToken();
    _uploadTagsCancelToken = token;
    try {
      final preset = await UserProfileApi(widget.apiClient)
          .fetchUploadTags(account: account, cancelToken: token);
      if (!mounted || token.isCancelled || key != _lastUploadTagsAccountKey) {
        return;
      }
      setState(() => _uploadTagsPreset = preset);
    } catch (_) {
      // Optional preset strip; ignore network/auth failures silently.
    }
  }

  Future<void> _openUploadingGuidelines() async {
    if (widget.onOpenUrl != null) {
      final uri = Uri.parse(e621UploadingGuidelinesUrl);
      final ok = await widget.onOpenUrl!(uri);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open uploading guidelines in browser.'),
          ),
        );
      }
      return;
    }
    final account =
        _activeAccount ?? SiteAccount(id: 'anon', host: 'https://e926.net');
    await showNativeHelpPageSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      idOrName: 'uploading_guidelines',
      onOpenPostId: (postId) => _openPost(postId),
    );
  }

  Future<void> _openKarmaLedger() async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous) return;
    await showUploadKarmaLedgerSheet(
      context: context,
      toolsApi: TaggerUploaderToolsApi(widget.apiClient),
      account: account,
      userName: account.username,
      onOpenPostId: (postId) => _openPost(postId),
    );
  }

  void _openMyUploads() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MyUploadsHistoryScreen(
          apiClient: widget.apiClient,
          accountRepository: widget.accountRepository,
          onOpenPostId: (postId) => _openPost(postId),
        ),
      ),
    );
  }

  Future<void> _openPreviewTags() async {
    final account = _activeAccount;
    final tags = _parsedTags.join(' ');
    if (account == null || tags.isEmpty) return;
    await showTagPreviewSheet(
      context: context,
      toolsApi: TaggerUploaderToolsApi(widget.apiClient),
      account: account,
      tags: tags,
    );
  }

  Future<void> _openRelatedTags() async {
    final account = _activeAccount;
    if (account == null) return;
    final seedQuery = _parsedTags.isNotEmpty ? _parsedTags.last : '';
    final selected = await showRelatedTagsSheet(
      context: context,
      toolsApi: TaggerUploaderToolsApi(widget.apiClient),
      account: account,
      query: seedQuery,
      existingTags: _parsedTags.toSet(),
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    appendTagsToController(_tagsController, selected);
    setState(() {});
  }

  String? _firstSourceOrDirectUrl() {
    for (final line in _sourcesController.text.split('\n')) {
      final clean = line.trim();
      if (clean.isNotEmpty) return clean;
    }
    final direct = _directUrlController.text.trim();
    return direct.isNotEmpty ? direct : null;
  }

  Future<void> _openFindArtistByUrl() async {
    final account = _activeAccount;
    if (account == null) return;
    final artistTag = await showFindArtistByUrlSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      initialUrl: _firstSourceOrDirectUrl(),
    );
    if (!mounted || artistTag == null || artistTag.trim().isEmpty) return;
    appendTagsToController(_tagsController, [artistTag.trim()]);
    setState(() {});
  }

  Future<void> _pickMediaFile() async {
    try {
      if (widget.storageService.supportsNativeFilePicker) {
        final picked = await widget.storageService.pickMediaFile();
        if (picked != null && mounted) {
          setState(() {
            _pickedFile = picked;
            _iqdbMatches = null;
            _iqdbError = null;
            _uploadResult = null;
            _uploadError = null;
          });
        }
        return;
      }

      final enteredPath = await _showFilePathDialog(context);
      if (enteredPath == null || enteredPath.trim().isEmpty) return;
      final file = File(enteredPath.trim());
      if (!await file.exists()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File does not exist at that path.')),
        );
        return;
      }
      final stat = await file.stat();
      final name = file.uri.pathSegments.isNotEmpty
          ? file.uri.pathSegments.last
          : file.path.split(Platform.pathSeparator).last;
      if (mounted) {
        setState(() {
          _pickedFile = PickedMediaFile(
            path: file.path,
            name: name,
            sizeBytes: stat.size,
          );
          _iqdbMatches = null;
          _iqdbError = null;
          _uploadResult = null;
          _uploadError = null;
        });
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not pick file: $error')));
    }
  }

  Future<void> _checkWhitelist() async {
    final account = _activeAccount;
    final url = _directUrlController.text.trim();
    if (account == null || account.isAnonymous || url.isEmpty) return;
    setState(() {
      _checkingWhitelist = true;
      _whitelistResult = null;
      _whitelistError = null;
    });
    try {
      final result = await widget.apiClient.checkUploadWhitelist(
        account: account,
        url: url,
      );
      if (!mounted) return;
      setState(() => _whitelistResult = result);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _whitelistError = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _whitelistError = '$error');
    } finally {
      if (mounted) setState(() => _checkingWhitelist = false);
    }
  }

  Future<void> _checkIqdb() async {
    final account = _activeAccount;
    if (account == null || !_hasMedia || _checkingIqdb) return;
    setState(() {
      _checkingIqdb = true;
      _iqdbMatches = null;
      _iqdbError = null;
    });
    try {
      final matches = _mediaMode == _UploadMediaMode.localFile
          ? await widget.apiClient.queryIqdb(
              account: account,
              filePath: _pickedFile!.path,
              fileName: _pickedFile!.name,
            )
          : await widget.apiClient.queryIqdb(
              account: account,
              url: _directUrlController.text.trim(),
            );
      if (!mounted) return;
      setState(() => _iqdbMatches = matches);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _iqdbError = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _iqdbError = 'IQDB check failed: $error');
    } finally {
      if (mounted) setState(() => _checkingIqdb = false);
    }
  }

  Future<void> _submitUpload() async {
    if (!_canSubmit) return;
    final account = _activeAccount!;

    int? parentId;
    final rawParent = _parentIdController.text.trim();
    if (rawParent.isNotEmpty) {
      parentId = int.tryParse(rawParent);
      if (parentId == null || parentId <= 0) {
        setState(
          () => _uploadError = 'Parent post ID must be a positive number.',
        );
        return;
      }
    }

    final token = CancelToken();
    setState(() {
      _isUploading = true;
      _uploadProgress = 0;
      _uploadStatusLabel = 'Uploading…';
      _uploadCancelToken = token;
      _uploadResult = null;
      _uploadError = null;
    });

    try {
      final request = PostUploadRequest(
        filePath: _mediaMode == _UploadMediaMode.localFile
            ? _pickedFile?.path
            : null,
        fileName: _mediaMode == _UploadMediaMode.localFile
            ? _pickedFile?.name
            : null,
        directUrl: _mediaMode == _UploadMediaMode.directUrl
            ? _directUrlController.text.trim()
            : null,
        tagString: _parsedTags.join(' '),
        rating: _selectedRating!,
        source: _sourcesController.text.trim(),
        description: resolveDTextForSubmit(_descriptionController.text.trim())
            .dtext
            .trim(),
        parentId: parentId,
        asPending: _asPending,
        lockedRating: _isStaff && _lockedRating ? true : null,
        lockedTags: _isStaff && _lockedTagsController.text.trim().isNotEmpty
            ? _lockedTagsController.text.trim()
            : null,
      );

      var response = await widget.apiClient.uploadPost(
        account: account,
        request: request,
        cancelToken: token,
        onSendProgress: (progress) {
          if (!mounted) return;
          setState(() {
            _uploadProgress = progress;
            _uploadStatusLabel = progress != null
                ? 'Uploading ${(progress * 100).round()}%…'
                : 'Uploading…';
          });
        },
      );

      // If server queued the upload asynchronously (uploadId returned without
      // postId yet), poll GET /uploads/{id}.json briefly until completed/failed.
      if (response.success &&
          response.postId == null &&
          response.uploadId != null &&
          !token.isCancelled) {
        response = await _pollUploadCompletion(
          account: account,
          initial: response,
          cancelToken: token,
        );
      }

      if (!mounted) return;
      setState(() => _uploadResult = response);
      if (response.success) {
        _lastLimitAccountKey = null;
        unawaited(_refreshUploadLimit());
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _uploadError = error.isCancelled ? 'Upload cancelled.' : error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _uploadError = 'Upload failed: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
          _uploadProgress = null;
          _uploadCancelToken = null;
        });
      }
    }
  }

  Future<PostUploadResponse> _pollUploadCompletion({
    required SiteAccount account,
    required PostUploadResponse initial,
    required CancelToken cancelToken,
  }) async {
    final uploadId = initial.uploadId!;
    for (var attempt = 0; attempt < 15; attempt++) {
      if (cancelToken.isCancelled) return initial;
      if (mounted) {
        setState(() {
          _uploadProgress = null;
          _uploadStatusLabel = 'Processing upload on server…';
        });
      }
      await Future<void>.delayed(const Duration(seconds: 2));
      if (cancelToken.isCancelled) return initial;
      try {
        final status = await widget.apiClient.fetchUploadStatus(
          account: account,
          uploadId: uploadId,
          cancelToken: cancelToken,
        );
        if (status.isCompleted && status.postId != null) {
          return PostUploadResponse(
            success: true,
            postId: status.postId,
            uploadId: uploadId,
            location: '/posts/${status.postId}',
          );
        }
        if (status.isFailed) {
          return PostUploadResponse(
            success: false,
            uploadId: uploadId,
            reason: status.status,
            message: status.errorMessage ?? 'Upload processing failed.',
          );
        }
      } catch (_) {
        // Keep polling on transient errors.
      }
    }
    return initial;
  }

  void _resetForAnotherUpload() {
    setState(() {
      _pickedFile = null;
      _directUrlController.clear();
      _tagsController.clear();
      _sourcesController.clear();
      _descriptionController.clear();
      _parentIdController.clear();
      _lockedTagsController.clear();
      _selectedRating = null;
      _asPending = false;
      _lockedRating = false;
      _whitelistResult = null;
      _whitelistError = null;
      _iqdbMatches = null;
      _iqdbError = null;
      _uploadResult = null;
      _uploadError = null;
      _tagSuggestions = const [];
      _avoidPostingMatches = const [];
    });
  }

  Future<void> _openPost(int postId, {PostSummary? summary}) async {
    if (widget.onOpenPost != null) {
      await widget.onOpenPost!(postId, summary);
      return;
    }
    final host = _activeAccount?.host ?? 'https://e621.net';
    final uri = Uri.parse('$host/posts/$postId');
    final launcher =
        widget.onOpenUrl ??
        (target) => launchUrl(target, mode: LaunchMode.externalApplication);
    await launcher(uri);
  }

  String _missingRequirementsHint() {
    final missing = <String>[];
    if (!_isSignedIn) missing.add('sign in');
    if (!_guidelinesAcknowledged) missing.add('acknowledge guidelines');
    if (!_hasMedia) {
      missing.add(
        _mediaMode == _UploadMediaMode.localFile
            ? 'choose a file'
            : 'enter a direct URL',
      );
    }
    if (_selectedRating == null) missing.add('select a rating');
    if (_parsedTags.isEmpty) missing.add('add tags');
    if (_hasBlockedAvoidPosting) missing.add('remove Avoid Posting tag(s)');
    if (missing.isEmpty) return '';
    return 'Required: ${missing.join(', ')}.';
  }

  String _quotaSubtitleText() {
    final account = _activeAccount;
    if (account == null || account.isAnonymous) return '';
    if (_loadingLimit) {
      return '${account.displayLabel} · Checking quota…';
    }
    if (_uploadLimit?.canUploadFree == true) {
      return '${account.displayLabel} · Unlimited slots';
    }
    if (_uploadLimit?.uploadLimit != null) {
      final count = _uploadLimit!.uploadLimit!;
      return '${account.displayLabel} · $count upload slot${count == 1 ? '' : 's'}';
    }
    return '${account.displayLabel} · ${account.displayHost}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tagCount = _parsedTags.length;
    final labelStyle = theme.textTheme.labelLarge;
    final scaledLabelSize = MediaQuery.textScalerOf(context)
        .scale(labelStyle?.fontSize ?? 14.0);
    final lineHeight = math.max(labelStyle?.height ?? 1.43, 1.45);
    final modeBarHeight =
        (math.max(36.0, scaledLabelSize * lineHeight + 16.0) + 24.0)
            .ceilToDouble();

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Upload Post',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_isSignedIn) ...[
            IconButton(
              key: const ValueKey('upload_my_uploads_appbar_button'),
              tooltip: 'My Uploads',
              icon: const Icon(Icons.history_rounded),
              onPressed: _isUploading ? null : _openMyUploads,
            ),
            IconButton(
              key: const ValueKey('upload_switch_account_appbar_button'),
              tooltip: 'Switch account',
              icon: const Icon(Icons.switch_account_outlined),
              onPressed: _isUploading
                  ? null
                  : () {
                      showAccountSwitcherSheet(
                        context: context,
                        accountRepository: widget.accountRepository,
                        apiClient: widget.apiClient,
                      );
                    },
            ),
          ],
          IconButton(
            key: const ValueKey('upload_guidelines_appbar_button'),
            tooltip: 'Uploading Guidelines',
            icon: const Icon(Icons.menu_book_outlined),
            onPressed: _openUploadingGuidelines,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(modeBarHeight),
          child: AppSegmentedPillBar<_UploadScreenMode>(
            key: const ValueKey('upload_mode_selector'),
            selectedValue: _screenMode,
            onSelected: (nextMode) {
              if (_isUploading || nextMode == _screenMode) return;
              if (_scrollController.hasClients) {
                _scrollController.jumpTo(0);
              }
              setState(() => _screenMode = nextMode);
            },
            onReselected: (_) => scrollToTop(),
            options: const [
              AppSegmentedPillOption(
                value: _UploadScreenMode.single,
                optionKey: ValueKey('upload_mode_single'),
                icon: Icons.upload_file_rounded,
                label: 'Single Post',
              ),
              AppSegmentedPillOption(
                value: _UploadScreenMode.batch,
                optionKey: ValueKey('upload_mode_batch'),
                icon: Icons.collections_outlined,
                label: 'Batch / Pool',
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        bottom: _screenMode == _UploadScreenMode.batch,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                if (_isSignedIn) ...[
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: colors.surfaceContainerLow,
                    child: InkWell(
                      key: const ValueKey('upload_quota_tappable'),
                      borderRadius: BorderRadius.circular(20),
                      onTap: _openKarmaLedger,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.account_balance_wallet_outlined,
                                size: 20,
                                color: colors.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _quotaSubtitleText(),
                                  key: const ValueKey('upload_quota_text'),
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: colors.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (!_guidelinesAcknowledged) ...[
                  _buildGuidelinesWarningCard(theme, colors),
                  const SizedBox(height: 12),
                ],
                if (!_isSignedIn) ...[
                  _buildSignInRequiredCard(theme, colors),
                  const SizedBox(height: 12),
                ],
                if (_screenMode == _UploadScreenMode.batch)
                  BatchUploadSection(
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    storageService: widget.storageService,
                    guidelinesAcknowledged: _guidelinesAcknowledged,
                    settingsRepository: widget.settingsRepository,
                    permissionsController: widget.permissionsController,
                    tagDatabaseRepository: widget.tagDatabaseRepository,
                    tagAutocompleteService: widget.tagAutocompleteService,
                    aiTaggerService: widget.aiTaggerService,
                    uploadLimit: _uploadLimit,
                    onOpenPost: widget.onOpenPost,
                    onBatchCompleted: () {
                      _lastLimitAccountKey = null;
                      _refreshUploadLimit();
                    },
                    autocompleteDebounce: widget.autocompleteDebounce,
                  )
                else ...[
                  _buildMediaSection(theme, colors),
                  const SizedBox(height: 16),
                  _buildRatingSection(theme, colors),
                  const SizedBox(height: 16),
                  _buildTagsSection(theme, colors, tagCount),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('upload_sources_input'),
                    controller: _sourcesController,
                    minLines: 1,
                    maxLines: 4,
                    keyboardType: TextInputType.multiline,
                    decoration: const InputDecoration(
                      labelText: 'Sources (optional, one URL per line)',
                      hintText: 'https://www.furaffinity.net/view/...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  SourceUrlFixesBanner(
                    fixes: UploadUrlRuleEngine.evaluateSourceUrls(
                      _sourcesController.text,
                    ),
                    onApplyAll: () {
                      final cleaned = UploadUrlRuleEngine.applySourceUrlFixes(
                        _sourcesController.text,
                      );
                      setState(() => _sourcesController.text = cleaned);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('upload_description_input'),
                    controller: _descriptionController,
                    minLines: 2,
                    maxLines: 5,
                    keyboardType: TextInputType.multiline,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional, DText)',
                      hintText: 'Original artist commentary or notes…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  MarkdownDTextHelper(
                    key: const ValueKey('upload_description_markdown_helper'),
                    controller: _descriptionController,
                    enabled: !_isUploading,
                    padding: const EdgeInsets.only(top: 8),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('upload_parent_id_input'),
                    controller: _parentIdController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Parent post ID (optional)',
                      hintText: 'e.g. 4005902',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SwitchListTile(
                    key: const ValueKey('upload_as_pending_switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Upload as pending'),
                    subtitle: const Text(
                      'Submit to the pending approval queue.',
                    ),
                    value: _asPending,
                    onChanged: _isUploading
                        ? null
                        : (value) => setState(() => _asPending = value),
                  ),
                  if (_isStaff) ...[
                    SwitchListTile(
                      key: const ValueKey('upload_locked_rating_switch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Lock rating (Staff)'),
                      value: _lockedRating,
                      onChanged: _isUploading
                          ? null
                          : (value) => setState(() => _lockedRating = value),
                    ),
                    TextField(
                      key: const ValueKey('upload_locked_tags_input'),
                      controller: _lockedTagsController,
                      decoration: const InputDecoration(
                        labelText: 'Locked tags (Staff, optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (_uploadError != null) ...[
                    const SizedBox(height: 12),
                    _buildInlineBanner(
                      key: const ValueKey('upload_error_banner'),
                      theme: theme,
                      colors: colors,
                      isError: true,
                      icon: Icons.error_outline,
                      text: _uploadError!,
                    ),
                  ],
                  if (_uploadResult != null) ...[
                    const SizedBox(height: 12),
                    _buildUploadResultCard(theme, colors, _uploadResult!),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: _screenMode == _UploadScreenMode.single
          ? _buildStickySubmitBar(theme, colors)
          : null,
    );
  }

  Widget _buildGuidelinesWarningCard(ThemeData theme, ColorScheme colors) {
    return Card(
      key: const ValueKey('upload_guidelines_warning_card'),
      elevation: 0,
      color: colors.errorContainer.withValues(alpha: 0.7),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: colors.onErrorContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Read the Uploading Guidelines before posting',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onErrorContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Violating e621 uploading rules (AI-generated images, Avoid Posting / DNP artists, paywalled content, watermarks, low-quality edits, missing tags, or wrong ratings) can result in deletion or a user record.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        e621UploadingGuidelinesUrl,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onErrorContainer,
                          fontFamily: 'monospace',
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const ValueKey('upload_guidelines_button'),
                onPressed: _openUploadingGuidelines,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Read Uploading Guidelines'),
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('upload_guidelines_ack_checkbox'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _guidelinesAcknowledged,
              onChanged: _isUploading
                  ? null
                  : (checked) {
                      if (checked == true) {
                        _acknowledgeGuidelines();
                      }
                    },
              title: Text(
                'I have read the Uploading Guidelines and confirm this post follows them.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onErrorContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSignInRequiredCard(ThemeData theme, ColorScheme colors) {
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final signInButton = FilledButton.tonal(
      key: const ValueKey('upload_switch_account_button'),
      onPressed: () {
        showAccountSwitcherSheet(
          context: context,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        );
      },
      child: const Text('Sign in'),
    );

    return Card(
      key: const ValueKey('upload_signin_required_card'),
      elevation: 0,
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final info = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline, color: colors.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sign in required to upload',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Anonymous accounts cannot upload posts. Sign in with your username and API key.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );

            if (constraints.maxWidth >= 300 && textScale < 1.5) {
              return Row(
                children: [
                  Expanded(child: info),
                  const SizedBox(width: 8),
                  signInButton,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: signInButton),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildMediaSection(ThemeData theme, ColorScheme colors) {
    final isLocal = _mediaMode == _UploadMediaMode.localFile;

    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSectionHeader(
              title: 'Media *',
              trailing: TextButton.icon(
                key: const ValueKey('upload_media_mode_toggle'),
                onPressed: _isUploading
                    ? null
                    : () {
                        setState(() {
                          _mediaMode = isLocal
                              ? _UploadMediaMode.directUrl
                              : _UploadMediaMode.localFile;
                          _iqdbMatches = null;
                          _iqdbError = null;
                          _uploadResult = null;
                          _uploadError = null;
                        });
                      },
                icon: Icon(
                  isLocal ? Icons.link_rounded : Icons.photo_library_outlined,
                  size: 16,
                ),
                label: Text(isLocal ? 'Direct URL' : 'Local file'),
              ),
            ),
            const SizedBox(height: 8),
            if (isLocal) ...[
              if (_pickedFile == null)
                Material(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const ValueKey('upload_pick_file_button'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: _isUploading ? null : _pickMediaFile,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 32,
                            color: colors.primary,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Choose image or video',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'PNG, JPG, GIF, WebM, MP4',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildPickedPreviewThumbnail(colors),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _pickedFile!.name,
                            key: const ValueKey('upload_picked_file_name'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formatFileSize(_pickedFile!.sizeBytes),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      key: const ValueKey('upload_pick_file_button'),
                      onPressed: _isUploading ? null : _pickMediaFile,
                      child: const Text('Change'),
                    ),
                    IconButton(
                      tooltip: 'Clear file',
                      onPressed: _isUploading
                          ? null
                          : () => setState(() {
                              _pickedFile = null;
                              _iqdbMatches = null;
                              _iqdbError = null;
                            }),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                    _buildIqdbActionButton(),
                  ],
                ),
              ],
            ] else ...[
              TextField(
                key: const ValueKey('upload_direct_url_input'),
                controller: _directUrlController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Direct file URL',
                  hintText: 'https://example.com/artwork.png',
                  border: OutlineInputBorder(),
                ),
              ),
              DirectUrlGuidanceBanner(
                evaluation: UploadUrlRuleEngine.evaluateDirectUrl(
                  _directUrlController.text,
                  whitelists: _activeAccount == null
                      ? const []
                      : UploadUrlRulesCache.instance.whitelistsFor(
                          _activeAccount!.host,
                        ),
                  remoteRules: _activeAccount == null
                      ? const []
                      : UploadUrlRulesCache.instance.rewriteRulesFor(
                          _activeAccount!.host,
                        ),
                ),
                onApplyFix: (fixedUrl) {
                  setState(() {
                    _directUrlController.text = fixedUrl;
                    _whitelistResult = null;
                    _whitelistError = null;
                  });
                },
                onMoveToSources: (pageUrl) {
                  final cleaned = UploadUrlRuleEngine.applySourceUrlFixes(
                    pageUrl,
                  );
                  final existing = _sourcesController.text.trim();
                  setState(() {
                    _sourcesController.text = existing.isEmpty
                        ? cleaned
                        : '$existing\n$cleaned';
                    _directUrlController.clear();
                    _whitelistResult = null;
                    _whitelistError = null;
                  });
                  ScaffoldMessenger.maybeOf(context)
                    ?..clearSnackBars()
                    ..showSnackBar(
                      const SnackBar(
                        content: Text('Moved gallery URL to Sources'),
                      ),
                    );
                },
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('upload_check_whitelist_button'),
                    onPressed:
                        (_checkingWhitelist ||
                            !_isSignedIn ||
                            _directUrlController.text.trim().isEmpty)
                        ? null
                        : _checkWhitelist,
                    icon: _checkingWhitelist
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.verified_user_outlined, size: 16),
                    label: const Text('Check whitelist'),
                  ),
                  _buildIqdbActionButton(),
                ],
              ),
              if (_whitelistResult != null) ...[
                const SizedBox(height: 8),
                _buildInlineBanner(
                  key: const ValueKey('upload_whitelist_result'),
                  theme: theme,
                  colors: colors,
                  isError: !_whitelistResult!.isAllowed,
                  icon: _whitelistResult!.isAllowed
                      ? Icons.check_circle_outline
                      : Icons.block_rounded,
                  text: _whitelistResult!.isAllowed
                      ? 'Domain "${_whitelistResult!.domain ?? 'URL'}" is allowed for direct upload.'
                      : 'Not whitelisted: ${_whitelistResult!.reason ?? 'Domain not allowed. Download and upload the local file instead.'}',
                ),
              ] else if (_whitelistError != null) ...[
                const SizedBox(height: 8),
                _buildInlineBanner(
                  theme: theme,
                  colors: colors,
                  isError: true,
                  icon: Icons.error_outline,
                  text: _whitelistError!,
                ),
              ],
            ],
            if (_iqdbError != null || _iqdbMatches != null) ...[
              const SizedBox(height: 8),
              _buildIqdbResults(theme, colors),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildIqdbActionButton() {
    return OutlinedButton.icon(
      key: const ValueKey('upload_iqdb_check_button'),
      onPressed: (_checkingIqdb || !_hasMedia || _activeAccount == null)
          ? null
          : _checkIqdb,
      icon: _checkingIqdb
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.find_in_page_outlined, size: 16),
      label: const Text('Check duplicates'),
    );
  }

  Widget _buildPickedPreviewThumbnail(ColorScheme colors) {
    final picked = _pickedFile!;
    if (picked.isImage && File(picked.path).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.file(
          File(picked.path),
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _mediaIconBox(colors, picked),
        ),
      );
    }
    return _mediaIconBox(colors, picked);
  }

  Widget _mediaIconBox(ColorScheme colors, PickedMediaFile picked) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        picked.isVideo ? Icons.movie_outlined : Icons.image_outlined,
        color: colors.onSecondaryContainer,
      ),
    );
  }

  Widget _buildIqdbResults(ThemeData theme, ColorScheme colors) {
    if (_iqdbError != null) {
      return _buildInlineBanner(
        theme: theme,
        colors: colors,
        isError: true,
        icon: Icons.error_outline,
        text: _iqdbError!,
      );
    }
    if (_iqdbMatches!.isEmpty) {
      return _buildInlineBanner(
        key: const ValueKey('upload_iqdb_no_matches'),
        theme: theme,
        colors: colors,
        isError: false,
        icon: Icons.check_circle_outline,
        text: 'No similar posts found on IQDB.',
      );
    }
    return Card(
      key: const ValueKey('upload_iqdb_matches_card'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.errorContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Possible duplicates found (${_iqdbMatches!.length})',
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onErrorContainer,
              ),
            ),
            const SizedBox(height: 8),
            for (final match in _iqdbMatches!.take(5))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: colors.errorContainer,
                  child: Text(
                    '${match.score.round()}%',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onErrorContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                title: Text('Post #${match.postId}'),
                subtitle: Text(
                  match.summary != null
                      ? '${match.summary!.width}×${match.summary!.height} • ${match.summary!.fileExt.toUpperCase()} • Rating: ${match.summary!.rating.toUpperCase()}'
                      : 'Similarity ${match.score.toStringAsFixed(1)}%',
                ),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () => _openPost(match.postId, summary: match.summary),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRatingSection(ThemeData theme, ColorScheme colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Rating *',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in const [
              ('s', 'Safe'),
              ('q', 'Questionable'),
              ('e', 'Explicit'),
            ])
              ChoiceChip(
                key: ValueKey('upload_rating_${entry.$1}'),
                label: Text(entry.$2),
                selected: _selectedRating == entry.$1,
                onSelected: _isUploading
                    ? null
                    : (_) => setState(() => _selectedRating = entry.$1),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _openAiTagSuggestions() async {
    final aiService = widget.aiTaggerService;
    final settingsRepo = widget.settingsRepository;
    if (aiService == null || settingsRepo == null || !_hasMedia) return;

    final image = _mediaMode == _UploadMediaMode.localFile
        ? AiImageInput(localPath: _pickedFile!.path)
        : AiImageInput(remoteUrl: _directUrlController.text.trim());

    final selection = await showAiTagSuggestionsSheet(
      context: context,
      image: image,
      aiTaggerService: aiService,
      settingsRepository: settingsRepo,
      tagDatabaseRepository: widget.tagDatabaseRepository,
      existingTags: _parsedTags.toSet(),
    );
    if (!mounted || selection == null) return;

    if (selection.tags.isNotEmpty) {
      final existing = _parsedTags.toSet();
      final toAdd = selection.tags.where((t) => !existing.contains(t)).toList();
      if (toAdd.isNotEmpty) {
        final current = _tagsController.text.trim();
        _tagsController.text = current.isEmpty
            ? toAdd.join(' ')
            : '$current ${toAdd.join(' ')}';
      }
    }
    if (selection.rating != null) {
      setState(() => _selectedRating = selection.rating);
    }
  }

  Widget _buildTagsSection(ThemeData theme, ColorScheme colors, int tagCount) {
    final tagCountColor = tagCount >= 10 ? colors.primary : colors.error;
    final canRunAi =
        widget.aiTaggerService != null &&
        widget.settingsRepository != null &&
        _hasMedia &&
        !_isUploading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Tags *',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  tagCount >= 10 ? '$tagCount tags' : '$tagCount / 10+',
                  key: const ValueKey('upload_tag_count_label'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tagCountColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget
                        .settingsRepository
                        ?.settings
                        .isSemanticSearchButtonVisible ==
                    true)
                  OutlinedButton.icon(
                    key: const ValueKey('upload_semantic_tags_button'),
                    onPressed: () async {
                      final autocomplete =
                          widget.tagAutocompleteService ??
                          TagAutocompleteService(
                            apiClient: widget.apiClient,
                            tagDatabaseRepository: widget.tagDatabaseRepository,
                          );
                      final existing = _tagsController.text
                          .trim()
                          .split(RegExp(r'\s+'))
                          .where((t) => t.isNotEmpty)
                          .toSet();
                      final selected = await showSemanticTagSearchSheet(
                        context: context,
                        tagAutocompleteService: autocomplete,
                        account: widget.accountRepository.activeAccount,
                        existingTags: existing,
                        title: 'Find Tags by Description',
                        actionLabel: 'Add tags',
                      );
                      if (!mounted || selected == null || selected.isEmpty) {
                        return;
                      }
                      appendTagsToController(_tagsController, selected);
                      setState(() {});
                    },
                    icon: const Icon(Icons.manage_search_rounded, size: 16),
                    label: const Text('Find Tags'),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('upload_preview_tags_button'),
                  onPressed:
                      (_isUploading ||
                          _activeAccount == null ||
                          _parsedTags.isEmpty)
                      ? null
                      : _openPreviewTags,
                  icon: const Icon(Icons.fact_check_outlined, size: 16),
                  label: const Text('Preview tags'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('upload_related_tags_button'),
                  onPressed: (_isUploading || _activeAccount == null)
                      ? null
                      : _openRelatedTags,
                  icon: const Icon(Icons.hub_outlined, size: 16),
                  label: const Text('Related tags'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('upload_find_artist_by_url_button'),
                  onPressed: (_isUploading || _activeAccount == null)
                      ? null
                      : _openFindArtistByUrl,
                  icon: const Icon(Icons.person_search_outlined, size: 16),
                  label: const Text('Find artist by URL'),
                ),
                if (widget.aiTaggerService != null &&
                    widget.settingsRepository != null)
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
                        key: const ValueKey('upload_ai_suggest_tags_button'),
                        onPressed: canRunAi ? _openAiTagSuggestions : null,
                        icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                        label: const Text('AI Suggest'),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('upload_tags_input'),
          controller: _tagsController,
          minLines: 3,
          maxLines: 6,
          keyboardType: TextInputType.multiline,
          decoration: const InputDecoration(
            hintText: 'artist_name solo fox forest smiling outside ...',
            border: OutlineInputBorder(),
          ),
        ),
        if (_uploadTagsPreset != null && !_uploadTagsPreset!.isEmpty)
          _buildUploadTagsPresetStrip(theme, colors, _uploadTagsPreset!),
        if (_avoidPostingMatches.isNotEmpty) ...[
          const SizedBox(height: 8),
          AvoidPostingBanner(
            matches: _avoidPostingMatches,
            detailsByTag: _avoidPostingDetails.detailsByTag,
            onRemoveTag: _isUploading ? null : _removeAvoidPostingTag,
            keyPrefix: 'upload_avoid_posting',
          ),
        ],
        if (_tagSuggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final suggestion in _tagSuggestions)
                ActionChip(
                  key: ValueKey('upload_tag_suggestion_${suggestion.name}'),
                  label: Text(
                    '${suggestion.name} (${suggestion.formattedPostCount})',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tagCategoryColor(
                        suggestion.tagCategory,
                        theme.brightness,
                      ),
                    ),
                  ),
                  onPressed: () => _applyTagSuggestion(suggestion),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildUploadTagsPresetStrip(
    ThemeData theme,
    ColorScheme colors,
    UserUploadTagsPreset preset,
  ) {
    final existing = _parsedTags.toSet();
    final combined = <({String tag, bool isFavorite})>[
      for (final t in preset.uploadTags) (tag: t, isFavorite: true),
      for (final t in preset.recentTags)
        if (!preset.uploadTags.contains(t)) (tag: t, isFavorite: false),
    ];
    if (combined.isEmpty) return const SizedBox.shrink();

    return Padding(
      key: const ValueKey('upload_tags_preset_strip'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: InkWell(
              key: const ValueKey('upload_tags_preset_toggle'),
              borderRadius: BorderRadius.circular(8),
              onTap: () =>
                  setState(() => _uploadTagsExpanded = !_uploadTagsExpanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.bookmarks_outlined,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Quick upload tags (${combined.length})',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      _uploadTagsExpanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_uploadTagsExpanded) ...[
            const SizedBox(height: 8),
            ListingFilterChipStrip<String>.chips(
              chips: [
                for (final entry in combined)
                  FilterChip(
                    key: ValueKey('upload_preset_tag_${entry.tag}'),
                    avatar: entry.isFavorite
                        ? Icon(
                            Icons.star_outline_rounded,
                            size: 16,
                            color: colors.primary,
                          )
                        : null,
                    label: Text(entry.tag),
                    selected: existing.contains(entry.tag),
                    onSelected: _isUploading
                        ? null
                        : (_) {
                            if (!existing.contains(entry.tag)) {
                              appendTagsToController(_tagsController, [
                                entry.tag,
                              ]);
                              setState(() {});
                            }
                          },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStickySubmitBar(ThemeData theme, ColorScheme colors) {
    final missingHint = _missingRequirementsHint();

    return Material(
      color: colors.surfaceContainerLow,
      surfaceTintColor: colors.surfaceTint,
      elevation: 2,
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isUploading) ...[
                    LinearProgressIndicator(
                      value: _uploadProgress,
                      minHeight: 4,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _uploadStatusLabel,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              _uploadCancelToken?.cancel('Cancelled by user'),
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                  ] else ...[
                    FilledButton.icon(
                      key: const ValueKey('upload_submit_button'),
                      onPressed: _canSubmit ? _submitUpload : null,
                      icon: const Icon(Icons.cloud_upload_rounded),
                      label: const Text('Upload Post'),
                    ),
                    if (missingHint.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        missingHint,
                        key: const ValueKey('upload_missing_hint'),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: _hasBlockedAvoidPosting
                              ? colors.error
                              : colors.onSurfaceVariant,
                          fontWeight: _hasBlockedAvoidPosting
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUploadResultCard(
    ThemeData theme,
    ColorScheme colors,
    PostUploadResponse result,
  ) {
    if (result.success) {
      return Card(
        key: const ValueKey('upload_success_card'),
        elevation: 0,
        color: colors.secondaryContainer.withValues(alpha: 0.7),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    color: colors.onSecondaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      result.postId != null
                          ? 'Upload complete! Created Post #${result.postId}.'
                          : 'Upload submitted! Processing on server (Upload #${result.uploadId ?? ''}).',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colors.onSecondaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (result.postId != null)
                    FilledButton.tonalIcon(
                      key: const ValueKey('upload_open_post_button'),
                      onPressed: () => _openPost(result.postId!),
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: Text('View Post #${result.postId}'),
                    ),
                  OutlinedButton(
                    onPressed: _resetForAnotherUpload,
                    child: const Text('Upload another'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final detailText = result.isDuplicate && result.postId != null
        ? 'Duplicate post: this file already exists as Post #${result.postId}.'
        : (result.message ??
              result.reason ??
              'Upload was rejected by the server.');

    return Card(
      key: const ValueKey('upload_rejected_card'),
      elevation: 0,
      color: colors.errorContainer.withValues(alpha: 0.7),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline, color: colors.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    detailText,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
            if (result.postId != null) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('upload_open_duplicate_button'),
                  onPressed: () => _openPost(result.postId!),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text('View Post #${result.postId}'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInlineBanner({
    Key? key,
    required ThemeData theme,
    required ColorScheme colors,
    required bool isError,
    required IconData icon,
    required String text,
  }) {
    return ExpressiveBannerCard(
      key: key,
      tone: isError
          ? ExpressiveBannerTone.error
          : ExpressiveBannerTone.secondary,
      icon: icon,
      message: text,
    );
  }

  Future<String?> _showFilePathDialog(BuildContext context) async {
    var draft = '';
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => ExpressiveDialog(
        icon: Icons.folder_open_outlined,
        title: 'Select local file path',
        content: TextField(
          key: const ValueKey('upload_file_path_dialog_input'),
          autofocus: true,
          onChanged: (value) => draft = value,
          decoration: const InputDecoration(
            labelText: 'File path',
            hintText: '/path/to/image.png',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('upload_file_path_dialog_save'),
            onPressed: () => Navigator.of(dialogContext).pop(draft),
            child: const Text('Select'),
          ),
        ],
      ),
    );
  }
}
