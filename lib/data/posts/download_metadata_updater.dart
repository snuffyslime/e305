import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../accounts/account_repository.dart';
import '../api/e621_api_client.dart';
import '../settings/app_settings.dart';
import '../storage/app_storage_service.dart';
import 'download_filename_template.dart';
import 'download_record_store.dart';
import 'post_downloader.dart';
import 'post_summary.dart';

/// Live progress emitted while scanning and renaming downloaded files.
class DownloadMetadataUpdateProgress {
  const DownloadMetadataUpdateProgress({
    required this.processed,
    required this.total,
    required this.statusLabel,
  });

  final int processed;
  final int total;
  final String statusLabel;

  double? get fraction => total > 0 ? (processed / total).clamp(0.0, 1.0) : null;
}

/// Summary returned after updating downloaded filenames with fresh post metadata.
class DownloadMetadataUpdateResult {
  const DownloadMetadataUpdateResult({
    required this.totalScanned,
    required this.matchedPosts,
    required this.renamed,
    required this.unchanged,
    required this.skipped,
    required this.failed,
    this.cancelled = false,
    this.message,
  });

  final int totalScanned;
  final int matchedPosts;
  final int renamed;
  final int unchanged;
  final int skipped;
  final int failed;
  final bool cancelled;
  final String? message;

  String buildSummaryMessage() {
    if (message != null && message!.isNotEmpty) return message!;
    if (cancelled) {
      return 'Update cancelled ($renamed renamed so far).';
    }
    if (totalScanned == 0) {
      return 'No downloaded media files found in the download folder.';
    }
    if (matchedPosts == 0) {
      return 'No matching e621/e926 posts found for $totalScanned file${totalScanned == 1 ? '' : 's'}.';
    }
    final parts = <String>[
      'Renamed $renamed',
      if (unchanged > 0) '$unchanged unchanged',
      if (skipped > 0) '$skipped skipped',
      if (failed > 0) '$failed failed',
    ];
    return '${parts.join(', ')}.';
  }
}

/// Refreshes downloaded media filenames in place by fetching fresh post
/// metadata (tags, artists, characters, species, favorites, score, rating, etc.)
/// and re-applying the active [AppSettings.downloadFilenameTemplate].
class DownloadMetadataUpdater {
  DownloadMetadataUpdater({
    required this._accountRepository,
    required this._settingsRepository,
    required this._apiClient,
    required this._storageService,
    this.downloadRecordStore,
    this.platformOverride,
    DirectoryResolver? downloadsDirResolver,
    DirectoryResolver? documentsDirResolver,
  }) : _downloadsDirResolver = downloadsDirResolver ?? getDownloadsDirectory,
       _documentsDirResolver =
           documentsDirResolver ?? getApplicationDocumentsDirectory;

