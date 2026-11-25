import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../../data/storage/app_storage_service.dart';
import '../../data/tags/tag_database_repository.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import '../../data/uploads/post_upload_models.dart';
import '../../data/uploads/upload_url_rules.dart';
import '../post_viewer/tag_category_colors.dart';
import '../tags/semantic_tag_search_sheet.dart';
import '../tags/tag_autocomplete.dart';
import '../tags/tag_colored_text_controller.dart';
import '../tags/tag_preview_and_related_sheets.dart';
import '../widgets/expressive_ui.dart';
import 'avoid_posting_banner.dart';
import 'batch_item_review_screen.dart';
import 'url_fix_banner.dart';

enum BatchPoolMode { none, createNew, appendExisting }

enum BatchItemStatus { pending, uploading, uploaded, duplicate, failed }

/// Mutable state for one queued post in a batch/pool upload.
class BatchQueueItem {
  BatchQueueItem({
    required this.id,
    this.file,
    this.directUrl,
    TextEditingController? extraTagsController,
  }) : extraTagsController = extraTagsController ?? TextEditingController();

  final int id;
  final PickedMediaFile? file;
  String? directUrl;

  final TextEditingController extraTagsController;
  final TextEditingController extraSourcesController = TextEditingController();
  final TextEditingController descriptionController = TextEditingController();
  final TextEditingController parentIdController = TextEditingController();

  String? ratingOverride;
  bool expanded = false;

  // Per-post IQDB duplicate check state
  bool checkingIqdb = false;
  List<IqdbMatch>? iqdbMatches;
  String? iqdbError;

  BatchItemStatus status = BatchItemStatus.pending;
  double? progress;
  int? postId;
  int? uploadId;
  String? message;

  String get displayName {
    if (file != null) return file!.name;
    final url = directUrl ?? '';
    final uri = Uri.tryParse(url);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final last = uri.pathSegments.last.trim();
      if (last.isNotEmpty) return last;
    }
    return url;
  }

  String get sortKey => file?.name ?? directUrl ?? '';

  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    extraTagsController.dispose();
    extraSourcesController.dispose();
    descriptionController.dispose();
    parentIdController.dispose();
  }
}

