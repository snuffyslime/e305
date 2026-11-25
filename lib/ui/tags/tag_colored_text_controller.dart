import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/tags/tag_database_repository.dart';
import '../post_viewer/tag_category_colors.dart';
import 'tag_autocomplete.dart';

/// A [TextEditingController] that highlights entered e621/e926 tag tokens live
/// with their canonical tag-category colors (artist, character, species,
/// copyright, general, meta, lore, invalid).
///
/// Designed for tag-editing fields (Followed Tags, Blacklist, Post Editor,
/// Batch Edit, Uploader) — intentionally NOT used for search bars.
///
/// Resolution order for each word:
/// 1. In-memory known/cached categories (seeded from server tags, post details,
///    autocomplete suggestions, or prior lookups).
/// 2. Local SQLite [TagDatabaseRepository.resolveLocalTag] (instant, offline,
///    supports aliases).
/// 3. Optional debounced online batch lookup via
///    [E621ApiClient.fetchTagCategories] when the local tag database is not yet
///    available.
class TagColoredTextController extends TextEditingController {
  TagColoredTextController({
    super.text,
    TagDatabaseRepository? tagDatabaseRepository,
    TagAutocompleteService? tagAutocompleteService,
    E621ApiClient? apiClient,
    this.accountProvider,
    Map<String, int>? initialKnownCategories,
    this.supportBlacklistSyntax = false,
    this.onlineLookupDebounce = const Duration(milliseconds: 350),
  }) : _tagDatabaseRepository =
           tagDatabaseRepository ?? tagAutocompleteService?.tagDatabaseRepository,
       _apiClient = apiClient ?? tagAutocompleteService?.apiClient,
       _lastDbEpoch = _computeDbEpoch(
         tagDatabaseRepository ?? tagAutocompleteService?.tagDatabaseRepository,
       ) {
    if (initialKnownCategories != null) {
      for (final entry in initialKnownCategories.entries) {
        final key = entry.key.trim().toLowerCase();
        if (key.isNotEmpty) {
          _cachePut(key, entry.value);
        }
      }
    }
    _tagDatabaseRepository?.addListener(_onTagDatabaseChanged);
  }

  static const int maxCacheEntries = 2048;

  final TagDatabaseRepository? _tagDatabaseRepository;
  final E621ApiClient? _apiClient;
  final SiteAccount? Function()? accountProvider;
  final bool supportBlacklistSyntax;
  final Duration onlineLookupDebounce;

  /// Bounded LRU cache of lowercased tag name -> e621 category ID (or `null`
  /// when checked against local SQLite or online and confirmed absent).
  final LinkedHashMap<String, int?> _categoryCache =
      LinkedHashMap<String, int?>();
  final Set<String> _pendingOnlineLookups = <String>{};
  final Set<String> _inFlightOnlineLookups = <String>{};

  Timer? _lookupTimer;
  CancelToken? _lookupCancelToken;
  int _lookupGen = 0;
  String _lastDbEpoch;
  bool _disposed = false;

  @visibleForTesting
  int get categoryCacheLength => _categoryCache.length;

  static String _computeDbEpoch(TagDatabaseRepository? db) {
    if (db == null) return 'none';
    final state = db.state;
    if (!state.hasLocalDatabase) return 'none';
    return '${state.tagCount}:${state.aliasCount}:${state.lastSyncedAt?.millisecondsSinceEpoch ?? 0}';
  }

  void _cachePut(String key, int? category) {
    _categoryCache.remove(key);
    _categoryCache[key] = category;
    while (_categoryCache.length > maxCacheEntries) {
      _categoryCache.remove(_categoryCache.keys.first);
    }
  }

  void _onTagDatabaseChanged() {
    if (_disposed) return;
    final db = _tagDatabaseRepository;
    if (db == null) return;
    final state = db.state;
    if (!state.hasLocalDatabase || state.isSyncing) return;
    final epoch = _computeDbEpoch(db);
    if (epoch == _lastDbEpoch) return;
    _lastDbEpoch = epoch;
    // Clear negative misses when the local tag database finishes syncing or reloads.
    _categoryCache.removeWhere((_, value) => value == null);
    notifyListeners();
  }

