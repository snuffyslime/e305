import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../widgets/expressive_ui.dart';
import 'pool_and_set_editors.dart';

/// Summary of mutations made during a [showSaveToSetSheet] session.
class SaveToSetResult {
  const SaveToSetResult({
    this.addedSetIds = const {},
    this.removedSetIds = const {},
    this.createdSets = const [],
  });

  final Set<int> addedSetIds;
  final Set<int> removedSetIds;
  final List<PostSetDetail> createdSets;

  bool get hasChanges =>
      addedSetIds.isNotEmpty ||
      removedSetIds.isNotEmpty ||
      createdSets.isNotEmpty;
}

/// Shows a YouTube-playlist-style Material 3 bottom sheet to save one post or a
/// batch of [postIds] into any Owned or Maintained e621 Post Set, with an
/// inline **"+ New Set"** flow that creates a set and adds the posts right away.
Future<SaveToSetResult?> showSaveToSetSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required List<int> postIds,
  SetsAndPoolsApi? api,
  Set<int> initiallySelectedSetIds = const {},
  bool detectMembership = true,
}) {
  return showAdaptiveModalSheet<SaveToSetResult>(
    context: context,
    bottomSheetHeightFactor: 0.88,
    builder: (sheetContext) => _SaveToSetSheetBody(
      apiClient: apiClient,
      api: api ?? SetsAndPoolsApi(apiClient),
      account: account,
      postIds: postIds,
      initiallySelectedSetIds: initiallySelectedSetIds,
      detectMembership: detectMembership,
    ),
  );
}

class _SaveToSetSheetBody extends StatefulWidget {
  const _SaveToSetSheetBody({
    required this.apiClient,
    required this.api,
    required this.account,
    required this.postIds,
    required this.initiallySelectedSetIds,
    required this.detectMembership,
  });

  final E621ApiClient apiClient;
  final SetsAndPoolsApi api;
  final SiteAccount account;
  final List<int> postIds;
  final Set<int> initiallySelectedSetIds;
  final bool detectMembership;

  @override
  State<_SaveToSetSheetBody> createState() => _SaveToSetSheetBodyState();
}

class _SaveToSetSheetBodyState extends State<_SaveToSetSheetBody> {
  final _filterController = TextEditingController();
  CancelToken? _cancelToken;

  late final List<int> _cleanPostIds;
  final List<SelectableSetOption> _sets = [];
  late final Set<int> _selectedSetIds;
  final Set<int> _busySetIds = {};
  final Set<int> _addedSetIds = {};
  final Set<int> _removedSetIds = {};
  final List<PostSetDetail> _createdSets = [];

  bool _isLoading = true;
  String? _error;
  String? _statusMessage;

  bool get _isBatch => _cleanPostIds.length > 1;

  @override
  void initState() {
    super.initState();
    final seen = <int>{};
    _cleanPostIds = [
      for (final id in widget.postIds)
        if (id > 0 && seen.add(id)) id,
    ];
    _selectedSetIds = Set<int>.from(widget.initiallySelectedSetIds);
    _loadSets();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _filterController.dispose();
    super.dispose();
  }

  SaveToSetResult _buildResult() => SaveToSetResult(
    addedSetIds: Set<int>.unmodifiable(_addedSetIds),
    removedSetIds: Set<int>.unmodifiable(_removedSetIds),
    createdSets: List<PostSetDetail>.unmodifiable(_createdSets),
  );

