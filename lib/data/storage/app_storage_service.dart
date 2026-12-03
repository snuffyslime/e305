import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../posts/download_filename_template.dart';
import '../security/network_security.dart';

/// Directory picked by the user via the native OS folder picker or path entry.
class PickedDirectory {
  const PickedDirectory({required this.location, required this.label});

  /// Filesystem path or Android SAF `content://` tree URI.
  final String location;

  /// Human-readable folder label for display in Settings.
  final String label;
}

/// Local media file picked by the user for uploading to e621/e926.
class PickedMediaFile {
  const PickedMediaFile({
    required this.path,
    required this.name,
    required this.sizeBytes,
    this.mimeType,
  });

  /// Local filesystem path readable by `dart:io` and Dio multipart uploads.
  final String path;

  /// Display filename including extension (e.g. `artwork.png`).
  final String name;

  /// File size in bytes.
  final int sizeBytes;

  /// Optional MIME type reported by the OS picker.
  final String? mimeType;

  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  bool get isImage =>
      const {'png', 'jpg', 'jpeg', 'gif', 'webp'}.contains(extension) ||
      (mimeType?.startsWith('image/') ?? false);

  bool get isVideo =>
      const {'mp4', 'webm'}.contains(extension) ||
      (mimeType?.startsWith('video/') ?? false);
}

/// A file discovered inside a storage directory (filesystem or SAF tree).
class StoredFileEntry {
  const StoredFileEntry({
    required this.name,
    required this.location,
    this.isContentUri = false,
  });

  /// Display filename including extension (e.g. `artist-4005902.png`).
  final String name;

  /// Full filesystem path or Android SAF document `content://` URI.
  final String location;

  /// Whether [location] is an Android SAF content URI.
  final bool isContentUri;
}

/// Result of writing or renaming a file inside a storage directory.
class StoredFileWriteResult {
  const StoredFileWriteResult({required this.name, required this.location});

  final String name;
  final String location;
}

/// Cross-platform directory storage abstraction handling both standard
/// filesystem directories and Android Storage Access Framework (`content://`)
/// tree URIs.
abstract class AppStorageService {
  /// Whether the current platform provides a native OS folder picker dialog.
  bool get supportsNativeDirectoryPicker;

  /// Whether the current platform provides a native OS media file picker dialog.
  bool get supportsNativeFilePicker;

  /// Opens the native folder picker (Android SAF `ACTION_OPEN_DOCUMENT_TREE`),
  /// returning `null` if cancelled or unsupported.
  Future<PickedDirectory?> pickDirectory();

  /// Opens the native media file picker (Android SAF `ACTION_OPEN_DOCUMENT`),
  /// returning a local readable copy or `null` if cancelled or unsupported.
  Future<PickedMediaFile?> pickMediaFile();

  /// Opens the native multi-file media picker (Android SAF
  /// `ACTION_OPEN_DOCUMENT` with `EXTRA_ALLOW_MULTIPLE`), returning local
  /// readable copies in selection order or an empty list if cancelled.
  Future<List<PickedMediaFile>> pickMediaFiles();

  /// Resolves the default directory for app backups when no custom directory is set.
  Future<String> resolveDefaultBackupDirectory();

  /// Writes UTF-8 text to a single fixed filename inside [directory],
  /// overwriting any existing file with the same name in place.
  Future<String> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  });

  /// Reads UTF-8 text from [fileName] inside [directory], or returns `null` if
  /// the file does not exist.
  Future<String?> readTextFile({
    required String directory,
    required String fileName,
  });

  /// Copies a local temporary file at [sourcePath] into [directory] under
  /// [fileName], overwriting any existing file with the same name.
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  });

  /// Lists all non-directory files inside [directory] (including nested
  /// subfolders, using `/`-separated relative names).
  Future<List<StoredFileEntry>> listFiles(String directory);

  /// Renames or moves [entry] inside [directory] to [newFileName] (which may
  /// include `/`-separated subfolders).
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  });

  /// Returns a friendly human-readable label for a configured directory setting.
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  });
}

