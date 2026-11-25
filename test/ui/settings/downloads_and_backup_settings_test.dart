import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/backup/backup_service.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/download_metadata_updater.dart';
import 'package:e305/data/posts/download_record_store.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryStorageService implements AppStorageService {
  _InMemoryStorageService({this.pickedDirectoryToReturn});

  PickedDirectory? pickedDirectoryToReturn;
  final Map<String, Map<String, String>> filesByDir = {};

  @override
  bool get supportsNativeDirectoryPicker => pickedDirectoryToReturn != null;

  @override
  bool get supportsNativeFilePicker => false;

  @override
  Future<PickedDirectory?> pickDirectory() async => pickedDirectoryToReturn;

  @override
  Future<PickedMediaFile?> pickMediaFile() async => null;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => const [];

  @override
  Future<String> resolveDefaultBackupDirectory() async => '/default/backup';

  @override
  Future<String> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  }) async {
    filesByDir.putIfAbsent(directory, () => {})[fileName] = content;
    return '$directory/$fileName';
  }

  @override
  Future<String?> readTextFile({
    required String directory,
    required String fileName,
  }) async {
    return filesByDir[directory]?[fileName];
  }

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    filesByDir.putIfAbsent(directory, () => {})[fileName] = sourcePath;
    return StoredFileWriteResult(
      name: fileName,
      location: '$directory/$fileName',
    );
  }

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async {
    final files = filesByDir[directory];
    if (files == null) return const [];
    return [
      for (final name in files.keys)
        StoredFileEntry(name: name, location: '$directory/$name'),
    ];
  }

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async {
    final files = filesByDir.putIfAbsent(directory, () => {});
    final content = files.remove(entry.name) ?? '';
    files[newFileName] = content;
    return StoredFileWriteResult(
      name: newFileName,
      location: '$directory/$newFileName',
    );
  }

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) {
    if (directory == null || directory.isEmpty) return defaultDescription;
    if (label != null && label.isNotEmpty) return label;
    return directory;
  }
}