  static const Set<String> _mediaExtensions = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'mp4',
    'webm',
    'swf',
  };

  final AccountRepository _accountRepository;
  final SettingsRepository _settingsRepository;
  final E621ApiClient _apiClient;
  final AppStorageService _storageService;
  final DownloadRecordStore? downloadRecordStore;
  final TargetPlatform? platformOverride;
  final DirectoryResolver _downloadsDirResolver;
  final DirectoryResolver _documentsDirResolver;

  TargetPlatform get _platform => platformOverride ?? defaultTargetPlatform;

  bool get _isMobile =>
      _platform == TargetPlatform.android || _platform == TargetPlatform.iOS;

  /// Resolves the directory whose downloaded files will be scanned & renamed,
  /// or returns `null` when using mobile OS Photos Gallery (which does not
  /// expose arbitrary in-place file renaming without a custom download folder).
  Future<String?> resolveTargetDirectory() async {
    final customDir = _settingsRepository.settings.downloadDirectory?.trim();
    if (customDir != null && customDir.isNotEmpty) {
      return customDir;
    }
    if (_isMobile) {
      final docs = await _documentsDirResolver();
      if (docs == null) return null;
      final fallbackDir = Directory(
        '${docs.path}${Platform.pathSeparator}${DefaultPostDownloadService.galleryAlbumName}',
      );
      if (await fallbackDir.exists()) {
        return fallbackDir.path;
      }
      return null;
    }
    final baseDir =
        await _downloadsDirResolver() ?? await _documentsDirResolver();
    if (baseDir == null) return null;
    return '${baseDir.path}${Platform.pathSeparator}${DefaultPostDownloadService.galleryAlbumName}';
  }

  /// Scans downloaded media files, fetches fresh tags/favorites/score metadata
  /// from the active account's site, and renames changed files in place.
  Future<DownloadMetadataUpdateResult> updateDownloadedFilenames({
    void Function(DownloadMetadataUpdateProgress progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final account = _accountRepository.activeAccount;
    if (account == null) {
      return const DownloadMetadataUpdateResult(
        totalScanned: 0,
        matchedPosts: 0,
        renamed: 0,
        unchanged: 0,
        skipped: 0,
        failed: 0,
        message: 'Sign in or select a site first to fetch updated post tags.',
      );
    }

    final customDir = _settingsRepository.settings.downloadDirectory?.trim();
    final targetDir = await resolveTargetDirectory();
    if (targetDir == null) {
      return const DownloadMetadataUpdateResult(
        totalScanned: 0,
        matchedPosts: 0,
        renamed: 0,
        unchanged: 0,
        skipped: 0,
        failed: 0,
        message:
            'Choose a custom download folder above to update downloaded filenames in place.',
      );
    }

    onProgress?.call(
      const DownloadMetadataUpdateProgress(
        processed: 0,
        total: 0,
        statusLabel: 'Scanning download folder…',
      ),
    );

    final allEntries = await _storageService.listFiles(targetDir);
    if (cancelToken?.isCancelled ?? false) {
      return const DownloadMetadataUpdateResult(
        totalScanned: 0,
        matchedPosts: 0,
        renamed: 0,
        unchanged: 0,
        skipped: 0,
        failed: 0,
        cancelled: true,
      );
    }

    final mediaEntries = allEntries
        .where((e) => _isMediaFileName(e.name))
        .toList(growable: false);
    if (mediaEntries.isEmpty) {
      return DownloadMetadataUpdateResult(
        totalScanned: 0,
        matchedPosts: 0,
        renamed: 0,
        unchanged: 0,
        skipped: 0,
        failed: 0,
        message: (_isMobile && (customDir == null || customDir.isEmpty))
            ? 'Choose a custom download folder to rename downloaded files in place.'
            : 'No downloaded media files found in the download folder.',
      );
    }

    // Resolve each file's post ID using the local download record index first,
    // falling back to filename ID extraction.
    final entryPostIds = <StoredFileEntry, int>{};
    var skipped = 0;
    for (final entry in mediaEntries) {
      int? postId;
      final store = downloadRecordStore;
      if (store != null) {
        try {
          postId = await store.findPostId(
            directory: targetDir,
            fileLocation: entry.location,
            fileName: entry.name,
          );
        } catch (_) {
          // Fall back to filename parsing.
        }
      }
      postId ??= extractPostIdFromFileName(entry.name);
      if (postId != null && postId > 0) {
        entryPostIds[entry] = postId;
      } else {
        skipped++;
      }
    }

    if (entryPostIds.isEmpty) {
      return DownloadMetadataUpdateResult(
        totalScanned: mediaEntries.length,
        matchedPosts: 0,
        renamed: 0,
        unchanged: 0,
        skipped: skipped,
        failed: 0,
      );
    }

    final uniqueIds = entryPostIds.values.toSet().toList(growable: false);
    onProgress?.call(
      DownloadMetadataUpdateProgress(
        processed: 0,
        total: entryPostIds.length,
        statusLabel:
            'Fetching latest metadata for ${uniqueIds.length} post${uniqueIds.length == 1 ? '' : 's'}…',
      ),
    );

    final fetchedPosts = await _apiClient.fetchPostsByIdsExtended(
      account: account,
      ids: uniqueIds,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled ?? false) {
      return DownloadMetadataUpdateResult(
        totalScanned: mediaEntries.length,
        matchedPosts: 0,
        renamed: 0,
        unchanged: 0,
        skipped: skipped,
        failed: 0,
        cancelled: true,
      );
    }

    final postsById = <int, PostSummary>{
      for (final post in fetchedPosts) post.id: post,
    };

    final template = _settingsRepository.settings.downloadFilenameTemplate;
    final occupiedNames = <String>{
      for (final entry in allEntries) entry.name.toLowerCase(),
    };

    var processed = 0;
    var renamed = 0;
    var unchanged = 0;
    var failed = 0;
    var matchedPosts = 0;
    final total = entryPostIds.length;

    for (final pair in entryPostIds.entries) {
      if (cancelToken?.isCancelled ?? false) {
        return DownloadMetadataUpdateResult(
          totalScanned: mediaEntries.length,
          matchedPosts: matchedPosts,
          renamed: renamed,
          unchanged: unchanged,
          skipped: skipped,
          failed: failed,
          cancelled: true,
        );
      }

      final entry = pair.key;
      final postId = pair.value;
      final post = postsById[postId];
      processed++;

      if (post == null) {
        skipped++;
        onProgress?.call(
          DownloadMetadataUpdateProgress(
            processed: processed,
            total: total,
            statusLabel: 'Updating $processed / $total…',
          ),
        );
        continue;
      }

      matchedPosts++;
      final desiredBaseName = formatPostDownloadFileName(
        template: template,
        summary: post,
        detail: post.preloadedDetail,
        siteName: account.host,
      );

      // Preserve the file's actual on-disk extension if different from API ext.
      final desiredName = _preserveOriginalExtension(
        desiredName: desiredBaseName,
        originalName: entry.name,
      );

      if (desiredName == entry.name) {
        unchanged++;
        onProgress?.call(
          DownloadMetadataUpdateProgress(
            processed: processed,
            total: total,
            statusLabel: 'Updating $processed / $total…',
          ),
        );
        continue;
      }

      final targetName = _resolveCollisionFreeName(
        desiredName: desiredName,
        currentName: entry.name,
        occupiedLowerNames: occupiedNames,
      );

      if (targetName == entry.name) {
        unchanged++;
        continue;
      }

      try {
        final result = await _storageService.renameFile(
          directory: targetDir,
          entry: entry,
          newFileName: targetName,
        );
        occupiedNames.remove(entry.name.toLowerCase());
        occupiedNames.add(result.name.toLowerCase());
        renamed++;

        final store = downloadRecordStore;
        if (store != null) {
          try {
            await store.updateAfterRename(
              directory: targetDir,
              oldLocation: entry.location,
              newLocation: result.location,
              newFileName: result.name,
              postId: postId,
              siteHost: account.host,
            );
          } catch (_) {
            // Non-fatal index update failure.
          }
        }
      } catch (_) {
        failed++;
      }

      onProgress?.call(
        DownloadMetadataUpdateProgress(
          processed: processed,
          total: total,
          statusLabel: 'Updating $processed / $total…',
        ),
      );
    }

    return DownloadMetadataUpdateResult(
      totalScanned: mediaEntries.length,
      matchedPosts: matchedPosts,
      renamed: renamed,
      unchanged: unchanged,
      skipped: skipped,
      failed: failed,
    );
  }

  static bool _isMediaFileName(String fileName) {
    final leaf = splitDownloadRelativePath(fileName).fileName;
    final dotIdx = leaf.lastIndexOf('.');
    if (dotIdx <= 0 || dotIdx == leaf.length - 1) return false;
    final ext = leaf.substring(dotIdx + 1).toLowerCase();
    return _mediaExtensions.contains(ext);
  }

  static String _preserveOriginalExtension({
    required String desiredName,
    required String originalName,
  }) {
    final origParts = splitDownloadRelativePath(originalName);
    final desiredParts = splitDownloadRelativePath(desiredName);
    final origDot = origParts.fileName.lastIndexOf('.');
    final desiredDot = desiredParts.fileName.lastIndexOf('.');
    if (origDot <= 0 || desiredDot <= 0) return desiredName;
    final origExt = origParts.fileName.substring(origDot + 1).toLowerCase();
    final desiredExt =
        desiredParts.fileName.substring(desiredDot + 1).toLowerCase();
    if (origExt == desiredExt) return desiredName;
    final updatedLeaf =
        '${desiredParts.fileName.substring(0, desiredDot)}.$origExt';
    if (desiredParts.directories.isEmpty) return updatedLeaf;
    return '${desiredParts.directories.join('/')}/$updatedLeaf';
  }

  static String _resolveCollisionFreeName({
    required String desiredName,
    required String currentName,
    required Set<String> occupiedLowerNames,
  }) {
    final lowerDesired = desiredName.toLowerCase();
    final lowerCurrent = currentName.toLowerCase();
    if (lowerDesired == lowerCurrent ||
        !occupiedLowerNames.contains(lowerDesired)) {
      return desiredName;
    }
    final parts = splitDownloadRelativePath(desiredName);
    final prefix = parts.directories.isEmpty
        ? ''
        : '${parts.directories.join('/')}/';
    final dotIdx = parts.fileName.lastIndexOf('.');
    final stem = dotIdx > 0
        ? parts.fileName.substring(0, dotIdx)
        : parts.fileName;
    final ext = dotIdx > 0 ? parts.fileName.substring(dotIdx) : '';
    var counter = 2;
    while (counter < 10000) {
      final candidate = '$prefix${stem}_$counter$ext';
      final lowerCandidate = candidate.toLowerCase();
      if (lowerCandidate == lowerCurrent ||
          !occupiedLowerNames.contains(lowerCandidate)) {
        return candidate;
      }
      counter++;
    }
    return desiredName;
  }
}