  Future<void> _loadSets() async {
    if (widget.account.isAnonymous) {
      setState(() {
        _isLoading = false;
        _error = 'Sign in to save posts to your sets.';
      });
      return;
    }
    if (_cleanPostIds.isEmpty) {
      setState(() {
        _isLoading = false;
        _error = 'No posts selected.';
      });
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final fetched = await widget.api.fetchSetsForSelect(
        account: widget.account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;

      // For a single post, opportunistically pre-check sets that already hold it.
      if (widget.detectMembership &&
          _cleanPostIds.length == 1 &&
          widget.initiallySelectedSetIds.isEmpty &&
          fetched.isNotEmpty) {
        try {
          final existing = await widget.api.fetchSetsContainingPost(
            account: widget.account,
            postId: _cleanPostIds.first,
            cancelToken: token,
          );
          if (!mounted || token.isCancelled) return;
          for (final set in existing) {
            if (set.id > 0) _selectedSetIds.add(set.id);
          }
        } catch (_) {
          // Membership pre-detection is best-effort polish.
        }
      }

      if (!mounted || token.isCancelled) return;
      setState(() {
        _sets
          ..clear()
          ..addAll(fetched);
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleSet(SelectableSetOption option, bool shouldAdd) async {
    if (_busySetIds.contains(option.id)) return;
    setState(() {
      _busySetIds.add(option.id);
      _error = null;
      _statusMessage = null;
    });

    try {
      if (shouldAdd) {
        await widget.api.addPostsToSet(
          account: widget.account,
          setId: option.id,
          postIds: _cleanPostIds,
        );
        if (!mounted) return;
        setState(() {
          _busySetIds.remove(option.id);
          _selectedSetIds.add(option.id);
          _addedSetIds.add(option.id);
          _removedSetIds.remove(option.id);
          _statusMessage = _isBatch
              ? 'Added ${_cleanPostIds.length} posts to "${option.name}".'
              : 'Added Post #${_cleanPostIds.first} to "${option.name}".';
        });
      } else {
        await widget.api.removePostsFromSet(
          account: widget.account,
          setId: option.id,
          postIds: _cleanPostIds,
        );
        if (!mounted) return;
        setState(() {
          _busySetIds.remove(option.id);
          _selectedSetIds.remove(option.id);
          _removedSetIds.add(option.id);
          _addedSetIds.remove(option.id);
          _statusMessage = _isBatch
              ? 'Removed ${_cleanPostIds.length} posts from "${option.name}".'
              : 'Removed Post #${_cleanPostIds.first} from "${option.name}".';
        });
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busySetIds.remove(option.id);
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busySetIds.remove(option.id);
        _error = '$error';
      });
    }
  }

  Future<void> _createNewSetAndAdd() async {
    final result = await showSetEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      api: widget.api,
      account: widget.account,
      allowDelete: false,
    );
    final created = result?.set;
    if (created == null || !mounted) return;

    final newOption = SelectableSetOption(
      id: created.id,
      name: created.name,
      isOwned: true,
      isMaintained: false,
    );

    setState(() {
      _createdSets.add(created);
      _sets.removeWhere((s) => s.id == created.id);
      _sets.insert(0, newOption);
      _busySetIds.add(created.id);
      _error = null;
      _statusMessage = null;
    });

    try {
      await widget.api.addPostsToSet(
        account: widget.account,
        setId: created.id,
        postIds: _cleanPostIds,
      );
      if (!mounted) return;
      setState(() {
        _busySetIds.remove(created.id);
        _selectedSetIds.add(created.id);
        _addedSetIds.add(created.id);
        _statusMessage = _isBatch
            ? 'Created "${created.name}" and added ${_cleanPostIds.length} posts.'
            : 'Created "${created.name}" and added Post #${_cleanPostIds.first}.';
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busySetIds.remove(created.id);
        _error =
            'Created "${created.name}", but adding posts failed: ${error.message}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busySetIds.remove(created.id);
        _error = 'Created "${created.name}", but adding posts failed: $error';
      });
    }
  }

  List<SelectableSetOption> get _filteredSets {
    final query = _filterController.text.trim().toLowerCase();
    if (query.isEmpty) return _sets;
    return _sets
        .where((s) => s.name.toLowerCase().contains(query))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visibleSets = _filteredSets;

    final subtitle = _isBatch
        ? '${_cleanPostIds.length} posts selected'
        : _cleanPostIds.length == 1
        ? 'Post #${_cleanPostIds.first}'
        : '';

    final header = ExpressiveHeaderBar(
      icon: Icons.playlist_add_check_rounded,
      title: _isBatch
          ? 'Save ${_cleanPostIds.length} Posts to Set'
          : 'Save to Set',
      subtitle: subtitle.isNotEmpty ? subtitle : null,
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
    );

    final banners = <Widget>[
      if (_statusMessage != null) ...[
        ExpressiveBannerCard(
          message: _statusMessage!,
          tone: ExpressiveBannerTone.success,
        ),
        const SizedBox(height: 8),
      ],
      if (_error != null && _sets.isNotEmpty) ...[
        ExpressiveBannerCard(
          message: _error!,
          tone: ExpressiveBannerTone.error,
        ),
        const SizedBox(height: 8),
      ],
    ];

    final filterField = _sets.length > 6
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('save_to_set_filter_input'),
                controller: _filterController,
                decoration: const InputDecoration(
                  hintText: 'Filter your sets…',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
            ],
          )
        : const SizedBox.shrink();

    Widget buildList({required bool shrinkWrapScroll}) {
      Widget wrapState(
        Widget child, {
        EdgeInsetsGeometry padding = const EdgeInsets.symmetric(vertical: 24),
      }) {
        if (shrinkWrapScroll) {
          return Padding(padding: padding, child: Center(child: child));
        }
        return Center(
          child: SingleChildScrollView(padding: padding, child: child),
        );
      }

      if (_isLoading) {
        return wrapState(
          const CircularProgressIndicator(),
          padding: const EdgeInsets.symmetric(vertical: 32),
        );
      }
      if (_error != null && _sets.isEmpty) {
        return wrapState(
          ExpressiveErrorCard(
            message: _error!,
            onRetry: widget.account.isAnonymous ? null : _loadSets,
          ),
        );
      }
      if (_sets.isEmpty) {
        return wrapState(
          ExpressiveEmptyState(
            icon: Icons.collections_bookmark_outlined,
            title: 'You have no Owned or Maintained sets yet.',
            action: FilledButton.icon(
              onPressed: _createNewSetAndAdd,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create your first set'),
            ),
          ),
        );
      }
      if (visibleSets.isEmpty) {
        return wrapState(
          const ExpressiveEmptyState(
            icon: Icons.search_off_rounded,
            title: 'No sets matched your filter.',
          ),
        );
      }
      return ListView.separated(
        shrinkWrap: true,
        physics: shrinkWrapScroll
            ? const NeverScrollableScrollPhysics()
            : null,
        itemCount: visibleSets.length,
        separatorBuilder: (_, _) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          final option = visibleSets[index];
          final isSelected = _selectedSetIds.contains(option.id);
          final isBusy = _busySetIds.contains(option.id);
          final roleLabel = option.isOwned && option.isMaintained
              ? 'Owned · Maintained'
              : option.isOwned
              ? 'Owned'
              : 'Maintained';

          return Material(
            color: isSelected
                ? colors.secondaryContainer.withAlpha(90)
                : colors.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: amoledHairlineBorderSide(context),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: ValueKey('save_to_set_tile_${option.id}'),
              leading: Checkbox(
                key: ValueKey('save_to_set_checkbox_${option.id}'),
                value: isSelected,
                onChanged: isBusy
                    ? null
                    : (checked) => _toggleSet(option, checked == true),
              ),
              title: Text(
                option.name,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                roleLabel,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              trailing: isBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : (!isSelected && _isBatch)
                  ? IconButton(
                      key: ValueKey('save_to_set_remove_${option.id}'),
                      tooltip: 'Remove selected posts from set',
                      onPressed: () => _toggleSet(option, false),
                      icon: Icon(
                        Icons.remove_circle_outline_rounded,
                        color: colors.error,
                      ),
                    )
                  : Icon(
                      option.isOwned
                          ? Icons.folder_special_rounded
                          : Icons.group_work_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
              onTap: isBusy ? null : () => _toggleSet(option, !isSelected),
            ),
          );
        },
      );
    }

    final footer = OverflowBar(
      alignment: MainAxisAlignment.end,
      spacing: 8,
      overflowSpacing: 8,
      children: [
        if (!widget.account.isAnonymous && _cleanPostIds.isNotEmpty)
          FilledButton.tonalIcon(
            key: const ValueKey('save_to_set_new_set_button'),
            onPressed: _createNewSetAndAdd,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('+ New Set'),
          ),
        FilledButton(
          key: const ValueKey('save_to_set_done_button'),
          onPressed: () => Navigator.of(context).pop(_buildResult()),
          child: const Text('Done'),
        ),
      ],
    );

    return PopScope<SaveToSetResult>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_buildResult());
        }
      },
      child: LayoutBuilder(
        key: const ValueKey('save_to_set_sheet'),
        builder: (context, constraints) {
          final useScrollableSheet =
              MediaQuery.viewInsetsOf(context).bottom > 0 ||
              constraints.maxHeight < 400;
          if (useScrollableSheet) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  ...banners,
                  filterField,
                  buildList(shrinkWrapScroll: true),
                  const SizedBox(height: 12),
                  footer,
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                ...banners,
                filterField,
                Flexible(child: buildList(shrinkWrapScroll: false)),
                const SizedBox(height: 12),
                footer,
              ],
            ),
          );
        },
      ),
    );
  }
}