class _StubPostsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode([
        {
          'id': 7771001,
          'rating': 's',
          'files': {
            'meta': {'ext': 'png'},
            'original': {'width': 800, 'height': 600},
          },
          'stats': {
            'score': {'total': 210, 'up': 215, 'down': -5},
            'favorites': 99,
            'is_favorited': true,
          },
          'tags': {
            'artist': ['fresh_artist'],
          },
        },
      ]),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets(
    'SettingsSheet supports custom download directory, filename template chips, metadata updater, and single-file backup with API key warning',
    (tester) async {
      const downloadDirPath = 'content://tree/custom_downloads';
      const backupDirPath = 'content://tree/custom_backup';

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e926.net',
        username: 'tester',
        apiKey: 'secret-key',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = _StubPostsAdapter(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDb = FollowedTagsDatabase.inMemory();
      final followed = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: apiClient,
        database: followedDb,
      );
      await followed.initialize();
      final historyDb = ViewHistoryDatabase.inMemory();
      final history = ViewHistoryRepository(
        accountRepository: accounts,
        database: historyDb,
      );
      await history.initialize();
      final recordStore = DownloadRecordStore.inMemory();
      await recordStore.open();

      final storage = _InMemoryStorageService(
        pickedDirectoryToReturn: const PickedDirectory(
          location: downloadDirPath,
          label: 'Internal Storage/MyArt',
        ),
      );
      storage.filesByDir[downloadDirPath] = {'old-7771001.png': 'bytes'};

      final updater = DownloadMetadataUpdater(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: apiClient,
        storageService: storage,
        downloadRecordStore: recordStore,
      );
      final backupService = BackupService(
        accountRepository: accounts,
        settingsRepository: settings,
        followedTagsRepository: followed,
        viewHistoryRepository: history,
        storageService: storage,
      );

      addTearDown(() {
        recordStore.close();
        followed.dispose();
        history.dispose();
        followedDb.close();
        accounts.dispose();
        settings.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showSettingsSheet(
                  context: context,
                  settingsRepository: settings,
                  storageService: storage,
                  downloadMetadataUpdater: updater,
                  backupService: backupService,
                ),
                child: const Text('Open Settings'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_downloads')));
      await tester.pumpAndSettle();

      // Redundant inner headings/subtitles should be removed.
      expect(
        find.text(
          'Customize where downloaded images and videos are saved and how their filenames are formatted.',
        ),
        findsNothing,
      );
      expect(find.text('Download folder'), findsOneWidget);
      expect(find.text('Filename format'), findsOneWidget);
      expect(find.text('Edit filename format'), findsOneWidget);

      // Scroll down to Downloads section.
      final chooseDownloadBtn = find.byKey(
        const ValueKey('download_directory_choose_button'),
      );
      await tester.scrollUntilVisible(chooseDownloadBtn, 250);
      await tester.tap(chooseDownloadBtn);
      await tester.pumpAndSettle();

      expect(settings.settings.downloadDirectory, downloadDirPath);
      expect(find.text('Internal Storage/MyArt'), findsOneWidget);

      // Open filename template editor, check subfolder tip & Artist folder preset,
      // then choose Artist - ID preset, add {fav_count}, save.
      final templateTile = find.byKey(
        const ValueKey('download_filename_template_tile'),
      );
      await tester.scrollUntilVisible(templateTile, 200);
      await tester.tap(templateTile);
      await tester.pumpAndSettle();

      expect(find.textContaining('Use / to create subfolders'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('filename_preset_Artist folder')),
      );
      await tester.pumpAndSettle();
      expect(find.text('artist_one/e305_artist_one_4005902.png'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('filename_preset_Artist - ID')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('download_filename_template_preview')),
        findsOneWidget,
      );
      expect(find.text('artist_one-4005902.png'), findsOneWidget);

      final favTokenChip = find.byKey(
        const ValueKey('filename_token_fav_count'),
      );
      await tester.ensureVisible(favTokenChip);
      await tester.tap(favTokenChip);
      await tester.pumpAndSettle();
      expect(find.text('artist_one-4005902-88.png'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('download_filename_template_save')),
      );
      await tester.pumpAndSettle();
      expect(
        settings.settings.downloadFilenameTemplate,
        '{artist}-{id}-{fav_count}',
      );

      // Tap "Update downloaded filenames" -> renames old-7771001.png to fresh_artist-7771001-99.png!
      final updateNamesBtn = find.byKey(
        const ValueKey('update_download_names_button'),
      );
      await tester.scrollUntilVisible(updateNamesBtn, 200);
      await tester.tap(updateNamesBtn);
      await tester.pumpAndSettle();

      expect(
        storage.filesByDir[downloadDirPath]?.containsKey(
          'fresh_artist-7771001-99.png',
        ),
        isTrue,
      );
      expect(
        find.byKey(const ValueKey('download_settings_status_banner')),
        findsOneWidget,
      );

      // Scroll to Backup & Restore section.
      final apiKeySwitch = find.byKey(
        const ValueKey('backup_include_api_keys_switch'),
      );
      await tester.scrollUntilVisible(apiKeySwitch, 250);

      // Redundant inner Backup & restore heading/subtitle should be removed.
      expect(
        find.textContaining(
          'Back up settings, viewed history, followed tags, and account info',
        ),
        findsNothing,
      );
      expect(find.text('Backup folder'), findsOneWidget);

      // API keys toggle must be OFF by default and warning must be visible.
      expect(settings.settings.includeApiKeysInBackup, isFalse);
      expect(
        find.byKey(const ValueKey('backup_api_key_warning')),
        findsOneWidget,
      );
      expect(find.textContaining('plain text'), findsOneWidget);

      // Pick custom backup folder and back up.
      storage.pickedDirectoryToReturn = const PickedDirectory(
        location: backupDirPath,
        label: 'Internal Storage/Backups',
      );
      final chooseBackupBtn = find.byKey(
        const ValueKey('backup_directory_choose_button'),
      );
      await tester.ensureVisible(chooseBackupBtn);
      await tester.tap(chooseBackupBtn);
      await tester.pumpAndSettle();
      expect(settings.settings.backupDirectory, backupDirPath);

      final backupBtn = find.byKey(const ValueKey('backup_create_button'));
      await tester.scrollUntilVisible(backupBtn, 200);
      await tester.tap(backupBtn);
      await tester.pumpAndSettle();

      expect(
        storage.filesByDir[backupDirPath]?.containsKey(
          BackupService.backupFileName,
        ),
        isTrue,
      );
      expect(find.byKey(const ValueKey('backup_status_banner')), findsOneWidget);

      // Restore backup shows confirmation dialog and succeeds.
      final restoreBtn = find.byKey(const ValueKey('backup_restore_button'));
      await tester.ensureVisible(restoreBtn);
      await tester.tap(restoreBtn);
      await tester.pumpAndSettle();
      expect(find.text('Restore backup?'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('backup_restore_confirm_button')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Restored settings'), findsOneWidget);
    },
  );

  testWidgets(
    'DownloadsAndBackupSections renders across Light, Dark, and AMOLED at 320x568 @ 2.0x with ExpressiveBannerCard and zero ElevatedButton',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs);
      await settings.load();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      final apiClient = E621ApiClient(
        dio: Dio(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDb = FollowedTagsDatabase.inMemory();
      final followed = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: apiClient,
        database: followedDb,
      );
      await followed.initialize();
      final historyDb = ViewHistoryDatabase.inMemory();
      final history = ViewHistoryRepository(
        accountRepository: accounts,
        database: historyDb,
      );
      await history.initialize();
      final recordStore = DownloadRecordStore.inMemory();
      await recordStore.open();
      final storage = _InMemoryStorageService();
      final backup = BackupService(
        accountRepository: accounts,
        settingsRepository: settings,
        followedTagsRepository: followed,
        viewHistoryRepository: history,
        storageService: storage,
      );
      final updater = DownloadMetadataUpdater(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: apiClient,
        storageService: storage,
        downloadRecordStore: recordStore,
      );
      addTearDown(() {
        recordStore.close();
        followed.dispose();
        history.dispose();
        followedDb.close();
        accounts.dispose();
        settings.dispose();
      });
      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final entry in themes) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('dl_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showSettingsSheet(
                        context: context,
                        settingsRepository: settings,
                        storageService: storage,
                        downloadMetadataUpdater: updater,
                        backupService: backup,
                      ),
                      child: const Text('Open Settings'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();
        final dlTile = find.byKey(const ValueKey('settings_category_downloads'));
        await tester.ensureVisible(dlTile);
        await tester.pumpAndSettle();
        await tester.tap(dlTile);
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Downloads section ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(ExpressiveBannerCard), findsWidgets);
        expect(find.byType(ElevatedButton), findsNothing);

        final tplTile = find.byKey(
          const ValueKey('download_filename_template_tile'),
        );
        await tester.ensureVisible(tplTile);
        await tester.pumpAndSettle();
        await tester.tap(tplTile);
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Template dialog ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(ExpressiveDialog), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );
}
