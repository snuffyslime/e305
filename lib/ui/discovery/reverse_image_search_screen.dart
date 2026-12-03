import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/discovery/discovery_api.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/storage/app_storage_service.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/scroll_to_top_scope.dart';

/// Input mode supported by [ReverseImageSearchScreen].
enum ReverseSearchMode {
  file('Image File'),
  url('Image URL'),
  md5('MD5 Hash'),
  postId('Post ID');

  const ReverseSearchMode(this.label);

  final String label;
}

/// Result of inspecting a URL pasted into [ReverseImageSearchScreen] so
/// e621/e926 post and CDN URLs can be routed through `search[post_id]`,
/// MD5 lookup, `search[hash]`, or image upload instead of blocked
/// `search[url]` requests.
class ParsedReverseSearchUrl {
  const ParsedReverseSearchUrl({
    required this.isE621Domain,
    this.postId,
    this.md5,
    this.iqdbHash,
  });

  final bool isE621Domain;
  final int? postId;
  final String? md5;
  final String? iqdbHash;
}

final RegExp _reverseSearchMd5SegmentPattern = RegExp(
  r'^([0-9a-f]{32})(?:[_.-].*)?$',
  caseSensitive: false,
);

/// Inspects [rawUrl] and detects e621/e926 post URLs, IQDB query URLs, and
/// `static*.e621.net` / `static*.e926.net` media URLs containing a 32-char MD5.
ParsedReverseSearchUrl parseReverseSearchUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) {
    return const ParsedReverseSearchUrl(isE621Domain: false);
  }
  final host = uri.host.toLowerCase();
  final isE621 =
      host == 'e621.net' ||
      host == 'e926.net' ||
      host.endsWith('.e621.net') ||
      host.endsWith('.e926.net');
  if (!isE621) {
    return const ParsedReverseSearchUrl(isE621Domain: false);
  }

  final rawQueryPostId =
      uri.queryParameters['search[post_id]'] ?? uri.queryParameters['post_id'];
  if (rawQueryPostId != null) {
    final parsed = int.tryParse(rawQueryPostId.trim());
    if (parsed != null && parsed > 0) {
      return ParsedReverseSearchUrl(isE621Domain: true, postId: parsed);
    }
  }

  final rawQueryHash =
      uri.queryParameters['search[hash]'] ?? uri.queryParameters['hash'];
  if (rawQueryHash != null && rawQueryHash.trim().isNotEmpty) {
    return ParsedReverseSearchUrl(
      isE621Domain: true,
      iqdbHash: rawQueryHash.trim(),
    );
  }

  final segments = [
    for (final s in uri.pathSegments)
      if (s.trim().isNotEmpty) s.trim(),
  ];
  if (segments.length >= 2 && segments[0].toLowerCase() == 'posts') {
    final cleaned = segments[1].replaceFirst(
      RegExp(r'\.json$', caseSensitive: false),
      '',
    );
    final parsed = int.tryParse(cleaned);
    if (parsed != null && parsed > 0) {
      return ParsedReverseSearchUrl(isE621Domain: true, postId: parsed);
    }
  }
  if (segments.length >= 3 &&
      segments[0].toLowerCase() == 'post' &&
      segments[1].toLowerCase() == 'show') {
    final cleaned = segments[2].replaceFirst(
      RegExp(r'\.json$', caseSensitive: false),
      '',
    );
    final parsed = int.tryParse(cleaned);
    if (parsed != null && parsed > 0) {
      return ParsedReverseSearchUrl(isE621Domain: true, postId: parsed);
    }
  }

  if (segments.isNotEmpty) {
    final last = segments.last;
    final md5Match = _reverseSearchMd5SegmentPattern.firstMatch(last);
    if (md5Match != null) {
      return ParsedReverseSearchUrl(
        isE621Domain: true,
        md5: md5Match.group(1)!.toLowerCase(),
      );
    }
  }

  return const ParsedReverseSearchUrl(isE621Domain: true);
}

