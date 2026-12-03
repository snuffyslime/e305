import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// Persisted mapping between a downloaded file and its source e621/e926 post ID
/// so filename metadata updates work reliably even when the filename template
/// omits `{id}`.
class DownloadRecord {
  const DownloadRecord({
    required this.directory,
    required this.fileLocation,
    required this.fileName,
    required this.postId,
    this.siteHost,
    required this.downloadedAt,
  });

  final String directory;
  final String fileLocation;
  final String fileName;
  final int postId;
  final String? siteHost;
  final DateTime downloadedAt;
}

/// Lightweight SQLite index tracking files downloaded by e305.
class DownloadRecordStore {
  DownloadRecordStore({
    Future<Directory> Function()? baseDirectoryProvider,
    bool inMemory = false,
  }) : _baseDirectoryProvider =
           baseDirectoryProvider ?? getApplicationSupportDirectory,
       _isInMemory = inMemory;

  factory DownloadRecordStore.inMemory() => DownloadRecordStore(inMemory: true);

  static const String fileName = 'download_records.sqlite';

  final Future<Directory> Function() _baseDirectoryProvider;
  final bool _isInMemory;

  Database? _db;
  Future<void>? _openFuture;

  bool get isOpen => _db != null;

  Future<void> open() {
    if (_db != null) return Future<void>.value();
    return _openFuture ??= _doOpen().whenComplete(() {
      _openFuture = null;
    });
  }

  Future<void> _doOpen() async {
    if (_db != null) return;
    final Database db;
    if (_isInMemory) {
      db = sqlite3.openInMemory();
    } else {
      final dir = await _baseDirectoryProvider();
      await dir.create(recursive: true);
      final path = '${dir.path}${Platform.pathSeparator}$fileName';
      db = sqlite3.open(path);
    }
    _initSchema(db);
    _db = db;
  }

  void close() {
    _db?.dispose();
    _db = null;
    _openFuture = null;
  }

  Database get _requireDb {
    final db = _db;
    if (db == null) {
      throw StateError('DownloadRecordStore must be opened before use.');
    }
    return db;
  }

  void _initSchema(Database db) {
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    db.execute('PRAGMA temp_store = MEMORY;');
    db.execute('PRAGMA busy_timeout = 5000;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS downloaded_files (
        directory TEXT NOT NULL,
        file_location TEXT NOT NULL,
        file_name TEXT NOT NULL,
        post_id INTEGER NOT NULL,
        site_host TEXT,
        downloaded_at INTEGER NOT NULL,
        PRIMARY KEY (directory, file_location)
      );
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_downloaded_files_dir_name
      ON downloaded_files (directory, file_name);
    ''');
  }

  /// Inserts or updates a record for a newly downloaded file.
  Future<void> recordDownload({
    required String directory,
    required String fileLocation,
    required String fileName,
    required int postId,
    String? siteHost,
    DateTime? downloadedAt,
  }) async {
    await open();
    final ts = (downloadedAt ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    _requireDb.execute(
      '''
      INSERT INTO downloaded_files
        (directory, file_location, file_name, post_id, site_host, downloaded_at)
      VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(directory, file_location) DO UPDATE SET
        file_name = excluded.file_name,
        post_id = excluded.post_id,
        site_host = excluded.site_host,
        downloaded_at = excluded.downloaded_at
      ''',
      [directory, fileLocation, fileName, postId, siteHost, ts],
    );
  }

  /// Resolves the recorded post ID for a file in [directory], checking both
  /// exact [fileLocation] and fallback [fileName].
  Future<int?> findPostId({
    required String directory,
    required String fileLocation,
    required String fileName,
  }) async {
    await open();
    final byLoc = _requireDb.select(
      '''
      SELECT post_id FROM downloaded_files
      WHERE directory = ? AND file_location = ?
      LIMIT 1
      ''',
      [directory, fileLocation],
    );
    if (byLoc.isNotEmpty) {
      return byLoc.first['post_id'] as int?;
    }
    final byName = _requireDb.select(
      '''
      SELECT post_id FROM downloaded_files
      WHERE directory = ? AND file_name = ?
      ORDER BY downloaded_at DESC
      LIMIT 1
      ''',
      [directory, fileName],
    );
    if (byName.isNotEmpty) {
      return byName.first['post_id'] as int?;
    }
    return null;
  }

  /// Updates the tracked location and filename after an in-place rename.
  Future<void> updateAfterRename({
    required String directory,
    required String oldLocation,
    required String newLocation,
    required String newFileName,
    required int postId,
    String? siteHost,
  }) async {
    await open();
    final db = _requireDb;
    final nowTs = DateTime.now().toUtc().millisecondsSinceEpoch;
    db.execute('BEGIN TRANSACTION');
    try {
      if (oldLocation != newLocation) {
        db.execute(
          'DELETE FROM downloaded_files WHERE directory = ? AND file_location = ?',
          [directory, oldLocation],
        );
      }
      db.execute(
        '''
        INSERT INTO downloaded_files
          (directory, file_location, file_name, post_id, site_host, downloaded_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(directory, file_location) DO UPDATE SET
          file_name = excluded.file_name,
          post_id = excluded.post_id,
          site_host = COALESCE(excluded.site_host, downloaded_files.site_host)
        ''',
        [directory, newLocation, newFileName, postId, siteHost, nowTs],
      );
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Lists all download records stored for [directory].
  Future<List<DownloadRecord>> listForDirectory(String directory) async {
    await open();
    final rows = _requireDb.select(
      '''
      SELECT directory, file_location, file_name, post_id, site_host, downloaded_at
      FROM downloaded_files
      WHERE directory = ?
      ORDER BY downloaded_at DESC
      ''',
      [directory],
    );
    return [
      for (final row in rows)
        DownloadRecord(
          directory: row['directory'] as String,
          fileLocation: row['file_location'] as String,
          fileName: row['file_name'] as String,
          postId: row['post_id'] as int,
          siteHost: row['site_host'] as String?,
          downloadedAt: DateTime.fromMillisecondsSinceEpoch(
            row['downloaded_at'] as int,
            isUtc: true,
          ),
        ),
    ];
  }
}