/// Batch / Pool upload workflow embedded inside [UploadPostScreen].
///
/// Supports picking multiple local files or direct URLs, sharing common tags /
/// rating / sources / description across all posts, per-post tag additions and
/// `-tag` exclusions, natural numeric sorting (`page_1`, `page_2`, `page_10`),
/// manual reordering, sequential rate-limited uploading, and automatic creation
/// or appending of an e621/e926 Pool in exact queue order.
class BatchUploadSection extends StatefulWidget {
  const BatchUploadSection({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    required this.storageService,
    required this.guidelinesAcknowledged,
    this.settingsRepository,
    this.permissionsController,
    this.tagDatabaseRepository,
    this.tagAutocompleteService,
    this.aiTaggerService,
    this.uploadLimit,
    this.onOpenPost,
    this.onBatchCompleted,
    this.autocompleteDebounce = const Duration(milliseconds: 220),
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final AppStorageService storageService;
  final bool guidelinesAcknowledged;
  final SettingsRepository? settingsRepository;
  final UserPermissionsController? permissionsController;
  final TagDatabaseRepository? tagDatabaseRepository;
  final TagAutocompleteService? tagAutocompleteService;
  final AiTaggerService? aiTaggerService;
  final UserUploadLimit? uploadLimit;
  final Future<void> Function(int postId, PostSummary? summary)? onOpenPost;
  final VoidCallback? onBatchCompleted;
  final Duration autocompleteDebounce;

  @override
  State<BatchUploadSection> createState() => _BatchUploadSectionState();
}

class _BatchUploadSectionState extends State<BatchUploadSection> {
  late final TagColoredTextController _sharedTagsController;
  final _sharedSourcesController = TextEditingController();
  final _sharedDescriptionController = TextEditingController();
  late final TagColoredTextController _lockedTagsController;

  final _newPoolNameController = TextEditingController();
  final _newPoolDescriptionController = TextEditingController();
  final _existingPoolIdController = TextEditingController();

  final List<BatchQueueItem> _items = [];
  final List<BatchQueueItem> _pendingDisposeItems = [];
  int _nextItemId = 1;
  String? _lastAccountKey;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  String? _sharedRating;
  bool _linkParentChain = false;
  bool _asPending = false;
  bool _lockedRating = false;

  BatchPoolMode _poolMode = BatchPoolMode.none;
  String _newPoolCategory = 'series';
  bool _includeDuplicatesInPool = true;

  bool _lookingUpPool = false;
  PoolSummary? _resolvedExistingPool;
  String? _existingPoolError;

  // Shared & per-item tag autocomplete
  Timer? _autocompleteTimer;
  CancelToken? _autocompleteCancelToken;
  List<TagSuggestion> _sharedTagSuggestions = const [];
  int? _activeItemSuggestionId;
  List<TagSuggestion> _itemTagSuggestions = const [];

  // Silent Avoid Posting / Conditional DNP details cache
  late final AvoidPostingDetailsFetcher _avoidPostingDetails;

  // Batch upload execution state
  bool _isUploading = false;
  bool _cancelled = false;
  int _activeUploadIndex = -1;
  String _activeUploadStatus = '';
  CancelToken? _activeCancelToken;

  bool _hasRunBatch = false;
  PoolSummary? _completedPool;
  int _postsAddedToPool = 0;
  String? _poolStepError;

  SiteAccount? get _activeAccount => widget.accountRepository.activeAccount;

  bool get _isSignedIn => _activeAccount != null && !_activeAccount!.isAnonymous;

  bool get _isStaff =>
      widget.permissionsController?.permissions.isStaff == true;

  TagColoredTextController _createTagController() {
    return TagColoredTextController(
      tagDatabaseRepository: widget.tagDatabaseRepository,
      tagAutocompleteService: widget.tagAutocompleteService,
      apiClient: widget.apiClient,
      accountProvider: () => _activeAccount,
    );
  }

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _sharedTagsController = _createTagController();
    _lockedTagsController = _createTagController();
    _avoidPostingDetails = AvoidPostingDetailsFetcher(
      apiClient: widget.apiClient,
    );
    widget.tagDatabaseRepository?.addListener(_onFormChanged);
    _sharedTagsController.addListener(_onSharedTagsChanged);
    _sharedSourcesController.addListener(_onFormChanged);
    _newPoolNameController.addListener(_onFormChanged);
    _existingPoolIdController.addListener(_onExistingPoolIdChanged);
  }

  @override
  void didUpdateWidget(covariant BatchUploadSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _autocompleteTimer?.cancel();
    _autocompleteCancelToken?.cancel('Account changed');
    if (mounted) {
      setState(() {
        _resolvedExistingPool = null;
        _existingPoolError = null;
        _sharedTagSuggestions = const [];
        _activeItemSuggestionId = null;
        _itemTagSuggestions = const [];
      });
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _autocompleteTimer?.cancel();
    _autocompleteCancelToken?.cancel('Disposed');
    _avoidPostingDetails.dispose();
    _activeCancelToken?.cancel('Disposed');
    widget.tagDatabaseRepository?.removeListener(_onFormChanged);
    _sharedTagsController.removeListener(_onSharedTagsChanged);
    _sharedSourcesController.removeListener(_onFormChanged);
    _newPoolNameController.removeListener(_onFormChanged);
    _existingPoolIdController.removeListener(_onExistingPoolIdChanged);
    _sharedTagsController.dispose();
    _sharedSourcesController.dispose();
    _sharedDescriptionController.dispose();
    _lockedTagsController.dispose();
    _newPoolNameController.dispose();
    _newPoolDescriptionController.dispose();
    _existingPoolIdController.dispose();
    for (final item in _items) {
      item.dispose();
    }
    for (final item in _pendingDisposeItems) {
      item.dispose();
    }
    _pendingDisposeItems.clear();
    super.dispose();
  }

  void _onFormChanged() {
    if (mounted) setState(() {});
  }

  void _onExistingPoolIdChanged() {
    if (_resolvedExistingPool != null || _existingPoolError != null) {
      _resolvedExistingPool = null;
      _existingPoolError = null;
    }
    if (mounted) setState(() {});
  }

  void _onSharedTagsChanged() {
    setState(() {});
    _scheduleAutocomplete(controller: _sharedTagsController, itemId: null);
  }

  void _onItemTagsChanged(BatchQueueItem item) {
    setState(() {});
    _scheduleAutocomplete(controller: item.extraTagsController, itemId: item.id);
  }

  void _scheduleAutocomplete({
    required TextEditingController controller,
    required int? itemId,
  }) {
    _autocompleteTimer?.cancel();
    final service = widget.tagAutocompleteService;
    final account = _activeAccount;
    if (service == null || account == null) return;

    final token = extractCursorToken(
      controller.text,
      controller.selection.baseOffset,
    );
    if (token == null || token.cleanWord.length < 2) {
      if (itemId == null && _sharedTagSuggestions.isNotEmpty) {
        setState(() => _sharedTagSuggestions = const []);
      } else if (itemId != null && _itemTagSuggestions.isNotEmpty) {
        setState(() {
          _activeItemSuggestionId = null;
          _itemTagSuggestions = const [];
        });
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
        setState(() {
          if (itemId == null) {
            _sharedTagSuggestions = results;
          } else {
            _activeItemSuggestionId = itemId;
            _itemTagSuggestions = results;
          }
        });
      } catch (_) {
        // Ignore transient autocomplete errors.
      }
    });
  }

  void _applySharedSuggestion(TagSuggestion suggestion) {
    _sharedTagsController.value = replaceCursorToken(
      _sharedTagsController.value,
      suggestion.name,
    );
    setState(() => _sharedTagSuggestions = const []);
  }

  void _applyItemSuggestion(BatchQueueItem item, TagSuggestion suggestion) {
    item.extraTagsController.value = replaceCursorToken(
      item.extraTagsController.value,
      suggestion.name,
    );
    setState(() {
      _activeItemSuggestionId = null;
      _itemTagSuggestions = const [];
    });
  }

  String? _effectiveRatingFor(BatchQueueItem item) =>
      item.ratingOverride ?? _sharedRating;

  List<String> _effectiveTagListFor(BatchQueueItem item) =>
      mergeUploadTagList(
        _sharedTagsController.text,
        item.extraTagsController.text,
      );

  String _effectiveSourcesFor(BatchQueueItem item) => mergeUploadSources(
    _sharedSourcesController.text,
    item.extraSourcesController.text,
  );

  String _effectiveDescriptionFor(BatchQueueItem item) {
    final own = item.descriptionController.text.trim();
    if (own.isNotEmpty) return own;
    return _sharedDescriptionController.text.trim();
  }

  bool _isItemReady(BatchQueueItem item) {
    if (item.status == BatchItemStatus.uploaded ||
        item.status == BatchItemStatus.duplicate) {
      return true;
    }
    return _effectiveRatingFor(item) != null &&
        _effectiveTagListFor(item).isNotEmpty;
  }

  List<BatchQueueItem> get _pendingOrFailedItems => _items
      .where(
        (i) =>
            i.status == BatchItemStatus.pending ||
            i.status == BatchItemStatus.failed,
      )
      .toList(growable: false);

  List<AvoidPostingMatch> _checkAvoidPostingsForTags(Iterable<String> tags) {
    final repo = widget.tagDatabaseRepository;
    if (repo == null) return const [];
    final matches = repo.checkAvoidPostingsLocal(tags);
    if (matches.isNotEmpty) {
      _avoidPostingDetails.ensureFetched(
        account: _activeAccount,
        matches: matches,
        onUpdated: () {
          if (mounted) setState(() {});
        },
      );
    }
    return matches;
  }

  List<AvoidPostingMatch> _sharedAvoidPostingMatches() =>
      _checkAvoidPostingsForTags(
        mergeUploadTagList(_sharedTagsController.text, ''),
      );

  List<AvoidPostingMatch> _itemAvoidPostingMatches(BatchQueueItem item) =>
      _checkAvoidPostingsForTags(_effectiveTagListFor(item));

  List<BatchQueueItem> get _blockedPendingItems => _pendingOrFailedItems
      .where((i) => _itemAvoidPostingMatches(i).any((m) => m.isBlocked))
      .toList(growable: false);

  void _removeAvoidPostingFromShared(AvoidPostingMatch match) {
    removeAvoidPostingMatchFromController(_sharedTagsController, match);
  }

  void _removeAvoidPostingFromItem(
    BatchQueueItem item,
    AvoidPostingMatch match,
  ) {
    final changedOwn = removeAvoidPostingMatchFromController(
      item.extraTagsController,
      match,
    );
    if (!changedOwn) {
      removeAvoidPostingMatchFromController(_sharedTagsController, match);
    }
    if (mounted) setState(() {});
  }

  bool get _poolConfigValid {
    return switch (_poolMode) {
      BatchPoolMode.none => true,
      BatchPoolMode.createNew => _newPoolNameController.text.trim().isNotEmpty,
      BatchPoolMode.appendExisting =>
        int.tryParse(_existingPoolIdController.text.trim()) != null &&
            int.parse(_existingPoolIdController.text.trim()) > 0,
    };
  }

  bool get _canStartBatch =>
      !_isUploading &&
      _isSignedIn &&
      widget.guidelinesAcknowledged &&
      _pendingOrFailedItems.isNotEmpty &&
      _pendingOrFailedItems.every(_isItemReady) &&
      _blockedPendingItems.isEmpty &&
      _poolConfigValid;

  String _missingRequirementsHint() {
    final missing = <String>[];
    if (!_isSignedIn) missing.add('sign in');
    if (!widget.guidelinesAcknowledged) missing.add('acknowledge guidelines');
    if (_items.isEmpty) {
      missing.add('add files or URLs');
    } else if (_pendingOrFailedItems.isEmpty) {
      return '';
    } else {
      final missingRatingCount = _pendingOrFailedItems
          .where((i) => _effectiveRatingFor(i) == null)
          .length;
      final missingTagsCount = _pendingOrFailedItems
          .where((i) => _effectiveTagListFor(i).isEmpty)
          .length;
      if (missingRatingCount > 0) {
        missing.add('select a rating');
      }
      if (missingTagsCount > 0) {
        missing.add('add tags');
      }
      if (_blockedPendingItems.isNotEmpty) {
        missing.add('remove Avoid Posting tag(s)');
      }
    }
    if (_poolMode == BatchPoolMode.createNew &&
        _newPoolNameController.text.trim().isEmpty) {
      missing.add('enter pool name');
    } else if (_poolMode == BatchPoolMode.appendExisting && !_poolConfigValid) {
      missing.add('enter valid pool ID');
    }
    if (missing.isEmpty) return '';
    return 'Required: ${missing.join(', ')}.';
  }

  Future<void> _addFiles() async {
    if (_isUploading) return;
    if (widget.storageService.supportsNativeFilePicker) {
      try {
        final picked = await widget.storageService.pickMediaFiles();
        if (!mounted || picked.isEmpty) return;
        setState(() {
          for (final file in picked) {
            _items.add(
              BatchQueueItem(
                id: _nextItemId++,
                file: file,
                extraTagsController: _createTagController(),
              ),
            );
          }
        });
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick files: $error')),
        );
      }
      return;
    }

    // Desktop / non-SAF fallback: prompt for one or more local file paths.
    var draftPaths = '';
    final rawPaths = await showDialog<String>(
      context: context,
      builder: (context) => ExpressiveDialog(
        icon: Icons.folder_open_outlined,
        title: 'Add local file paths',
        content: TextField(
          key: const ValueKey('batch_file_paths_dialog_input'),
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          onChanged: (value) => draftPaths = value,
          decoration: const InputDecoration(
            labelText: 'File paths (one per line)',
            hintText: '/path/to/page_01.png\n/path/to/page_02.png',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('batch_file_paths_dialog_add'),
            onPressed: () => Navigator.of(context).pop(draftPaths),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (rawPaths == null || rawPaths.trim().isEmpty || !mounted) return;

    final added = <PickedMediaFile>[];
    var missingCount = 0;
    for (final line in rawPaths.split('\n')) {
      final path = line.trim();
      if (path.isEmpty) continue;
      final file = File(path);
      if (!file.existsSync()) {
        missingCount++;
        continue;
      }
      final stat = file.statSync();
      added.add(
        PickedMediaFile(
          path: file.path,
          name: file.uri.pathSegments.isNotEmpty
              ? file.uri.pathSegments.last
              : file.path,
          sizeBytes: stat.size,
        ),
      );
    }

    if (added.isNotEmpty) {
      setState(() {
        for (final file in added) {
          _items.add(
            BatchQueueItem(
              id: _nextItemId++,
              file: file,
              extraTagsController: _createTagController(),
            ),
          );
        }
      });
    }
    if (missingCount > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Skipped $missingCount path(s) that were not found.'),
        ),
      );
    }
  }

  Future<void> _addDirectUrls() async {
    if (_isUploading) return;
    var draftUrls = '';
    final raw = await showDialog<String>(
      context: context,
      builder: (context) => ExpressiveDialog(
        icon: Icons.add_link_rounded,
        title: 'Add direct URLs',
        content: TextField(
          key: const ValueKey('batch_urls_dialog_input'),
          autofocus: true,
          minLines: 4,
          maxLines: 10,
          keyboardType: TextInputType.multiline,
          onChanged: (value) => draftUrls = value,
          decoration: const InputDecoration(
            labelText: 'Direct image/video URLs (one per line)',
            hintText:
                'https://example.com/comic_01.png\nhttps://example.com/comic_02.png',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('batch_urls_dialog_add'),
            onPressed: () => Navigator.of(context).pop(draftUrls),
            child: const Text('Add URLs'),
          ),
        ],
      ),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;

    final urls = raw
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    if (urls.isEmpty) return;

    setState(() {
      for (final url in urls) {
        _items.add(
          BatchQueueItem(
            id: _nextItemId++,
            directUrl: url,
            extraTagsController: _createTagController(),
          ),
        );
      }
    });
  }

  void _sortItemsNaturally() {
    if (_isUploading || _items.length < 2) return;
    setState(() {
      _items.sort((a, b) => compareNaturalStrings(a.sortKey, b.sortKey));
    });
  }

  void _moveItem(int index, int delta) {
    if (_isUploading) return;
    final target = index + delta;
    if (target < 0 || target >= _items.length) return;
    setState(() {
      final item = _items.removeAt(index);
      _items.insert(target, item);
    });
  }

  void _removeItem(int index) {
    if (_isUploading) return;
    final removed = _items[index];
    _pendingDisposeItems.add(removed);
    setState(() {
      _items.removeAt(index);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingDisposeItems.remove(removed);
      removed.dispose();
    });
  }

  void _clearQueue() {
    if (_isUploading) return;
    final toDispose = List<BatchQueueItem>.of(_items);
    _pendingDisposeItems.addAll(toDispose);
    setState(() {
      _items.clear();
      _hasRunBatch = false;
      _completedPool = null;
      _postsAddedToPool = 0;
      _poolStepError = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final item in toDispose) {
        _pendingDisposeItems.remove(item);
        item.dispose();
      }
    });
  }

  void _copySharedTagsIntoItems() {
    final shared = _sharedTagsController.text.trim();
    if (shared.isEmpty || _items.isEmpty || _isUploading) return;
    setState(() {
      for (final item in _items) {
        final merged = mergeUploadTags(shared, item.extraTagsController.text);
        item.extraTagsController.text = merged;
      }
      _sharedTagsController.clear();
      _sharedTagSuggestions = const [];
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Copied shared tags into every post so you can edit each independently.',
        ),
      ),
    );
  }

  Future<void> _checkItemIqdb(BatchQueueItem item) async {
    final account = _activeAccount;
    if (account == null || item.checkingIqdb) return;
    setState(() {
      item.checkingIqdb = true;
      item.iqdbError = null;
      item.iqdbMatches = null;
    });
    try {
      final matches = await widget.apiClient.queryIqdb(
        account: account,
        filePath: item.file?.path,
        fileName: item.file?.name,
        url: item.directUrl,
      );
      if (!mounted) return;
      setState(() {
        item.checkingIqdb = false;
        item.iqdbMatches = matches;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        item.checkingIqdb = false;
        item.iqdbError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        item.checkingIqdb = false;
        item.iqdbError = 'IQDB duplicate check failed.';
      });
    }
  }

  Future<void> _openReviewScreen({int initialIndex = 0}) async {
    if (_items.isEmpty || _isUploading) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BatchItemReviewScreen(
          items: _items,
          initialIndex: initialIndex,
          sharedTags: _sharedTagsController.text,
          sharedRating: _sharedRating,
          account: _activeAccount,
          apiClient: widget.apiClient,
          onCheckIqdb: _checkItemIqdb,
          onMoveItem: _moveItem,
          onRemoveItem: _removeItem,
          onChanged: () {
            if (mounted) setState(() {});
          },
          tagAutocompleteService: widget.tagAutocompleteService,
          aiTaggerService: widget.aiTaggerService,
          settingsRepository: widget.settingsRepository,
          tagDatabaseRepository: widget.tagDatabaseRepository,
          onOpenPost: widget.onOpenPost,
          autocompleteDebounce: widget.autocompleteDebounce,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _lookupExistingPool() async {
    final account = _activeAccount;
    if (account == null) return;
    final poolId = int.tryParse(_existingPoolIdController.text.trim());
    if (poolId == null || poolId <= 0) {
      setState(() => _existingPoolError = 'Enter a valid numeric pool ID.');
      return;
    }

    setState(() {
      _lookingUpPool = true;
      _existingPoolError = null;
      _resolvedExistingPool = null;
    });

    try {
      final pool = await widget.apiClient.fetchPool(
        account: account,
        poolId: poolId,
      );
      if (!mounted) return;
      setState(() {
        _lookingUpPool = false;
        _resolvedExistingPool = pool;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _lookingUpPool = false;
        _existingPoolError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _lookingUpPool = false;
        _existingPoolError = 'Could not load pool #$poolId.';
      });
    }
  }

  Future<void> _showPoolSearchDialog() async {
    final account = _activeAccount;
    if (account == null) return;
    var queryDraft = '';
    var searching = false;
    var results = <PoolSummary>[];
    String? searchError;

    final selected = await showDialog<PoolSummary>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> runSearch() async {
            final q = queryDraft.trim();
            if (q.isEmpty || searching) return;
            setDialogState(() {
              searching = true;
              searchError = null;
            });
            try {
              final pools = await widget.apiClient.searchPools(
                account: account,
                nameMatches: q,
                limit: 12,
              );
              if (!dialogContext.mounted) return;
              setDialogState(() {
                searching = false;
                results = pools;
              });
            } on ApiException catch (error) {
              if (!dialogContext.mounted) return;
              setDialogState(() {
                searching = false;
                searchError = error.message;
              });
            } catch (_) {
              if (!dialogContext.mounted) return;
              setDialogState(() {
                searching = false;
                searchError = 'Pool search failed.';
              });
            }
          }

          final theme = Theme.of(context);
          final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
          return ExpressiveDialog(
            icon: Icons.collections_bookmark_outlined,
            title: 'Find Existing Pool',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final input = TextField(
                    key: const ValueKey('batch_pool_search_input'),
                    autofocus: true,
                    onChanged: (value) => queryDraft = value,
                    decoration: const InputDecoration(
                      labelText: 'Pool name',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => runSearch(),
                  );
                  final searchButton = FilledButton.tonal(
                    key: const ValueKey('batch_pool_search_submit'),
                    onPressed: searching ? null : runSearch,
                    child: const Text('Search'),
                  );

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (constraints.maxWidth >= 240 && textScale < 1.5)
                        Row(
                          children: [
                            Expanded(child: input),
                            const SizedBox(width: 8),
                            searchButton,
                          ],
                        )
                      else ...[
                        input,
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: searchButton,
                        ),
                      ],
                      if (searching) ...[
                        const SizedBox(height: 12),
                        const LinearProgressIndicator(minHeight: 4),
                      ],
                      if (searchError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          searchError!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      if (results.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        for (final pool in results)
                          ListTile(
                            title: Text(pool.displayName),
                            subtitle: Text(
                              'Pool #${pool.id} • ${pool.effectivePostCount} posts • ${pool.category}',
                            ),
                            onTap: () => Navigator.of(dialogContext).pop(pool),
                          ),
                      ],
                    ],
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );

    if (selected != null && mounted) {
      setState(() {
        _existingPoolIdController.text = '${selected.id}';
        _resolvedExistingPool = selected;
        _existingPoolError = null;
      });
    }
  }

  Future<void> _startBatchUpload() async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous || !_canStartBatch) return;

    setState(() {
      _isUploading = true;
      _cancelled = false;
      _hasRunBatch = true;
      _activeUploadIndex = -1;
      _activeUploadStatus = 'Starting batch upload…';
      _poolStepError = null;
    });

    int? firstUploadedPostId;
    for (final existing in _items) {
      if (existing.postId != null &&
          (existing.status == BatchItemStatus.uploaded ||
              existing.status == BatchItemStatus.duplicate)) {
        firstUploadedPostId ??= existing.postId;
      }
    }

    for (var i = 0; i < _items.length; i++) {
      if (_cancelled || !mounted) break;
      final item = _items[i];
      if (item.status == BatchItemStatus.uploaded ||
          item.status == BatchItemStatus.duplicate) {
        continue;
      }

      final rating = _effectiveRatingFor(item);
      final tagString = _effectiveTagListFor(item).join(' ');
      if (rating == null || tagString.isEmpty) {
        setState(() {
          item.status = BatchItemStatus.failed;
          item.message = 'Missing rating or tags.';
        });
        continue;
      }

      final explicitParent = int.tryParse(item.parentIdController.text.trim());
      final resolvedParent =
          explicitParent ?? (_linkParentChain ? firstUploadedPostId : null);

      final cancelToken = CancelToken();
      _activeCancelToken = cancelToken;

      setState(() {
        _activeUploadIndex = i;
        item.status = BatchItemStatus.uploading;
        item.progress = null;
        item.message = null;
        _activeUploadStatus =
            'Uploading ${i + 1} of ${_items.length}: ${item.displayName}';
      });

      try {
        final response = await widget.apiClient.uploadPost(
          account: account,
          request: PostUploadRequest(
            filePath: item.file?.path,
            fileName: item.file?.name,
            directUrl: item.directUrl,
            tagString: tagString,
            rating: rating,
            source: _effectiveSourcesFor(item),
            description: _effectiveDescriptionFor(item),
            parentId: resolvedParent,
            asPending: _asPending,
            lockedRating: _isStaff && _lockedRating ? true : null,
            lockedTags: _isStaff && _lockedTagsController.text.trim().isNotEmpty
                ? _lockedTagsController.text.trim()
                : null,
          ),
          cancelToken: cancelToken,
          onSendProgress: (progress) {
            if (!mounted) return;
            setState(() => item.progress = progress);
          },
        );

        if (!mounted) return;

        if (response.success) {
          var postId = response.postId;
          if (postId == null && response.uploadId != null) {
            postId = await _pollItemUploadCompletion(
              account: account,
              uploadId: response.uploadId!,
              cancelToken: cancelToken,
            );
          }
          if (!mounted) return;
          setState(() {
            item.status = BatchItemStatus.uploaded;
            item.postId = postId;
            item.uploadId = response.uploadId;
            item.progress = 1.0;
            item.message = postId != null
                ? 'Created Post #$postId'
                : 'Upload queued (#${response.uploadId ?? ''})';
          });
          if (postId != null) {
            firstUploadedPostId ??= postId;
          }
        } else if (response.isDuplicate) {
          setState(() {
            item.status = BatchItemStatus.duplicate;
            item.postId = response.postId;
            item.message = response.postId != null
                ? 'Duplicate of Post #${response.postId}'
                : (response.message ?? 'Duplicate post');
          });
          if (response.postId != null) {
            firstUploadedPostId ??= response.postId;
          }
        } else {
          setState(() {
            item.status = BatchItemStatus.failed;
            item.message =
                response.message ?? response.reason ?? 'Rejected by server.';
          });
        }
      } on ApiException catch (error) {
        if (!mounted) return;
        if (error.isCancelled) {
          setState(() {
            item.status = BatchItemStatus.pending;
            item.progress = null;
          });
          break;
        }
        setState(() {
          item.status = BatchItemStatus.failed;
          item.message = error.message;
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          item.status = BatchItemStatus.failed;
          item.message = 'Upload failed: $error';
        });
      }
    }

    _activeCancelToken = null;

    // Step 2: Optionally create or append to Pool in exact queue order.
    if (!_cancelled && mounted && _poolMode != BatchPoolMode.none) {
      await _applyPoolStep(account);
    }

    if (mounted) {
      setState(() {
        _isUploading = false;
        _activeUploadIndex = -1;
        _activeUploadStatus = _cancelled ? 'Batch upload cancelled.' : '';
      });
      widget.onBatchCompleted?.call();
    }
  }

  List<int> _collectPostIdsForPool() {
    final ids = <int>[];
    final seen = <int>{};
    for (final item in _items) {
      final postId = item.postId;
      if (postId == null || postId <= 0) continue;
      final eligible =
          item.status == BatchItemStatus.uploaded ||
          (_includeDuplicatesInPool &&
              item.status == BatchItemStatus.duplicate);
      if (eligible && seen.add(postId)) {
        ids.add(postId);
      }
    }
    return ids;
  }

  Future<void> _applyPoolStep(SiteAccount account) async {
    final postIds = _collectPostIdsForPool();
    if (postIds.isEmpty) {
      setState(() {
        _poolStepError = 'No uploaded post IDs available to add to pool.';
      });
      return;
    }

    setState(() {
      _poolStepError = null;
      _activeUploadStatus = _poolMode == BatchPoolMode.createNew
          ? 'Creating pool with ${postIds.length} post(s)…'
          : 'Adding ${postIds.length} post(s) to pool…';
    });

    try {
      if (_poolMode == BatchPoolMode.createNew) {
        final created = await widget.apiClient.createPool(
          account: account,
          name: _newPoolNameController.text.trim(),
          description: _newPoolDescriptionController.text.trim(),
          category: _newPoolCategory,
          postIds: postIds,
        );
        if (!mounted) return;
        setState(() {
          _completedPool = created;
          _postsAddedToPool = postIds.length;
        });
      } else if (_poolMode == BatchPoolMode.appendExisting) {
        final poolId = int.parse(_existingPoolIdController.text.trim());
        PoolSummary? latestPool = _resolvedExistingPool;
        var addedCount = 0;
        for (final postId in postIds) {
          if (_cancelled || !mounted) break;
          final updated = await widget.apiClient.addPostToPool(
            account: account,
            poolId: poolId,
            postId: postId,
          );
          if (updated != null) latestPool = updated;
          addedCount++;
        }
        if (!mounted) return;
        setState(() {
          _completedPool =
              latestPool ??
              PoolSummary(
                id: poolId,
                name: 'Pool #$poolId',
                postCount: addedCount,
              );
          _postsAddedToPool = addedCount;
        });
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _poolStepError = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _poolStepError = 'Pool update failed: $error');
    }
  }

  Future<void> _retryPoolStep() async {
    final account = _activeAccount;
    if (account == null || account.isAnonymous || _isUploading) return;
    setState(() {
      _isUploading = true;
      _cancelled = false;
    });
    await _applyPoolStep(account);
    if (mounted) {
      setState(() {
        _isUploading = false;
        _activeUploadStatus = '';
      });
    }
  }

  Future<int?> _pollItemUploadCompletion({
    required SiteAccount account,
    required int uploadId,
    required CancelToken cancelToken,
  }) async {
    for (var attempt = 0; attempt < 6; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || cancelToken.isCancelled) return null;
      try {
        final status = await widget.apiClient.fetchUploadStatus(
          account: account,
          uploadId: uploadId,
          cancelToken: cancelToken,
        );
        if (status.isCompleted && status.postId != null) {
          return status.postId;
        }
        if (status.isFailed) return null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  void _cancelBatch() {
    _cancelled = true;
    _activeCancelToken?.cancel('Cancelled by user');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSharedMetadataCard(theme, colors),
        const SizedBox(height: 16),
        _buildPoolAssignmentCard(theme, colors),
        const SizedBox(height: 16),
        _buildQueueCard(theme, colors),
        const SizedBox(height: 16),
        _buildSubmitAndSummarySection(theme, colors),
      ],
    );
  }

  Widget _buildSharedMetadataCard(ThemeData theme, ColorScheme colors) {
    final sharedTagCount = mergeUploadTagList(
      _sharedTagsController.text,
      '',
    ).length;

    return Card(
      key: const ValueKey('batch_shared_metadata_card'),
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
            const AppSectionHeader(
              icon: Icons.tune_rounded,
              title: 'Shared metadata',
            ),
            const SizedBox(height: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Rating', style: theme.textTheme.labelLarge),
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
                        key: ValueKey('batch_shared_rating_${entry.$1}'),
                        label: Text(entry.$2),
                        selected: _sharedRating == entry.$1,
                        onSelected: _isUploading
                            ? null
                            : (selected) {
                                setState(() {
                                  _sharedRating = selected ? entry.$1 : null;
                                });
                              },
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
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
                    Text('Shared tags', style: theme.textTheme.labelLarge),
                    Text(
                      '$sharedTagCount',
                      key: const ValueKey('batch_shared_tag_count'),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.settingsRepository?.settings
                            .isSemanticSearchButtonVisible ==
                        true)
                      OutlinedButton.icon(
                        key: const ValueKey('batch_shared_semantic_tags_button'),
                        onPressed: _isUploading
                            ? null
                            : () async {
                                final autocomplete =
                                    widget.tagAutocompleteService ??
                                    TagAutocompleteService(
                                      apiClient: widget.apiClient,
                                      tagDatabaseRepository:
                                          widget.tagDatabaseRepository,
                                    );
                                final existing = _sharedTagsController.text
                                    .trim()
                                    .split(RegExp(r'\s+'))
                                    .where((t) => t.isNotEmpty)
                                    .toSet();
                                final selected =
                                    await showSemanticTagSearchSheet(
                                  context: context,
                                  tagAutocompleteService: autocomplete,
                                  account:
                                      widget.accountRepository.activeAccount,
                                  existingTags: existing,
                                  title: 'Find Shared Tags by Description',
                                  actionLabel: 'Add tags',
                                );
                                if (!mounted ||
                                    selected == null ||
                                    selected.isEmpty) {
                                  return;
                                }
                                appendTagsToController(
                                  _sharedTagsController,
                                  selected,
                                );
                                setState(() {});
                              },
                        icon: const Icon(Icons.manage_search_rounded, size: 16),
                        label: const Text('Find Tags'),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('batch_shared_preview_tags_button'),
                      onPressed:
                          (_isUploading ||
                              _activeAccount == null ||
                              sharedTagCount == 0)
                          ? null
                          : () async {
                              await showTagPreviewSheet(
                                context: context,
                                toolsApi: TaggerUploaderToolsApi(
                                  widget.apiClient,
                                ),
                                account: _activeAccount!,
                                tags: mergeUploadTagList(
                                  _sharedTagsController.text,
                                  '',
                                ).join(' '),
                              );
                            },
                      icon: const Icon(Icons.fact_check_outlined, size: 16),
                      label: const Text('Preview tags'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('batch_shared_related_tags_button'),
                      onPressed: (_isUploading || _activeAccount == null)
                          ? null
                          : () async {
                              final currentTags = mergeUploadTagList(
                                _sharedTagsController.text,
                                '',
                              );
                              final selected = await showRelatedTagsSheet(
                                context: context,
                                toolsApi: TaggerUploaderToolsApi(
                                  widget.apiClient,
                                ),
                                account: _activeAccount!,
                                query: currentTags.isNotEmpty
                                    ? currentTags.last
                                    : '',
                                existingTags: currentTags.toSet(),
                              );
                              if (!mounted ||
                                  selected == null ||
                                  selected.isEmpty) {
                                return;
                              }
                              appendTagsToController(
                                _sharedTagsController,
                                selected,
                              );
                              setState(() {});
                            },
                      icon: const Icon(Icons.hub_outlined, size: 16),
                      label: const Text('Related tags'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('batch_shared_tags_input'),
              controller: _sharedTagsController,
              enabled: !_isUploading,
              minLines: 2,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                hintText: 'artist_name comic multi_panel character_name …',
                border: OutlineInputBorder(),
              ),
            ),
            Builder(
              builder: (_) {
                final sharedAvoidMatches = _sharedAvoidPostingMatches();
                if (sharedAvoidMatches.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: AvoidPostingBanner(
                    matches: sharedAvoidMatches,
                    detailsByTag: _avoidPostingDetails.detailsByTag,
                    onRemoveTag: _isUploading
                        ? null
                        : _removeAvoidPostingFromShared,
                    keyPrefix: 'batch_shared_avoid_posting',
                  ),
                );
              },
            ),
            if (_sharedTagSuggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final suggestion in _sharedTagSuggestions)
                    ActionChip(
                      key: ValueKey(
                        'batch_shared_tag_suggestion_${suggestion.name}',
                      ),
                      label: Text(
                        '${suggestion.name} (${suggestion.formattedPostCount})',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tagCategoryColor(
                            suggestion.tagCategory,
                            theme.brightness,
                          ),
                        ),
                      ),
                      onPressed: () => _applySharedSuggestion(suggestion),
                    ),
                ],
              ),
            ],
            if (_sharedTagsController.text.trim().isNotEmpty &&
                _items.isNotEmpty) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('batch_copy_shared_to_items_button'),
                  onPressed: _isUploading ? null : _copySharedTagsIntoItems,
                  icon: const Icon(Icons.content_copy_rounded, size: 16),
                  label: const Text('Copy shared tags into every post'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('batch_shared_sources_input'),
              controller: _sharedSourcesController,
              enabled: !_isUploading,
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                labelText: 'Shared sources (optional, one URL per line)',
                hintText: 'https://www.furaffinity.net/gallery/...',
                border: OutlineInputBorder(),
              ),
            ),
            SourceUrlFixesBanner(
              fixes: UploadUrlRuleEngine.evaluateSourceUrls(
                _sharedSourcesController.text,
              ),
              onApplyAll: () {
                final cleaned = UploadUrlRuleEngine.applySourceUrlFixes(
                  _sharedSourcesController.text,
                );
                setState(() => _sharedSourcesController.text = cleaned);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('batch_shared_description_input'),
              controller: _sharedDescriptionController,
              enabled: !_isUploading,
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                labelText: 'Shared description (optional, DText)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              key: const ValueKey('batch_link_parent_chain_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Set first post as parent for rest'),
              value: _linkParentChain,
              onChanged: _isUploading
                  ? null
                  : (v) => setState(() => _linkParentChain = v),
            ),
            SwitchListTile(
              key: const ValueKey('batch_as_pending_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Upload all as pending'),
              value: _asPending,
              onChanged: _isUploading
                  ? null
                  : (v) => setState(() => _asPending = v),
            ),
            if (_isStaff) ...[
              SwitchListTile(
                key: const ValueKey('batch_locked_rating_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Lock rating (Staff)'),
                value: _lockedRating,
                onChanged: _isUploading
                    ? null
                    : (v) => setState(() => _lockedRating = v),
              ),
              TextField(
                key: const ValueKey('batch_locked_tags_input'),
                controller: _lockedTagsController,
                enabled: !_isUploading,
                decoration: const InputDecoration(
                  labelText: 'Locked tags (Staff, optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPoolAssignmentCard(ThemeData theme, ColorScheme colors) {
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    return Card(
      key: const ValueKey('batch_pool_card'),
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
            const AppSectionHeader(
              icon: Icons.collections_bookmark_outlined,
              title: 'Pool assignment',
            ),
            const SizedBox(height: 12),
            KeyedSubtree(
              key: const ValueKey('batch_pool_mode_selector'),
              child: ListingFilterChipStrip<BatchPoolMode>(
                options: const [
                  ListingFilterOption(
                    value: BatchPoolMode.none,
                    label: 'No Pool',
                  ),
                  ListingFilterOption(
                    value: BatchPoolMode.createNew,
                    label: 'New Pool',
                  ),
                  ListingFilterOption(
                    value: BatchPoolMode.appendExisting,
                    label: 'Existing',
                  ),
                ],
                selectedValue: _poolMode,
                onSelected: _isUploading
                    ? (_) {}
                    : (mode) {
                        setState(() {
                          _poolMode = mode;
                          _poolStepError = null;
                        });
                      },
              ),
            ),
            if (_poolMode == BatchPoolMode.createNew) ...[
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('batch_pool_name_input'),
                controller: _newPoolNameController,
                enabled: !_isUploading,
                decoration: const InputDecoration(
                  labelText: 'New pool name',
                  hintText: 'My Comic Chapter 1',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('batch_pool_cat_series'),
                    label: const Text('Series (comic/sequence)'),
                    selected: _newPoolCategory == 'series',
                    onSelected: _isUploading
                        ? null
                        : (_) => setState(() => _newPoolCategory = 'series'),
                  ),
                  ChoiceChip(
                    key: const ValueKey('batch_pool_cat_collection'),
                    label: const Text('Collection (themed set)'),
                    selected: _newPoolCategory == 'collection',
                    onSelected: _isUploading
                        ? null
                        : (_) =>
                            setState(() => _newPoolCategory = 'collection'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('batch_pool_description_input'),
                controller: _newPoolDescriptionController,
                enabled: !_isUploading,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Pool description (optional, DText)',
                  border: OutlineInputBorder(),
                ),
              ),
            ] else if (_poolMode == BatchPoolMode.appendExisting) ...[
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final poolIdInput = TextField(
                    key: const ValueKey('batch_existing_pool_id_input'),
                    controller: _existingPoolIdController,
                    enabled: !_isUploading,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Existing Pool ID',
                      hintText: 'e.g. 12345',
                      border: OutlineInputBorder(),
                    ),
                  );
                  final lookupButton = FilledButton.tonal(
                    key: const ValueKey('batch_lookup_pool_button'),
                    onPressed: _isUploading || _lookingUpPool
                        ? null
                        : _lookupExistingPool,
                    child: Text(_lookingUpPool ? 'Checking…' : 'Lookup'),
                  );

                  if (constraints.maxWidth >= 280 && textScale < 1.5) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: poolIdInput),
                        const SizedBox(width: 8),
                        lookupButton,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      poolIdInput,
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: lookupButton,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('batch_search_pool_button'),
                  onPressed: _isUploading ? null : _showPoolSearchDialog,
                  icon: const Icon(Icons.search, size: 18),
                  label: const Text('Search pools by name'),
                ),
              ),
              if (_resolvedExistingPool != null) ...[
                const SizedBox(height: 4),
                ExpressiveBannerCard(
                  key: const ValueKey('batch_resolved_pool_banner'),
                  tone: ExpressiveBannerTone.success,
                  icon: Icons.collections_bookmark_outlined,
                  message:
                      'Pool #${_resolvedExistingPool!.id}: '
                      '${_resolvedExistingPool!.displayName} '
                      '(${_resolvedExistingPool!.effectivePostCount} posts, '
                      '${_resolvedExistingPool!.category})',
                ),
              ] else if (_existingPoolError != null) ...[
                Text(
                  _existingPoolError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
            ],
            if (_poolMode != BatchPoolMode.none) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const ValueKey('batch_include_duplicates_checkbox'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Include duplicate posts in pool'),
                subtitle: const Text(
                  'If a page was already on e621, still add its existing Post ID in sequence.',
                ),
                value: _includeDuplicatesInPool,
                onChanged: _isUploading
                    ? null
                    : (v) =>
                        setState(() => _includeDuplicatesInPool = v ?? true),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildQueueCard(ThemeData theme, ColorScheme colors) {
    final limit = widget.uploadLimit;
    final exceedsQuota =
        limit != null &&
        !limit.canUploadFree &&
        limit.uploadLimit != null &&
        _pendingOrFailedItems.length > limit.uploadLimit!;

    return Card(
      key: const ValueKey('batch_queue_card'),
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
            KeyedSubtree(
              key: const ValueKey('batch_queue_count_label'),
              child: AppSectionHeader(
                icon: Icons.queue_outlined,
                title: 'Posts queue (${_items.length})',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('batch_add_files_button'),
                  onPressed: _isUploading ? null : _addFiles,
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                  label: const Text('Add Files'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('batch_add_urls_button'),
                  onPressed: _isUploading ? null : _addDirectUrls,
                  icon: const Icon(Icons.add_link_rounded, size: 18),
                  label: const Text('Add URLs'),
                ),
                if (_items.isNotEmpty)
                  FilledButton.tonalIcon(
                    key: const ValueKey('batch_review_one_by_one_button'),
                    onPressed: _isUploading
                        ? null
                        : () => _openReviewScreen(initialIndex: 0),
                    icon: const Icon(Icons.pageview_outlined, size: 18),
                    label: const Text('Review 1-by-1'),
                  ),
                if (_items.length >= 2)
                  OutlinedButton.icon(
                    key: const ValueKey('batch_sort_natural_button'),
                    onPressed: _isUploading ? null : _sortItemsNaturally,
                    icon: const Icon(Icons.sort_by_alpha_rounded, size: 18),
                    label: const Text('Sort A–Z'),
                  ),
                if (_items.isNotEmpty)
                  TextButton.icon(
                    key: const ValueKey('batch_clear_queue_button'),
                    onPressed: _isUploading ? null : _clearQueue,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: const Text('Clear'),
                  ),
              ],
            ),
            if (exceedsQuota) ...[
              const SizedBox(height: 12),
              ExpressiveBannerCard(
                key: const ValueKey('batch_quota_warning'),
                tone: ExpressiveBannerTone.error,
                icon: Icons.warning_amber_rounded,
                message:
                    'Queue has ${_pendingOrFailedItems.length} posts, but your account currently shows ${limit.uploadLimit} remaining upload slot(s).',
              ),
            ],
            const SizedBox(height: 12),
            if (_items.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  vertical: 24,
                  horizontal: 12,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Add multiple local files or paste direct URLs to build your batch. Use the arrow buttons or Sort A–Z to set exact pool order.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              _buildBatchUrlFixesBanner(theme, colors),
              Column(
                children: [
                  for (var i = 0; i < _items.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _buildQueueItemTile(theme, colors, _items[i], i),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBatchUrlFixesBanner(ThemeData theme, ColorScheme colors) {
    final host = _activeAccount?.host;
    final whitelists = host == null
        ? const <UploadWhitelistRule>[]
        : UploadUrlRulesCache.instance.whitelistsFor(host);
    final remoteRules = host == null
        ? const <UploadUrlRewriteRule>[]
        : UploadUrlRulesCache.instance.rewriteRulesFor(host);

    final fixable = <(BatchQueueItem, UrlFixSuggestion)>[];
    for (final item in _items) {
      if (item.directUrl == null ||
          item.status == BatchItemStatus.uploaded ||
          item.status == BatchItemStatus.duplicate) {
        continue;
      }
      final eval = UploadUrlRuleEngine.evaluateDirectUrl(
        item.directUrl!,
        whitelists: whitelists,
        remoteRules: remoteRules,
      );
      if (eval.fixSuggestion != null) {
        fixable.add((item, eval.fixSuggestion!));
      }
    }
    if (fixable.isEmpty) return const SizedBox.shrink();

    final count = fixable.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ExpressiveBannerCard(
        key: const ValueKey('batch_fix_urls_banner'),
        tone: ExpressiveBannerTone.warning,
        icon: Icons.auto_fix_high_rounded,
        title: count == 1
            ? '1 queued URL has a recommended fix'
            : '$count queued URLs have recommended fixes',
        message: fixable.first.$2.reason,
        action: FilledButton.tonal(
          key: const ValueKey('batch_apply_url_fixes_button'),
          onPressed: _isUploading
              ? null
              : () {
                  setState(() {
                    for (final (item, fix) in fixable) {
                      item.directUrl = fix.fixedUrl;
                    }
                  });
                },
          child: Text(count == 1 ? 'Fix URL' : 'Fix all ($count)'),
        ),
      ),
    );
  }

  Widget _buildQueueItemTile(
    ThemeData theme,
    ColorScheme colors,
    BatchQueueItem item,
    int index,
  ) {
    final effectiveRating = _effectiveRatingFor(item);
    final effectiveTags = _effectiveTagListFor(item);
    final itemAvoidMatches =
        item.status == BatchItemStatus.uploaded ||
            item.status == BatchItemStatus.duplicate
        ? const <AvoidPostingMatch>[]
        : _itemAvoidPostingMatches(item);
    final itemBlockedMatches = itemAvoidMatches
        .where((m) => m.isBlocked)
        .toList(growable: false);
    final itemConditionalMatches = itemAvoidMatches
        .where((m) => m.isConditional)
        .toList(growable: false);
    final ratingLabel = switch (effectiveRating) {
      's' => 'Safe',
      'q' => 'Questionable',
      'e' => 'Explicit',
      _ => 'No rating',
    };

    final Color borderColor = itemBlockedMatches.isNotEmpty
        ? colors.error
        : switch (item.status) {
            BatchItemStatus.uploaded => colors.primary,
            BatchItemStatus.duplicate => colors.tertiary,
            BatchItemStatus.failed => colors.error,
            BatchItemStatus.uploading => colors.secondary,
            BatchItemStatus.pending => colors.outlineVariant.withValues(
              alpha: 0.5,
            ),
          };

    return Container(
      key: ValueKey('batch_queue_item_$index'),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _isUploading
                      ? null
                      : () => _openReviewScreen(initialIndex: index),
                  child: _buildItemThumbnail(colors, item, index),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#${index + 1}  ${item.displayName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.file != null ? '${formatFileSize(item.file!.sizeBytes)} • ' : ''}'
                        'Rating: $ratingLabel • '
                        '${effectiveTags.length} tag${effectiveTags.length == 1 ? '' : 's'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: effectiveRating == null || effectiveTags.isEmpty
                              ? colors.error
                              : colors.onSurfaceVariant,
                        ),
                      ),
                      if (itemBlockedMatches.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Avoid Posting (blocked): ${itemBlockedMatches.map((m) => m.canonicalTag).join(', ')}',
                          key: ValueKey('batch_item_dnp_blocked_$index'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ] else if (itemConditionalMatches.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Conditional DNP: ${itemConditionalMatches.map((m) => m.canonicalTag).join(', ')}',
                          key: ValueKey('batch_item_dnp_conditional_$index'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.tertiary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (item.message != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          item.message!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: item.status == BatchItemStatus.failed
                                ? colors.error
                                : colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (item.status == BatchItemStatus.uploading) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: item.progress,
                          minHeight: 4,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 4),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              children: [
                IconButton(
                  key: ValueKey('batch_item_up_$index'),
                  tooltip: 'Move up',
                  onPressed: _isUploading || index == 0
                      ? null
                      : () => _moveItem(index, -1),
                  icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                ),
                IconButton(
                  key: ValueKey('batch_item_down_$index'),
                  tooltip: 'Move down',
                  onPressed: _isUploading || index == _items.length - 1
                      ? null
                      : () => _moveItem(index, 1),
                  icon: const Icon(Icons.arrow_downward_rounded, size: 20),
                ),
                IconButton(
                  key: ValueKey('batch_item_expand_$index'),
                  tooltip: item.expanded
                      ? 'Hide post fields'
                      : 'Edit post tags & overrides',
                  onPressed: () {
                    setState(() => item.expanded = !item.expanded);
                  },
                  icon: Icon(
                    item.expanded
                        ? Icons.expand_less_rounded
                        : Icons.edit_outlined,
                    size: 20,
                  ),
                ),
                IconButton(
                  key: ValueKey('batch_item_remove_$index'),
                  tooltip: 'Remove from batch',
                  onPressed: _isUploading ? null : () => _removeItem(index),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          ),
          if (item.postId != null && widget.onOpenPost != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: ValueKey('batch_item_open_post_$index'),
                  onPressed: () => widget.onOpenPost!(item.postId!, null),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text('View Post #${item.postId}'),
                ),
              ),
            ),
          if (item.expanded) _buildExpandedItemEditor(theme, colors, item, index),
        ],
      ),
    );
  }

  Widget _buildItemThumbnail(
    ColorScheme colors,
    BatchQueueItem item,
    int index,
  ) {
    final file = item.file;
    if (file != null && file.isImage && File(file.path).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(file.path),
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackThumbBox(colors, index),
        ),
      );
    }
    return _fallbackThumbBox(colors, index, isUrl: item.directUrl != null);
  }

  Widget _fallbackThumbBox(
    ColorScheme colors,
    int index, {
    bool isUrl = false,
  }) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        isUrl ? Icons.link_rounded : Icons.insert_drive_file_outlined,
        size: 24,
        color: colors.onSurfaceVariant,
      ),
    );
  }

  Widget _buildExpandedItemEditor(
    ThemeData theme,
    ColorScheme colors,
    BatchQueueItem item,
    int index,
  ) {
    final mergedTags = _effectiveTagListFor(item);
    final showSuggestions =
        _activeItemSuggestionId == item.id && _itemTagSuggestions.isNotEmpty;

    return Container(
      key: ValueKey('batch_item_editor_$index'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: ValueKey('batch_item_review_button_$index'),
                onPressed: _isUploading
                    ? null
                    : () => _openReviewScreen(initialIndex: index),
                icon: const Icon(Icons.open_in_full_rounded, size: 16),
                label: const Text('Full preview & tag'),
              ),
              OutlinedButton.icon(
                key: ValueKey('batch_item_iqdb_button_$index'),
                onPressed: _isUploading || item.checkingIqdb
                    ? null
                    : () => _checkItemIqdb(item),
                icon: item.checkingIqdb
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.image_search_rounded, size: 16),
                label: Text(
                  item.checkingIqdb ? 'Checking IQDB…' : 'Check IQDB',
                ),
              ),
            ],
          ),
          if (item.iqdbError != null) ...[
            const SizedBox(height: 8),
            Text(
              item.iqdbError!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ] else if (item.iqdbMatches != null && item.iqdbMatches!.isEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'No similar posts found on IQDB.',
              key: ValueKey('batch_item_iqdb_no_matches_$index'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ] else if (item.iqdbMatches != null &&
              item.iqdbMatches!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              key: ValueKey('batch_item_iqdb_matches_$index'),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colors.errorContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Possible duplicates (${item.iqdbMatches!.length})',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onErrorContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  for (final match in item.iqdbMatches!.take(3))
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: widget.onOpenPost == null
                            ? null
                            : () => widget.onOpenPost!(
                                match.postId,
                                match.summary,
                              ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '• Post #${match.postId} (${match.score.toStringAsFixed(1)}% match)',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onErrorContainer,
                                decoration: widget.onOpenPost != null
                                    ? TextDecoration.underline
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text('Rating override', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: ValueKey('batch_item_rating_${index}_shared'),
                label: const Text('Use shared'),
                selected: item.ratingOverride == null,
                onSelected: _isUploading
                    ? null
                    : (_) => setState(() => item.ratingOverride = null),
              ),
              for (final entry in const [
                ('s', 'Safe'),
                ('q', 'Questionable'),
                ('e', 'Explicit'),
              ])
                ChoiceChip(
                  key: ValueKey('batch_item_rating_${index}_${entry.$1}'),
                  label: Text(entry.$2),
                  selected: item.ratingOverride == entry.$1,
                  onSelected: _isUploading
                      ? null
                      : (_) => setState(() => item.ratingOverride = entry.$1),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: ValueKey('batch_item_tags_$index'),
            controller: item.extraTagsController,
            enabled: !_isUploading,
            minLines: 2,
            maxLines: 4,
            onChanged: (_) => _onItemTagsChanged(item),
            decoration: const InputDecoration(
              labelText: 'Per-post tags (add tags or exclude with -tag)',
              hintText: 'page_1 speech_bubble -character_2',
              border: OutlineInputBorder(),
            ),
          ),
          Builder(
            builder: (_) {
              final itemAvoidMatches = _itemAvoidPostingMatches(item);
              if (itemAvoidMatches.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: AvoidPostingBanner(
                  matches: itemAvoidMatches,
                  detailsByTag: _avoidPostingDetails.detailsByTag,
                  onRemoveTag: _isUploading
                      ? null
                      : (match) => _removeAvoidPostingFromItem(item, match),
                  keyPrefix: 'batch_item_${index}_avoid_posting',
                  compact: true,
                ),
              );
            },
          ),
          if (showSuggestions) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final suggestion in _itemTagSuggestions)
                  ActionChip(
                    label: Text(
                      '${suggestion.name} (${suggestion.formattedPostCount})',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tagCategoryColor(
                          suggestion.tagCategory,
                          theme.brightness,
                        ),
                      ),
                    ),
                    onPressed: () => _applyItemSuggestion(item, suggestion),
                  ),
              ],
            ),
          ],
          if (mergedTags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Effective tags (${mergedTags.length}): ${mergedTags.join(' ')}',
              key: ValueKey('batch_item_effective_tags_$index'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: ValueKey('batch_item_sources_$index'),
            controller: item.extraSourcesController,
            enabled: !_isUploading,
            decoration: const InputDecoration(
              labelText: 'Per-post extra source(s) (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: ValueKey('batch_item_description_$index'),
            controller: item.descriptionController,
            enabled: !_isUploading,
            decoration: const InputDecoration(
              labelText: 'Description override (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: ValueKey('batch_item_parent_$index'),
            controller: item.parentIdController,
            enabled: !_isUploading,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Parent post ID override (optional)',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubmitAndSummarySection(ThemeData theme, ColorScheme colors) {
    final pendingCount = _pendingOrFailedItems.length;
    final uploadedCount = _items
        .where((i) => i.status == BatchItemStatus.uploaded)
        .length;
    final duplicateCount = _items
        .where((i) => i.status == BatchItemStatus.duplicate)
        .length;
    final failedCount = _items
        .where((i) => i.status == BatchItemStatus.failed)
        .length;

    final actionLabel = switch (_poolMode) {
      BatchPoolMode.none =>
        'Upload $pendingCount Post${pendingCount == 1 ? '' : 's'}',
      BatchPoolMode.createNew =>
        'Upload $pendingCount & Create Pool',
      BatchPoolMode.appendExisting =>
        'Upload $pendingCount & Add to Pool',
    };

    final missingHint = _missingRequirementsHint();
    final blockedItems = _blockedPendingItems;
    final hasBlockedDnp = blockedItems.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasBlockedDnp && !_isUploading) ...[
          ExpressiveBannerCard(
            key: const ValueKey('batch_avoid_posting_summary_banner'),
            tone: ExpressiveBannerTone.error,
            icon: Icons.block_rounded,
            message: () {
              final labels = [
                for (final blocked in blockedItems)
                  '#${_items.indexOf(blocked) + 1}',
              ];
              return 'Batch upload blocked: ${blockedItems.length == 1 ? 'Post ${labels.single} has' : 'Posts ${labels.join(', ')} have'} an Avoid Posting tag. Remove it before uploading.';
            }(),
          ),
          const SizedBox(height: 8),
        ],
        if (_isUploading) ...[
          LinearProgressIndicator(
            value: _items.isNotEmpty && _activeUploadIndex >= 0
                ? (_activeUploadIndex + 0.5) / _items.length
                : null,
            minHeight: 4,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  _activeUploadStatus,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey('batch_cancel_button'),
                onPressed: _cancelBatch,
                child: const Text('Cancel'),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          key: const ValueKey('batch_submit_button'),
          onPressed: _canStartBatch ? _startBatchUpload : null,
          icon: const Icon(Icons.cloud_upload_rounded),
          label: Text(_isUploading ? 'Uploading batch…' : actionLabel),
        ),
        if (missingHint.isNotEmpty && !_isUploading) ...[
          const SizedBox(height: 8),
          Text(
            missingHint,
            key: const ValueKey('batch_missing_hint'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: hasBlockedDnp ? colors.error : colors.onSurfaceVariant,
              fontWeight: hasBlockedDnp ? FontWeight.w600 : null,
            ),
          ),
        ],
        if (_hasRunBatch && !_isUploading) ...[
          const SizedBox(height: 12),
          Card(
            key: const ValueKey('batch_summary_card'),
            elevation: 0,
            color: failedCount > 0 || _poolStepError != null
                ? colors.errorContainer.withValues(alpha: 0.45)
                : colors.primaryContainer.withValues(alpha: 0.65),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Batch summary: $uploadedCount uploaded • $duplicateCount duplicate • $failedCount failed',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_completedPool != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _poolMode == BatchPoolMode.createNew
                          ? 'Created Pool #${_completedPool!.id}: ${_completedPool!.displayName} ($_postsAddedToPool posts)'
                          : 'Added $_postsAddedToPool post(s) to Pool #${_completedPool!.id}: ${_completedPool!.displayName}',
                      key: const ValueKey('batch_pool_result_text'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (_poolStepError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Pool error: $_poolStepError',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ],
                  if (failedCount > 0 || _poolStepError != null) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (failedCount > 0)
                          FilledButton.tonalIcon(
                            key: const ValueKey('batch_retry_failed_button'),
                            onPressed: _canStartBatch ? _startBatchUpload : null,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text('Retry Failed ($failedCount)'),
                          ),
                        if (_poolStepError != null)
                          OutlinedButton.icon(
                            key: const ValueKey('batch_retry_pool_button'),
                            onPressed: _retryPoolStep,
                            icon: const Icon(Icons.collections_bookmark_outlined,
                                size: 18),
                            label: const Text('Retry Pool Update'),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