/// Standalone reverse image search tool powered by e621/e926 IQDB
/// (`GET/POST /iqdb_queries.json`) and exact MD5 lookup
/// (`GET /posts.json?md5=...&mode=extended`).
class ReverseImageSearchScreen extends StatefulWidget {
  const ReverseImageSearchScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.discoveryApi,
    this.storageService,
    this.imageCache,
    this.initialFilePath,
    this.initialUrl,
    this.initialMd5,
    this.initialPostId,
    this.initialHash,
    this.initialPreviewUrl,
    this.autoSearchInitial = true,
    this.onOpenPost,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final DiscoveryApi? discoveryApi;
  final AppStorageService? storageService;
  final ImageCacheService? imageCache;

  /// Optional pre-selected local file path (for example from Android Share-In)
  /// so the screen can launch straight into searching a shared image.
  final String? initialFilePath;

  /// Optional pre-filled remote image URL.
  final String? initialUrl;

  /// Optional pre-filled 32-character MD5 hash.
  final String? initialMd5;

  /// Optional pre-filled e621/e926 post ID (for example when launched from
  /// `PostViewerScreen` or URL routing) queried natively via `search[post_id]`.
  final int? initialPostId;

  /// Optional pre-filled hash (MD5 or IQDB perceptual hash) used as fallback
  /// when launching without an explicit [initialPostId] or [initialUrl].
  final String? initialHash;

  /// Optional thumbnail URL displayed alongside [initialPostId] context.
  final String? initialPreviewUrl;

  /// When `true` (default) and one of [initialFilePath], [initialPostId],
  /// [initialUrl], [initialMd5], or [initialHash] is provided, starts
  /// searching automatically after mount.
  final bool autoSearchInitial;

  /// Invoked when the user taps a matching post card.
  final void Function(PostSummary post, List<PostSummary> allMatches)?
  onOpenPost;

  @override
  State<ReverseImageSearchScreen> createState() =>
      _ReverseImageSearchScreenState();
}