  /// Registers known tag category IDs (for example from server subscriptions,
  /// autocomplete suggestions, or loaded post details) and triggers a repaint
  /// if any entry changed.
  void registerKnownCategories(Map<String, int> categories) {
    if (_disposed || categories.isEmpty) return;
    var changed = false;
    for (final entry in categories.entries) {
      final key = entry.key.trim().toLowerCase();
      if (key.isEmpty) continue;
      if (!_categoryCache.containsKey(key) ||
          _categoryCache[key] != entry.value) {
        _cachePut(key, entry.value);
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  /// Resolves the numeric e621 category ID for [rawTag] synchronously from
  /// memory or the local SQLite tag database, scheduling a debounced online
  /// fallback lookup if needed.
  int? resolveTagCategory(String rawTag, {bool scheduleOnlineLookup = true}) {
    final clean = rawTag.trim().toLowerCase();
    if (clean.isEmpty || clean.contains(':') || clean.contains('*')) {
      return null;
    }

    if (_categoryCache.containsKey(clean)) {
      final cached = _categoryCache.remove(clean);
      _categoryCache[clean] = cached;
      return cached;
    }

    final db = _tagDatabaseRepository;
    if (db != null && db.state.hasLocalDatabase) {
      if (!db.hasOpenLocalDatabase) return null;
      final local = db.resolveLocalTag(clean);
      final category = local?.category;
      _cachePut(clean, category);
      return category;
    }

    if (scheduleOnlineLookup &&
        _apiClient != null &&
        accountProvider?.call() != null &&
        clean.length >= 2 &&
        !_inFlightOnlineLookups.contains(clean)) {
      _pendingOnlineLookups.add(clean);
      _scheduleOnlineBatchLookup();
    }

    return null;
  }

  void _scheduleOnlineBatchLookup() {
    if (_disposed || _lookupTimer?.isActive == true) return;
    _lookupTimer = Timer(onlineLookupDebounce, _flushOnlineBatchLookup);
  }

  /// Cancels any queued or in-flight online tag-category lookups (for example
  /// when switching to an offline / local-only mode).
  void cancelPendingOnlineLookups() {
    _lookupGen++;
    _lookupTimer?.cancel();
    _lookupCancelToken?.cancel('Cancelled');
    _lookupCancelToken = null;
    _pendingOnlineLookups.clear();
  }

  Future<void> _flushOnlineBatchLookup() async {
    if (_disposed || _pendingOnlineLookups.isEmpty) return;
    final apiClient = _apiClient;
    final account = accountProvider?.call();
    if (apiClient == null || account == null) {
      _pendingOnlineLookups.clear();
      return;
    }

    final batch = _pendingOnlineLookups
        .where((name) => !_categoryCache.containsKey(name))
        .take(100)
        .toList(growable: false);
    _pendingOnlineLookups.removeAll(batch);
    if (batch.isEmpty) return;

    _inFlightOnlineLookups.addAll(batch);
    _lookupCancelToken?.cancel('Superseded');
    final gen = ++_lookupGen;
    final cancelToken = CancelToken();
    _lookupCancelToken = cancelToken;

    try {
      final resolved = await apiClient.fetchTagCategories(
        account: account,
        tagNames: batch,
        cancelToken: cancelToken,
      );
      if (_disposed || cancelToken.isCancelled || gen != _lookupGen) return;
      var changed = false;
      for (final name in batch) {
        final category = resolved[name];
        if (category != null) {
          if (!_categoryCache.containsKey(name) ||
              _categoryCache[name] != category) {
            _cachePut(name, category);
            changed = true;
          }
        } else {
          // Cache miss so we don't repeatedly re-query unknown words.
          if (!_categoryCache.containsKey(name)) {
            _cachePut(name, null);
          }
        }
      }
      if (changed && !_disposed && gen == _lookupGen) {
        notifyListeners();
      }
    } catch (_) {
      // Non-fatal: leave words in default text color when offline or rate-limited.
    } finally {
      _inFlightOnlineLookups.removeAll(batch);
      if (_pendingOnlineLookups.isNotEmpty && !_disposed) {
        _scheduleOnlineBatchLookup();
      }
    }
  }

  static final RegExp _lineBreakPattern = RegExp(r'\r\n|\r|\n');
  static final RegExp _tokenOrSpacePattern = RegExp(r'\S+|\s+');

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final fullText = value.text;
    if (fullText.isEmpty) {
      return TextSpan(style: style, text: '');
    }

    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final colors = theme.colorScheme;
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;

    final children = <InlineSpan>[];

    void addStyledSlice(int start, int end, TextStyle? sliceStyle) {
      if (start >= end) return;
      if (composing.isValid &&
          !composing.isCollapsed &&
          composing.start < end &&
          composing.end > start) {
        final compStart = composing.start.clamp(start, end);
        final compEnd = composing.end.clamp(start, end);
        if (start < compStart) {
          children.add(
            TextSpan(
              text: fullText.substring(start, compStart),
              style: sliceStyle,
            ),
          );
        }
        final underlined = (sliceStyle ?? style ?? const TextStyle()).copyWith(
          decoration: TextDecoration.underline,
        );
        children.add(
          TextSpan(
            text: fullText.substring(compStart, compEnd),
            style: underlined,
          ),
        );
        if (compEnd < end) {
          children.add(
            TextSpan(
              text: fullText.substring(compEnd, end),
              style: sliceStyle,
            ),
          );
        }
      } else {
        children.add(
          TextSpan(
            text: fullText.substring(start, end),
            style: sliceStyle,
          ),
        );
      }
    }

    var cursor = 0;
    while (cursor < fullText.length) {
      final nlMatch = _lineBreakPattern.matchAsPrefix(fullText, cursor);
      if (nlMatch != null) {
        addStyledSlice(nlMatch.start, nlMatch.end, style);
        cursor = nlMatch.end;
        continue;
      }

      final nlIterator = _lineBreakPattern.allMatches(fullText, cursor).iterator;
      final lineEnd = nlIterator.moveNext()
          ? nlIterator.current.start
          : fullText.length;
      final line = fullText.substring(cursor, lineEnd);

      if (supportBlacklistSyntax && line.trimLeft().startsWith('#')) {
        final commentStyle = (style ?? const TextStyle()).copyWith(
          color: colors.onSurfaceVariant,
          fontStyle: FontStyle.italic,
        );
        addStyledSlice(cursor, lineEnd, commentStyle);
        cursor = lineEnd;
        continue;
      }

      for (final match in _tokenOrSpacePattern.allMatches(line)) {
        final tokenStart = cursor + match.start;
        final tokenEnd = cursor + match.end;
        final token = match.group(0)!;
        if (token.trim().isEmpty) {
          addStyledSlice(tokenStart, tokenEnd, style);
          continue;
        }

        final hasNegation = token.startsWith('-');
        final hasOptional = token.startsWith('~');
        final hasPrefix = hasNegation || hasOptional;
        final cleanWord = hasPrefix ? token.substring(1) : token;

        if (cleanWord.isEmpty) {
          addStyledSlice(tokenStart, tokenEnd, style);
          continue;
        }

        if (cleanWord.contains(':')) {
          final metaColor = colors.tertiary;
          final metaStyle = (style ?? const TextStyle()).copyWith(
            color: metaColor,
            fontWeight: FontWeight.w500,
          );
          if (hasPrefix) {
            final prefixStyle = (style ?? const TextStyle()).copyWith(
              color: hasNegation ? colors.error : colors.secondary,
              fontWeight: FontWeight.w600,
            );
            addStyledSlice(tokenStart, tokenStart + 1, prefixStyle);
            addStyledSlice(tokenStart + 1, tokenEnd, metaStyle);
          } else {
            addStyledSlice(tokenStart, tokenEnd, metaStyle);
          }
          continue;
        }

        final category = resolveTagCategory(cleanWord);
        if (category == null) {
          addStyledSlice(tokenStart, tokenEnd, style);
          continue;
        }

        final catColor = tagCategoryColor(
          PostTagCategory.fromApiId(category),
          brightness,
        );
        final tagStyle = (style ?? const TextStyle()).copyWith(
          color: catColor,
          fontWeight: FontWeight.w500,
        );
        if (hasPrefix) {
          final prefixStyle = (style ?? const TextStyle()).copyWith(
            color: hasNegation ? colors.error : catColor.withValues(alpha: 0.8),
            fontWeight: FontWeight.w600,
          );
          addStyledSlice(tokenStart, tokenStart + 1, prefixStyle);
          addStyledSlice(tokenStart + 1, tokenEnd, tagStyle);
        } else {
          addStyledSlice(tokenStart, tokenEnd, tagStyle);
        }
      }

      cursor = lineEnd;
    }

    return TextSpan(style: style, children: children);
  }

  @override
  void dispose() {
    _disposed = true;
    _lookupTimer?.cancel();
    _lookupCancelToken?.cancel('Disposed');
    _tagDatabaseRepository?.removeListener(_onTagDatabaseChanged);
    super.dispose();
  }
}
