import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'search_filters.dart';

/// The submitted search and one checkpoint from a branch's loaded results.
@immutable
class SearchForkBranchSnapshot {
  const SearchForkBranchSnapshot({
    required this.query,
    required this.filters,
    this.page = 1,
    this.pageParam = '1',
    this.anchorPostId,
    this.randomSeed,
  });

  static const maxNumericPage = 750;
  static final _keysetPattern = RegExp(r'^[ab]([1-9]\d*)$');

  final String query;
  final SearchFilters filters;
  final int page;
  final String pageParam;
  final int? anchorPostId;
  final int? randomSeed;

  bool get isValid {
    if (page < 1 ||
        (anchorPostId != null && anchorPostId! <= 0) ||
        (randomSeed != null && randomSeed! <= 0) ||
        SearchQuery(rawText: query, filters: filters).exceedsTagLimit) {
      return false;
    }
    if (pageParam == '$page') return page <= maxNumericPage;
    final cursorId = _keysetPattern.firstMatch(pageParam)?.group(1);
    return cursorId != null && int.tryParse(cursorId) != null;
  }

  factory SearchForkBranchSnapshot.fromJson(Map<String, dynamic> json) {
    final snapshot = SearchForkBranchSnapshot(
      query: json['query'] as String,
      filters: SearchFilters.fromJson(json['filters'] as Map<String, dynamic>),
      page: json['page'] as int,
      pageParam: json['pageParam'] as String,
      anchorPostId: json['anchorPostId'] as int?,
      randomSeed: json['randomSeed'] as int?,
    );
    if (!snapshot.isValid) throw const FormatException('Invalid fork branch');
    return snapshot;
  }

  Map<String, Object> toJson() => {
    'query': query,
    'filters': filters.toJson(),
    'page': page,
    'pageParam': pageParam,
    'anchorPostId': ?anchorPostId,
    'randomSeed': ?randomSeed,
  };
}

@immutable
class SavedSearchForkSession {
  const SavedSearchForkSession({
    required this.id,
    required this.name,
    required this.base,
    required this.fork,
    required this.showFork,
  });

  final String id;
  final String name;
  final SearchForkBranchSnapshot base;
  final SearchForkBranchSnapshot fork;
  final bool showFork;

  factory SavedSearchForkSession.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final name = (json['name'] as String).trim();
    if (id.isEmpty || name.isEmpty) {
      throw const FormatException('Invalid fork session');
    }
    return SavedSearchForkSession(
      id: id,
      name: name,
      base: SearchForkBranchSnapshot.fromJson(
        json['base'] as Map<String, dynamic>,
      ),
      fork: SearchForkBranchSnapshot.fromJson(
        json['fork'] as Map<String, dynamic>,
      ),
      showFork: json['showFork'] as bool,
    );
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'base': base.toJson(),
    'fork': fork.toJson(),
    'showFork': showFork,
  };
}

/// Device-local named comparisons. Each record can be recovered independently.
class SearchForkSessionRepository extends ChangeNotifier {
  SearchForkSessionRepository(this._prefs);

  static const _storageKey = 'e305.search_fork_sessions.v1';

  final SharedPreferences _prefs;
  late List<SavedSearchForkSession> _sessions = _loadSessions();
  Future<void> _pendingWrite = Future<void>.value();
  bool _disposed = false;

  List<SavedSearchForkSession> get sessions => List.unmodifiable(_sessions);

  SavedSearchForkSession? get(String id) {
    for (final session in _sessions) {
      if (session.id == id) return session;
    }
    return null;
  }

  List<SavedSearchForkSession> _loadSessions() {
    final records = _prefs.get(_storageKey);
    if (records is! List) return [];
    final sessions = <SavedSearchForkSession>[];
    final ids = <String>{};
    for (final record in records.whereType<String>()) {
      try {
        final session = SavedSearchForkSession.fromJson(
          jsonDecode(record) as Map<String, dynamic>,
        );
        if (ids.add(session.id)) sessions.add(session);
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    return sessions;
  }

  Future<SavedSearchForkSession?> save({
    String? id,
    required String name,
    required SearchForkBranchSnapshot base,
    required SearchForkBranchSnapshot fork,
    required bool showFork,
  }) => _write(() async {
    if (id != null && get(id) == null) return null;
    final cleanName = name.trim();
    if (cleanName.isEmpty || !base.isValid || !fork.isValid) {
      throw const FormatException('Invalid fork session');
    }
    final session = SavedSearchForkSession(
      id: id ?? _newId(),
      name: cleanName,
      base: base,
      fork: fork,
      showFork: showFork,
    );
    await _persist([
      session,
      ..._sessions.where((item) => item.id != session.id),
    ]);
    return session;
  });

  Future<bool> rename(String id, String name) => _write(() async {
    final session = get(id);
    if (session == null) return false;
    final cleanName = name.trim();
    if (cleanName.isEmpty) throw const FormatException('Invalid session name');
    final renamed = SavedSearchForkSession(
      id: id,
      name: cleanName,
      base: session.base,
      fork: session.fork,
      showFork: session.showFork,
    );
    await _persist([
      for (final item in _sessions) item.id == id ? renamed : item,
    ]);
    return true;
  });

  Future<bool> delete(String id) => _write(() async {
    if (get(id) == null) return false;
    await _persist(_sessions.where((session) => session.id != id).toList());
    return true;
  });

  String _newId() {
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    var id = '$timestamp';
    var suffix = 0;
    while (get(id) != null) {
      suffix++;
      id = '$timestamp-$suffix';
    }
    return id;
  }

  Future<T> _write<T>(Future<T> Function() action) {
    final result = _pendingWrite.then((_) => action());
    _pendingWrite = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _persist(List<SavedSearchForkSession> entries) async {
    final saved = await _prefs.setStringList(_storageKey, [
      for (final session in entries) jsonEncode(session.toJson()),
    ]);
    if (!saved) throw StateError('Could not write saved fork sessions');
    _sessions = entries;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