class _ReverseImageSearchScreenState extends State<ReverseImageSearchScreen>
    with AppScrollToTopStateMixin {
  static final RegExp _md5Pattern = RegExp(r'^[0-9a-f]{32}$');
  static const double _minCutoff = 40.0;
  static const double _maxCutoff = 95.0;
  static const double _defaultCutoff = 60.0;

  late final AppStorageService _storage;
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _md5Controller = TextEditingController();
  final TextEditingController _postIdController = TextEditingController();

  ReverseSearchMode _mode = ReverseSearchMode.file;
  PickedMediaFile? _pickedFile;
  double _scoreCutoff = _defaultCutoff;

  CancelToken? _cancelToken;
  bool _isSearching = false;
  bool _hasSearched = false;
  String? _validationError;
  String? _searchError;
  List<SimilarPostMatch> _results = const [];

  DiscoveryApi get _api =>
      widget.discoveryApi ?? DiscoveryApi(widget.apiClient);

  SiteAccount? get _activeAccount => widget.accountRepository.activeAccount;

  @override
  void initState() {
    super.initState();
    _storage = widget.storageService ?? DefaultAppStorageService();
    widget.accountRepository.addListener(_handleAccountChanged);

    var shouldAutoSearch = false;
    final initialFile = widget.initialFilePath?.trim();
    final initialPostId = widget.initialPostId;
    final initialUrl = widget.initialUrl?.trim();
    final initialMd5 = widget.initialMd5?.trim();
    final initialHash = widget.initialHash?.trim();

    if (initialFile != null && initialFile.isNotEmpty) {
      _mode = ReverseSearchMode.file;
      _pickedFile = _pickedFileFromPath(initialFile);
      shouldAutoSearch = widget.autoSearchInitial;
    } else if (initialPostId != null && initialPostId > 0) {
      _mode = ReverseSearchMode.postId;
      _postIdController.text = '$initialPostId';
      shouldAutoSearch = widget.autoSearchInitial;
    } else if (initialUrl != null && initialUrl.isNotEmpty) {
      _mode = ReverseSearchMode.url;
      _urlController.text = initialUrl;
      shouldAutoSearch = widget.autoSearchInitial;
    } else if (initialMd5 != null && initialMd5.isNotEmpty) {
      _mode = ReverseSearchMode.md5;
      _md5Controller.text = initialMd5;
      shouldAutoSearch = widget.autoSearchInitial;
    } else if (initialHash != null && initialHash.isNotEmpty) {
      _mode = ReverseSearchMode.md5;
      _md5Controller.text = initialHash;
      shouldAutoSearch = widget.autoSearchInitial;
    }

    if (shouldAutoSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _runSearch();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant ReverseImageSearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    widget.accountRepository.removeListener(_handleAccountChanged);
    _urlController.dispose();
    _md5Controller.dispose();
    _postIdController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    if (mounted) setState(() {});
  }

  PickedMediaFile _pickedFileFromPath(String path) {
    final segments = path.split(RegExp(r'[/\\]'));
    final name = segments.isNotEmpty && segments.last.isNotEmpty
        ? segments.last
        : path;
    var sizeBytes = 0;
    try {
      final file = File(path);
      if (file.existsSync()) {
        sizeBytes = file.lengthSync();
      }
    } catch (_) {
      // Non-fatal if path is a virtual/test path or unreadable size.
    }
    return PickedMediaFile(path: path, name: name, sizeBytes: sizeBytes);
  }

  Future<void> _pickImageFile() async {
    try {
      if (_storage.supportsNativeFilePicker) {
        final picked = await _storage.pickMediaFile();
        if (picked != null && mounted) {
          setState(() {
            _pickedFile = picked;
            _validationError = null;
            _searchError = null;
          });
        }
        return;
      }

      final enteredPath = await _showFilePathDialog(context);
      if (enteredPath == null || enteredPath.trim().isEmpty || !mounted) return;
      final trimmed = enteredPath.trim();
      final file = File(trimmed);
      if (!await file.exists()) {
        if (!mounted) return;
        setState(() {
          _validationError = 'File not found at "$trimmed".';
        });
        return;
      }
      final size = await file.length();
      if (!mounted) return;
      final segments = trimmed.split(RegExp(r'[/\\]'));
      setState(() {
        _pickedFile = PickedMediaFile(
          path: trimmed,
          name: segments.isNotEmpty ? segments.last : trimmed,
          sizeBytes: size,
        );
        _validationError = null;
        _searchError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _validationError = error.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<String?> _showFilePathDialog(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (_) =>
          _ReverseSearchFilePathDialog(initialPath: _pickedFile?.path ?? ''),
    );
  }

  void _cancelActiveSearch() {
    _cancelToken?.cancel('Cancelled by user');
    if (mounted && _isSearching) {
      setState(() => _isSearching = false);
    }
  }

  int? _parsePostIdInput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final withoutHash = trimmed.startsWith('#')
        ? trimmed.substring(1).trim()
        : trimmed;
    final direct = int.tryParse(withoutHash);
    if (direct != null && direct > 0) return direct;
    return parseReverseSearchUrl(trimmed).postId;
  }

  String _fileNameFromUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final last = uri.pathSegments.last.trim();
      if (last.isNotEmpty) return last;
    }
    return 'image.jpg';
  }

  Future<List<SimilarPostMatch>> _queryIqdbForUrl({
    required SiteAccount account,
    required String rawUrl,
    required int scoreCutoff,
    required CancelToken cancelToken,
  }) async {
    final parsed = parseReverseSearchUrl(rawUrl);
    if (!parsed.isE621Domain) {
      return _api.queryIqdb(
        account: account,
        url: rawUrl,
        scoreCutoff: scoreCutoff,
        cancelToken: cancelToken,
      );
    }

    if (parsed.postId != null) {
      return _api.queryIqdb(
        account: account,
        postId: parsed.postId,
        scoreCutoff: scoreCutoff,
        cancelToken: cancelToken,
      );
    }

    if (parsed.iqdbHash != null) {
      return _api.queryIqdb(
        account: account,
        hash: parsed.iqdbHash,
        scoreCutoff: scoreCutoff,
        cancelToken: cancelToken,
      );
    }

    if (parsed.md5 != null) {
      PostSummary? resolvedPost;
      try {
        resolvedPost = await _api.fetchPostByMd5(
          account: account,
          md5: parsed.md5!,
          cancelToken: cancelToken,
        );
      } on ApiException catch (error) {
        if (error.isCancelled) rethrow;
      }
      if (resolvedPost != null && resolvedPost.id > 0) {
        return _api.queryIqdb(
          account: account,
          postId: resolvedPost.id,
          scoreCutoff: scoreCutoff,
          cancelToken: cancelToken,
        );
      }
      try {
        final bytes = await widget.apiClient.downloadMediaBytes(
          url: rawUrl,
          cancelToken: cancelToken,
        );
        return await _api.queryIqdb(
          account: account,
          fileBytes: bytes,
          fileName: _fileNameFromUrl(rawUrl),
          scoreCutoff: scoreCutoff,
          cancelToken: cancelToken,
        );
      } on ApiException catch (error) {
        if (error.isCancelled) rethrow;
        return _api.queryIqdb(
          account: account,
          hash: parsed.md5,
          scoreCutoff: scoreCutoff,
          cancelToken: cancelToken,
        );
      }
    }

    final bytes = await widget.apiClient.downloadMediaBytes(
      url: rawUrl,
      cancelToken: cancelToken,
    );
    return _api.queryIqdb(
      account: account,
      fileBytes: bytes,
      fileName: _fileNameFromUrl(rawUrl),
      scoreCutoff: scoreCutoff,
      cancelToken: cancelToken,
    );
  }

  Future<void> _runSearch() async {
    final account = _activeAccount;
    if (account == null) {
      setState(() {
        _validationError = 'No active site account selected.';
      });
      return;
    }

    String? validationMessage;
    int? parsedPostId;
    switch (_mode) {
      case ReverseSearchMode.file:
        if (_pickedFile == null || _pickedFile!.path.trim().isEmpty) {
          validationMessage = 'Choose an image file to search.';
        }
      case ReverseSearchMode.url:
        final urlText = _urlController.text.trim();
        final uri = Uri.tryParse(urlText);
        if (urlText.isEmpty ||
            uri == null ||
            (uri.scheme != 'http' && uri.scheme != 'https') ||
            uri.host.isEmpty) {
          validationMessage = 'Enter a valid http:// or https:// image URL.';
        }
      case ReverseSearchMode.md5:
        final md5 = _md5Controller.text.trim().toLowerCase();
        if (!_md5Pattern.hasMatch(md5)) {
          validationMessage =
              'Enter a valid 32-character hexadecimal MD5 hash.';
        }
      case ReverseSearchMode.postId:
        parsedPostId = _parsePostIdInput(_postIdController.text);
        if (parsedPostId == null) {
          validationMessage = 'Enter a valid numeric post ID.';
        }
    }

    if (validationMessage != null) {
      setState(() {
        _validationError = validationMessage;
      });
      return;
    }

    _cancelToken?.cancel('Superseded by new reverse search');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _validationError = null;
      _searchError = null;
    });

    try {
      final List<SimilarPostMatch> matches;
      switch (_mode) {
        case ReverseSearchMode.file:
          matches = await _api.queryIqdb(
            account: account,
            filePath: _pickedFile!.path,
            fileName: _pickedFile!.name,
            scoreCutoff: _scoreCutoff.round(),
            cancelToken: token,
          );
        case ReverseSearchMode.url:
          matches = await _queryIqdbForUrl(
            account: account,
            rawUrl: _urlController.text.trim(),
            scoreCutoff: _scoreCutoff.round(),
            cancelToken: token,
          );
        case ReverseSearchMode.md5:
          final post = await _api.fetchPostByMd5(
            account: account,
            md5: _md5Controller.text.trim().toLowerCase(),
            cancelToken: token,
          );
          matches = post == null
              ? const []
              : [
                  SimilarPostMatch(
                    post: post,
                    score: 100.0,
                    sourceLabel: 'md5',
                  ),
                ];
        case ReverseSearchMode.postId:
          matches = await _api.queryIqdb(
            account: account,
            postId: parsedPostId,
            scoreCutoff: _scoreCutoff.round(),
            cancelToken: token,
          );
      }

      if (!mounted || token.isCancelled) return;
      final visibleMatches = matches
          .where(
            (match) =>
                !match.post.isPending &&
                !(match.post.preloadedDetail?.isPending ?? false),
          )
          .toList(growable: false);
      setState(() {
        _isSearching = false;
        _results = visibleMatches;
        _searchError = null;
      });
    } on ApiException catch (error) {
      if (error.isCancelled) return;
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _results = const [];
        _searchError = error.message;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _isSearching = false;
        _results = const [];
        _searchError = 'Reverse search failed. Please check your connection.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hostLabel = _activeAccount?.displayHost;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Reverse Image Search'),
            if (hostLabel != null)
              Text(
                hostLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          AppSegmentedPillBar<ReverseSearchMode>(
            key: const ValueKey('reverse_search_mode_selector'),
            selectedValue: _mode,
            onSelected: (next) {
              setState(() {
                _mode = next;
                _validationError = null;
                _searchError = null;
              });
            },
            onReselected: (_) => scrollToTop(),
            options: const [
              AppSegmentedPillOption(
                value: ReverseSearchMode.file,
                icon: Icons.image_outlined,
                label: 'Image File',
              ),
              AppSegmentedPillOption(
                value: ReverseSearchMode.url,
                icon: Icons.link_rounded,
                label: 'Image URL',
              ),
              AppSegmentedPillOption(
                value: ReverseSearchMode.md5,
                icon: Icons.tag_rounded,
                label: 'MD5 Hash',
              ),
              AppSegmentedPillOption(
                value: ReverseSearchMode.postId,
                icon: Icons.numbers_rounded,
                label: 'Post ID',
              ),
            ],
          ),
          Expanded(
            child: ListView(
              controller: primaryScrollController,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
              children: [
                _buildInputCard(theme, colors),
                const SizedBox(height: 16),
                _buildResultsSection(theme, colors),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputCard(ThemeData theme, ColorScheme colors) {
    final showCutoff = _mode != ReverseSearchMode.md5;
    final submitLabel = _mode == ReverseSearchMode.md5
        ? 'Lookup MD5'
        : 'Search IQDB';

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            switch (_mode) {
              ReverseSearchMode.file => _buildFilePickerSection(theme, colors),
              ReverseSearchMode.url => _buildUrlFieldSection(theme, colors),
              ReverseSearchMode.md5 => _buildMd5FieldSection(theme, colors),
              ReverseSearchMode.postId => _buildPostIdSection(theme, colors),
            },
            if (showCutoff) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Similarity threshold',
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppStatusPill(
                    key: const ValueKey('reverse_search_cutoff_label'),
                    label: '${_scoreCutoff.round()}%',
                    tone: AppStatusTone.secondary,
                    useMediumLabel: true,
                  ),
                ],
              ),
              Slider(
                key: const ValueKey('reverse_search_cutoff_slider'),
                value: _scoreCutoff,
                min: _minCutoff,
                max: _maxCutoff,
                divisions: 11,
                label: '${_scoreCutoff.round()}%',
                onChanged: _isSearching
                    ? null
                    : (value) => setState(() => _scoreCutoff = value),
              ),
            ],
            if (_validationError != null) ...[
              const SizedBox(height: 8),
              Text(
                _validationError!,
                key: const ValueKey('reverse_search_validation_error'),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ],
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                final stackButtons =
                    _isSearching &&
                    constraints.maxWidth < 340 &&
                    textScale >= 1.5;
                final submitButton = FilledButton.icon(
                  key: const ValueKey('reverse_search_submit_button'),
                  onPressed: _isSearching ? null : _runSearch,
                  icon: _isSearching
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onPrimary,
                          ),
                        )
                      : Icon(
                          _mode == ReverseSearchMode.md5
                              ? Icons.fingerprint_rounded
                              : Icons.image_search_rounded,
                          size: 18,
                        ),
                  label: Text(_isSearching ? 'Searching...' : submitLabel),
                );
                final cancelButton = OutlinedButton(
                  key: const ValueKey('reverse_search_cancel_button'),
                  onPressed: _cancelActiveSearch,
                  child: const Text('Cancel'),
                );
                if (stackButtons) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      submitButton,
                      const SizedBox(height: 8),
                      cancelButton,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: submitButton),
                    if (_isSearching) ...[
                      const SizedBox(width: 8),
                      cancelButton,
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilePickerSection(ThemeData theme, ColorScheme colors) {
    final picked = _pickedFile;
    if (picked == null) {
      return Material(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: amoledHairlineBorderSide(context, alpha: 0.35),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('reverse_search_pick_file_button'),
          borderRadius: BorderRadius.circular(12),
          onTap: _isSearching ? null : _pickImageFile,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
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
                  'Choose an image to search',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  'Finds visually matching posts via IQDB',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: amoledHairlineBorderSide(context, alpha: 0.35),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale =
                MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
            final stackActions = constraints.maxWidth < 340 || textScale >= 1.5;
            final preview = ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 56,
                height: 56,
                child: _LocalFilePreview(path: picked.path),
              ),
            );
            final fileInfo = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  picked.name,
                  key: const ValueKey('reverse_search_picked_file_name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  picked.sizeBytes > 0
                      ? formatFileSize(picked.sizeBytes)
                      : picked.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            );
            final changeButton = TextButton(
              key: const ValueKey('reverse_search_pick_file_button'),
              onPressed: _isSearching ? null : _pickImageFile,
              child: const Text('Change'),
            );
            final clearButton = IconButton(
              key: const ValueKey('reverse_search_clear_file_button'),
              tooltip: 'Clear file',
              onPressed: _isSearching
                  ? null
                  : () => setState(() {
                      _pickedFile = null;
                      _validationError = null;
                    }),
              icon: const Icon(Icons.close_rounded, size: 18),
            );

            if (stackActions) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      preview,
                      const SizedBox(width: 12),
                      Expanded(child: fileInfo),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [changeButton, clearButton],
                  ),
                ],
              );
            }

            return Row(
              children: [
                preview,
                const SizedBox(width: 12),
                Expanded(child: fileInfo),
                changeButton,
                clearButton,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildUrlFieldSection(ThemeData theme, ColorScheme colors) {
    return TextField(
      key: const ValueKey('reverse_search_url_field'),
      controller: _urlController,
      enabled: !_isSearching,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _runSearch(),
      onChanged: (_) {
        setState(() {
          if (_validationError != null) {
            _validationError = null;
          }
        });
      },
      decoration: InputDecoration(
        labelText: 'Image URL',
        hintText: 'https://example.com/artwork.png',
        helperText: 'External image URLs or e621/e926 post & media links.',
        prefixIcon: const Icon(Icons.link_rounded),
        border: const OutlineInputBorder(),
        suffixIcon: _urlController.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear URL',
                onPressed: _isSearching
                    ? null
                    : () => setState(() {
                        _urlController.clear();
                        _validationError = null;
                      }),
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
      ),
    );
  }

  Widget _buildMd5FieldSection(ThemeData theme, ColorScheme colors) {
    return TextField(
      key: const ValueKey('reverse_search_md5_field'),
      controller: _md5Controller,
      enabled: !_isSearching,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _runSearch(),
      onChanged: (_) {
        setState(() {
          if (_validationError != null) {
            _validationError = null;
          }
        });
      },
      decoration: InputDecoration(
        labelText: 'MD5 hash',
        hintText: 'e.g. d41d8cd98f00b204e9800998ecf8427e',
        helperText: 'Exact 32-character hexadecimal file hash lookup.',
        prefixIcon: const Icon(Icons.fingerprint_rounded),
        border: const OutlineInputBorder(),
        suffixIcon: _md5Controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear MD5',
                onPressed: _isSearching
                    ? null
                    : () => setState(() {
                        _md5Controller.clear();
                        _validationError = null;
                      }),
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
      ),
    );
  }

  Widget _buildPostIdSection(ThemeData theme, ColorScheme colors) {
    final parsedId = _parsePostIdInput(_postIdController.text);
    final previewUrl = widget.initialPreviewUrl?.trim();
    final showInitialContext =
        widget.initialPostId != null && parsedId == widget.initialPostId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showInitialContext) ...[
          Material(
            key: const ValueKey('reverse_search_post_context_card'),
            color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: amoledHairlineBorderSide(context, alpha: 0.35),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 56,
                      height: 56,
                      color: colors.surfaceContainerHighest,
                      child: (previewUrl != null && previewUrl.isNotEmpty)
                          ? CachedPostImage(
                              url: previewUrl,
                              fit: BoxFit.cover,
                              cacheService: widget.imageCache,
                              cacheWidth: 168,
                              errorBuilder: (_, _, _) => Center(
                                child: Icon(
                                  Icons.image_outlined,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            )
                          : Center(
                              child: Icon(
                                Icons.image_search_rounded,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Post #${widget.initialPostId}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Visual IQDB search by Post ID',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const ValueKey('reverse_search_post_id_field'),
          controller: _postIdController,
          enabled: !_isSearching,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _runSearch(),
          onChanged: (_) {
            setState(() {
              if (_validationError != null) {
                _validationError = null;
              }
            });
          },
          decoration: InputDecoration(
            labelText: 'Post ID',
            hintText: 'e.g. 123456',
            helperText: 'Queries IQDB directly by post ID.',
            prefixIcon: const Icon(Icons.numbers_rounded),
            border: const OutlineInputBorder(),
            suffixIcon: _postIdController.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear Post ID',
                    onPressed: _isSearching
                        ? null
                        : () => setState(() {
                            _postIdController.clear();
                            _validationError = null;
                          }),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildResultsSection(ThemeData theme, ColorScheme colors) {
    if (_isSearching) {
      return Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Text(
                _mode == ReverseSearchMode.md5
                    ? 'Looking up exact MD5 match...'
                    : 'Searching IQDB for visually similar posts...',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_searchError != null) {
      return ExpressiveBannerCard(
        key: const ValueKey('reverse_search_error_card'),
        tone: ExpressiveBannerTone.error,
        title: 'Search failed',
        message: _searchError!,
        padding: const EdgeInsets.all(16),
        action: FilledButton.tonalIcon(
          key: const ValueKey('reverse_search_retry_button'),
          onPressed: _runSearch,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('Retry'),
        ),
      );
    }

    if (!_hasSearched) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24, horizontal: 12),
        child: ExpressiveEmptyState(
          icon: Icons.image_search_rounded,
          title: 'Find posts by image, URL, or MD5',
          subtitle:
              'Pick a local image, paste a direct URL for IQDB visual matching, '
              'or look up an exact 32-character MD5 hash.',
        ),
      );
    }

    if (_results.isEmpty) {
      return Card(
        key: const ValueKey('reverse_search_empty_card'),
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ExpressiveEmptyState(
            icon: Icons.search_off_rounded,
            title: 'No matching posts found',
            subtitle: _mode == ReverseSearchMode.md5
                ? 'No post with that exact MD5 exists on this site.'
                : 'Try lowering the similarity threshold below '
                      '${_scoreCutoff.round()}% and searching again.',
          ),
        ),
      );
    }

    final allPosts = _results.map((m) => m.post).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppSectionHeader(
            key: const ValueKey('reverse_search_results_header'),
            title:
                '${_results.length} ${_results.length == 1 ? 'match' : 'matches'}',
            showTrailingDivider: true,
          ),
        ),
        for (var i = 0; i < _results.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _ReverseSearchResultCard(
            match: _results[i],
            imageCache: widget.imageCache,
            onTap: widget.onOpenPost == null
                ? null
                : () => widget.onOpenPost!(_results[i].post, allPosts),
          ),
        ],
      ],
    );
  }
}

class _ReverseSearchResultCard extends StatelessWidget {
  const _ReverseSearchResultCard({
    required this.match,
    required this.imageCache,
    required this.onTap,
  });

  final SimilarPostMatch match;
  final ImageCacheService? imageCache;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final post = match.post;
    final thumbUrl = post.preferredThumbnailUrl;
    final similarity = match.similarityPercent;
    final isMd5 = match.sourceLabel == 'md5';

    final decodeWidth = (88 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(128, 384);

    final resolutionText = post.width > 0 && post.height > 0
        ? '${post.width} × ${post.height}'
        : 'Unknown size';
    final extText = post.fileExt.trim().isEmpty
        ? null
        : post.fileExt.trim().toUpperCase();

    return Card(
      key: ValueKey('reverse_search_result_${post.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 88,
                  height: 88,
                  color: colors.surfaceContainerHighest,
                  child: thumbUrl != null
                      ? CachedPostImage(
                          url: thumbUrl,
                          fit: BoxFit.cover,
                          cacheService: imageCache,
                          cacheWidth: decodeWidth,
                          errorBuilder: (_, _, _) => Center(
                            child: Icon(
                              Icons.image_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        )
                      : Center(
                          child: Icon(
                            Icons.image_outlined,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (isMd5 || similarity != null)
                          AppStatusPill(
                            key: ValueKey(
                              'reverse_search_similarity_${post.id}',
                            ),
                            label: isMd5 ? 'Exact MD5' : '$similarity% match',
                            tone:
                                (isMd5 ||
                                    (similarity != null && similarity >= 80))
                                ? AppStatusTone.primary
                                : AppStatusTone.secondary,
                          ),
                        Text(
                          '#${post.id}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      extText != null
                          ? '$resolutionText · $extText'
                          : resolutionText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AppRatingBadge(rating: post.rating, compact: false),
                        AppMetaPill(
                          icon: post.score >= 0
                              ? Icons.arrow_upward_rounded
                              : Icons.arrow_downward_rounded,
                          label: '${post.score}',
                        ),
                        AppMetaPill(
                          icon: Icons.favorite_border_rounded,
                          label: '${post.favCount}',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalFilePreview extends StatelessWidget {
  const _LocalFilePreview({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final file = File(path);
    var exists = false;
    try {
      exists = file.existsSync();
    } catch (_) {
      exists = false;
    }

    if (!exists) {
      return ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Icon(Icons.image_outlined, color: colors.onSurfaceVariant),
      );
    }

    return Image.file(
      file,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Icon(Icons.image_outlined, color: colors.onSurfaceVariant),
      ),
    );
  }
}

class _ReverseSearchFilePathDialog extends StatefulWidget {
  const _ReverseSearchFilePathDialog({required this.initialPath});

  final String initialPath;

  @override
  State<_ReverseSearchFilePathDialog> createState() =>
      _ReverseSearchFilePathDialogState();
}

class _ReverseSearchFilePathDialogState
    extends State<_ReverseSearchFilePathDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialPath);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.folder_open_rounded,
      title: 'Select image file path',
      content: SingleChildScrollView(
        child: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Local file path',
            hintText: '/path/to/image.png',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Select'),
        ),
      ],
    );
  }
}