/// Default implementation of [AppStorageService] backed by `dart:io` for
/// filesystem paths and `MethodChannel('org.snuffyslime.e305/storage')` for
/// Android SAF `content://` tree URIs.
class DefaultAppStorageService implements AppStorageService {
  DefaultAppStorageService({
    MethodChannel? channel,
    this.platformOverride,
    Future<Directory> Function()? documentsDirResolver,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _documentsDirResolver =
           documentsDirResolver ?? getApplicationDocumentsDirectory;

  static const String channelName = 'org.snuffyslime.e305/storage';
  static const String defaultSubfolderName = 'e305';

  final MethodChannel _channel;
  final TargetPlatform? platformOverride;
  final Future<Directory> Function() _documentsDirResolver;

  TargetPlatform get _platform => platformOverride ?? defaultTargetPlatform;

  bool get _supportsNativePickers =>
      !kIsWeb &&
      (_platform == TargetPlatform.android ||
          _platform == TargetPlatform.iOS ||
          _platform == TargetPlatform.linux ||
          _platform == TargetPlatform.macOS ||
          _platform == TargetPlatform.windows);

  @override
  bool get supportsNativeDirectoryPicker => _supportsNativePickers;

  @override
  bool get supportsNativeFilePicker => _supportsNativePickers;

  static bool isContentUri(String location) =>
      location.trim().startsWith('content://');

  /// Maps common media/file extensions to MIME types for SAF document creation.
  static String mimeTypeForExtension(String ext) {
    final normalized = ext.trim().toLowerCase().replaceFirst('.', '');
    return switch (normalized) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'mp4' => 'video/mp4',
      'webm' => 'video/webm',
      'swf' => 'application/x-shockwave-flash',
      'json' => 'application/json',
      _ => 'application/octet-stream',
    };
  }

  @override
  Future<PickedDirectory?> pickDirectory() async {
    if (!supportsNativeDirectoryPicker) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickDirectory',
      );
      if (raw == null) return null;
      final uri = (raw['uri'] as String?)?.trim();
      if (uri == null || uri.isEmpty) return null;
      final label = (raw['label'] as String?)?.trim();
      return PickedDirectory(
        location: uri,
        label: (label != null && label.isNotEmpty) ? label : uri,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'Could not open folder picker.');
    }
  }

  @override
  Future<PickedMediaFile?> pickMediaFile() async {
    if (!supportsNativeFilePicker) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickMediaFile',
      );
      return _parsePickedMediaMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'Could not open file picker.');
    }
  }

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async {
    if (!supportsNativeFilePicker) return const [];
    try {
      final rawList = await _channel.invokeListMethod<dynamic>(
        'pickMediaFiles',
      );
      if (rawList == null || rawList.isEmpty) return const [];
      final picked = <PickedMediaFile>[];
      for (final item in rawList) {
        if (item is Map) {
          final parsed = _parsePickedMediaMap(Map<String, dynamic>.from(item));
          if (parsed != null) picked.add(parsed);
        }
      }
      return picked;
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'Could not open file picker.');
    }
  }

  PickedMediaFile? _parsePickedMediaMap(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final path = (raw['path'] as String?)?.trim();
    if (path == null || path.isEmpty) return null;
    final name = (raw['name'] as String?)?.trim();
    final size = (raw['size'] as num?)?.toInt() ?? 0;
    final mimeType = (raw['mimeType'] as String?)?.trim();
    return PickedMediaFile(
      path: path,
      name: (name != null && name.isNotEmpty)
          ? name
          : path.split(RegExp(r'[/\\]')).last,
      sizeBytes: size,
      mimeType: mimeType,
    );
  }

  @override
  Future<String> resolveDefaultBackupDirectory() async {
    final docs = await _documentsDirResolver();
    final dir = Directory(
      '${docs.path}${Platform.pathSeparator}$defaultSubfolderName',
    );
    await dir.create(recursive: true);
    return dir.path;
  }

  static String _formatRelativeName(
    ({List<String> directories, String fileName}) parts,
  ) {
    if (parts.directories.isEmpty) return parts.fileName;
    return '${parts.directories.join('/')}/${parts.fileName}';
  }

  static String _trimTrailingSeparators(String path) {
    var out = path;
    while (out.length > 1 &&
        (out.endsWith(Platform.pathSeparator) || out.endsWith('/'))) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static String _resolveFilesystemPath(
    String directory,
    ({List<String> directories, String fileName}) parts,
  ) {
    final base = _trimTrailingSeparators(directory);
    final resolved = <String>[
      base,
      ...parts.directories,
      parts.fileName,
    ].join(Platform.pathSeparator);
    if (!NetworkSecurity.isPathWithinDirectory(resolved, base)) {
      throw StateError('Blocked unsafe file path outside target directory.');
    }
    return resolved;
  }

  static Future<void> _cleanupEmptyParentDirs(
    Directory startDir,
    Directory rootDir,
  ) async {
    try {
      final rootPath = _trimTrailingSeparators(rootDir.path);
      var current = startDir;
      while (true) {
        final currentPath = _trimTrailingSeparators(current.path);
        if (currentPath == rootPath || !currentPath.startsWith(rootPath)) {
          break;
        }
        if (!await current.exists()) break;
        final isEmpty = await current.list(followLinks: false).isEmpty;
        if (!isEmpty) break;
        await current.delete();
        final parent = current.parent;
        if (_trimTrailingSeparators(parent.path) == currentPath) break;
        current = parent;
      }
    } catch (_) {
      // Non-fatal cleanup.
    }
  }

  @override
  Future<String> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  }) async {
    final parts = splitDownloadRelativePath(fileName);
    final normalizedName = _formatRelativeName(parts);
    if (isContentUri(directory)) {
      try {
        final result = await _channel.invokeMethod<String>('writeTextFile', {
          'treeUri': directory,
          'fileName': normalizedName,
          'content': content,
          'mimeType': mimeType,
        });
        return result ?? '$directory/$normalizedName';
      } on PlatformException catch (error) {
        throw StateError(error.message ?? 'Could not write $normalizedName.');
      }
    }

    final filePath = _resolveFilesystemPath(directory, parts);
    final file = File(filePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return filePath;
  }

  @override
  Future<String?> readTextFile({
    required String directory,
    required String fileName,
  }) async {
    final parts = splitDownloadRelativePath(fileName);
    final normalizedName = _formatRelativeName(parts);
    if (isContentUri(directory)) {
      try {
        return await _channel.invokeMethod<String>('readTextFile', {
          'treeUri': directory,
          'fileName': normalizedName,
        });
      } on PlatformException catch (error) {
        throw StateError(error.message ?? 'Could not read $normalizedName.');
      }
    }

    final filePath = _resolveFilesystemPath(directory, parts);
    final file = File(filePath);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    final parts = splitDownloadRelativePath(fileName);
    final normalizedName = _formatRelativeName(parts);
    if (isContentUri(directory)) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'copyFileToTree',
          {
            'treeUri': directory,
            'sourcePath': sourcePath,
            'fileName': normalizedName,
            'mimeType': mimeType,
          },
        );
        final uri = (raw?['uri'] as String?) ?? '$directory/$normalizedName';
        final actualName = (raw?['name'] as String?) ?? normalizedName;
        return StoredFileWriteResult(name: actualName, location: uri);
      } on PlatformException catch (error) {
        throw StateError(error.message ?? 'Could not save $normalizedName.');
      }
    }

    final destination = _resolveFilesystemPath(directory, parts);
    final destFile = File(destination);
    await destFile.parent.create(recursive: true);
    final sourceFile = File(sourcePath);
    if (sourceFile.path != destination) {
      try {
        await sourceFile.rename(destination);
      } catch (_) {
        await sourceFile.copy(destination);
        try {
          if (await sourceFile.exists()) {
            await sourceFile.delete();
          }
        } catch (_) {
          // Ignore temp cleanup failure.
        }
      }
    }
    return StoredFileWriteResult(name: normalizedName, location: destination);
  }

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async {
    if (isContentUri(directory)) {
      try {
        final rawList = await _channel.invokeListMethod<dynamic>(
          'listFilesInTree',
          {'treeUri': directory},
        );
        if (rawList == null) return const [];
        final entries = <StoredFileEntry>[];
        for (final item in rawList) {
          if (item is Map) {
            final uri = item['uri'] as String?;
            final name = item['name'] as String?;
            if (uri != null &&
                uri.isNotEmpty &&
                name != null &&
                name.isNotEmpty) {
              entries.add(
                StoredFileEntry(name: name, location: uri, isContentUri: true),
              );
            }
          }
        }
        return entries;
      } on PlatformException catch (error) {
        throw StateError(
          error.message ?? 'Could not list files in selected folder.',
        );
      }
    }

    final dir = Directory(directory);
    if (!await dir.exists()) return const [];
    final basePath = _trimTrailingSeparators(dir.path);
    final entries = <StoredFileEntry>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final entityPath = entity.path;
        String relative;
        if (entityPath.startsWith('$basePath${Platform.pathSeparator}')) {
          relative = entityPath.substring(basePath.length + 1);
        } else if (entityPath.startsWith('$basePath/')) {
          relative = entityPath.substring(basePath.length + 1);
        } else {
          relative = entityPath.split(Platform.pathSeparator).last;
        }
        if (Platform.pathSeparator != '/') {
          relative = relative.replaceAll(Platform.pathSeparator, '/');
        }
        if (relative.isNotEmpty) {
          entries.add(
            StoredFileEntry(
              name: relative,
              location: entityPath,
              isContentUri: false,
            ),
          );
        }
      }
    }
    return entries;
  }

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async {
    final parts = splitDownloadRelativePath(newFileName);
    final normalizedNewName = _formatRelativeName(parts);
    if (entry.isContentUri || isContentUri(directory)) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'renameDocument',
          {
            if (isContentUri(directory)) 'treeUri': directory,
            'documentUri': entry.location,
            'currentName': entry.name,
            'newFileName': normalizedNewName,
          },
        );
        final newUri = (raw?['uri'] as String?) ?? entry.location;
        final actualName = (raw?['name'] as String?) ?? normalizedNewName;
        return StoredFileWriteResult(name: actualName, location: newUri);
      } on PlatformException catch (error) {
        throw StateError(error.message ?? 'Could not rename "${entry.name}".');
      }
    }

    final rootDir = Directory(directory);
    final newPath = _resolveFilesystemPath(directory, parts);
    final file = File(entry.location);
    final oldParent = file.parent;
    if (file.path != newPath) {
      await File(newPath).parent.create(recursive: true);
      try {
        await file.rename(newPath);
      } catch (_) {
        await file.copy(newPath);
        if (await file.exists()) {
          await file.delete();
        }
      }
      await _cleanupEmptyParentDirs(oldParent, rootDir);
    }
    return StoredFileWriteResult(name: normalizedNewName, location: newPath);
  }

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) {
    final trimmedDir = directory?.trim();
    if (trimmedDir == null || trimmedDir.isEmpty) {
      return defaultDescription;
    }
    final trimmedLabel = label?.trim();
    if (trimmedLabel != null && trimmedLabel.isNotEmpty) {
      return trimmedLabel;
    }
    return trimmedDir;
  }
}
