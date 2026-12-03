import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/downloads/background_download_notifier.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/followed_tags/followed_tags_sync_scheduler.dart';
import 'package:e305/data/navigation/e621_url_router.dart';
import 'package:e305/data/network/network_status_service.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/share/incoming_share.dart';
import 'package:e305/data/share/native_share_service.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/system/apple_background_refresh.dart';
import 'package:e305/data/system/completion_notification_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('iOS native storage pickers', () {
    const channel = MethodChannel('org.snuffyslime.e305/storage_ios_test');

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('iOS advertises native directory and media pickers', () {
      final service = DefaultAppStorageService(
        channel: channel,
        platformOverride: TargetPlatform.iOS,
      );
      expect(service.supportsNativeDirectoryPicker, isTrue);
      expect(service.supportsNativeFilePicker, isTrue);
    });

    test('iOS bridges pickDirectory, pickMediaFile, and pickMediaFiles '
        '(PHPicker / UIDocumentPicker copies)', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'pickDirectory':
            return <String, Object?>{
              'uri': '/private/var/mobile/Containers/Shared/e305',
              'label': 'e305',
            };
          case 'pickMediaFile':
            return <String, Object?>{
              'path': '/tmp/picked_media/1/IMG_0001.jpeg',
              'name': 'IMG_0001.jpeg',
              'size': 4096,
              'mimeType': 'image/jpeg',
            };
          case 'pickMediaFiles':
            return <Object?>[
              <String, Object?>{
                'path': '/tmp/picked_media/2/clip.mp4',
                'name': 'clip.mp4',
                'size': 123456,
                'mimeType': 'video/mp4',
              },
              'ignored-non-map',
            ];
        }
        return null;
      });

      final service = DefaultAppStorageService(
        channel: channel,
        platformOverride: TargetPlatform.iOS,
      );
      final dir = await service.pickDirectory();
      expect(dir?.location, '/private/var/mobile/Containers/Shared/e305');
      expect(dir?.label, 'e305');

      final file = await service.pickMediaFile();
      expect(file?.name, 'IMG_0001.jpeg');
      expect(file?.isImage, isTrue);
      expect(file?.sizeBytes, 4096);

      final files = await service.pickMediaFiles();
      expect(files, hasLength(1));
      expect(files.single.isVideo, isTrue);

      expect(calls, ['pickDirectory', 'pickMediaFile', 'pickMediaFiles']);
    });

    test('iOS picker cancellation returns null / empty list', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        return call.method == 'pickMediaFiles' ? <Object?>[] : null;
      });
      final service = DefaultAppStorageService(
        channel: channel,
        platformOverride: TargetPlatform.iOS,
      );
      expect(await service.pickDirectory(), isNull);
      expect(await service.pickMediaFile(), isNull);
      expect(await service.pickMediaFiles(), isEmpty);
    });
  });

  group('NativeShareService accurate outcomes', () {
    const channel = MethodChannel('org.snuffyslime.e305/share_outcome_test');

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('parseNativeShareResult maps native signals', () {
      expect(
        NativeShareService.parseNativeShareResult(true),
        ShareOutcome.sharedNatively,
      );
      expect(
        NativeShareService.parseNativeShareResult(null),
        ShareOutcome.sharedNatively,
      );
      expect(
        NativeShareService.parseNativeShareResult('copied'),
        ShareOutcome.copiedToClipboard,
      );
      expect(
        NativeShareService.parseNativeShareResult(' COPIED '),
        ShareOutcome.copiedToClipboard,
      );
      expect(
        NativeShareService.parseNativeShareResult({'copied': true}),
        ShareOutcome.copiedToClipboard,
      );
      expect(
        NativeShareService.parseNativeShareResult({'outcome': 'shared'}),
        ShareOutcome.sharedNatively,
      );
      expect(NativeShareService.parseNativeShareResult(false), isNull);
      expect(NativeShareService.parseNativeShareResult('unknown'), isNull);
      expect(NativeShareService.parseNativeShareResult(42), isNull);
    });

    test('Windows/Linux "copied" reports copiedToClipboard without '
        'overwriting the native clipboard payload', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return 'copied';
      });
      final clipboard = <String>[];
      final service = NativeShareService(
        channel: channel,
        clipboardWriter: (value) async => clipboard.add(value),
      );

      final textOutcome = await service.shareText('https://e621.net/posts/5');
      expect(textOutcome, ShareOutcome.copiedToClipboard);
      expect(
        NativeShareService.confirmationMessage(textOutcome),
        'Copied to clipboard',
      );

      final fileOutcome = await service.shareFile(
        filePath: '/home/user/Downloads/post_5.png',
        mimeType: 'image/png',
        fallbackCopyText: 'https://e621.net/posts/5',
      );
      expect(fileOutcome, ShareOutcome.copiedToClipboard);
      // Native CF_HDROP / text/uri-list stays on the clipboard untouched.
      expect(clipboard, isEmpty);
      expect(calls.map((c) => c.method), ['shareText', 'shareFile']);
    });

    test('true still reports sharedNatively ("Share sheet opened")', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => true);
      final clipboard = <String>[];
      final service = NativeShareService(
        channel: channel,
        clipboardWriter: (value) async => clipboard.add(value),
      );
      final outcome = await service.shareText('https://e926.net/posts/9');
      expect(outcome, ShareOutcome.sharedNatively);
      expect(
        NativeShareService.confirmationMessage(outcome),
        'Share sheet opened',
      );
      expect(clipboard, isEmpty);
    });

    test('false falls back to a Dart clipboard copy', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => false);
      final clipboard = <String>[];
      final service = NativeShareService(
        channel: channel,
        clipboardWriter: (value) async => clipboard.add(value),
      );
      expect(
        await service.shareFile(
          filePath: '/missing.png',
          fallbackCopyText: 'https://e621.net/posts/1',
        ),
        ShareOutcome.copiedToClipboard,
      );
      expect(clipboard, ['https://e621.net/posts/1']);
    });
  });

  group('Completion notifications (iOS/macOS/Linux/Windows)', () {
    const channel = MethodChannel('org.snuffyslime.e305/notifications_test');
    late List<MethodCall> calls;

    setUp(() {
      calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      CompletionNotificationService.resetInstance();
    });

    test('supported only on iOS, macOS, Linux, and Windows', () {
      for (final platform in const [
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.linux,
        TargetPlatform.windows,
      ]) {
        expect(
          CompletionNotificationService.isSupportedPlatform(platform),
          isTrue,
          reason: '$platform should post completion notifications',
        );
      }
      expect(
        CompletionNotificationService.isSupportedPlatform(
          TargetPlatform.android,
        ),
        isFalse,
      );
      expect(
        CompletionNotificationService.isSupportedPlatform(
          TargetPlatform.linux,
          isWeb: true,
        ),
        isFalse,
      );
    });

    test(
      'auto-disabled under FLUTTER_TEST unless explicitly enabled',
      () async {
        final defaultService = CompletionNotificationService(
          channel: channel,
          platformOverride: TargetPlatform.linux,
        );
        expect(defaultService.isEnabled, isFalse);
        expect(
          await defaultService.notifyFollowedTagsSynced(newPostCount: 3),
          isFalse,
        );
        expect(calls, isEmpty);

        final androidService = CompletionNotificationService(
          channel: channel,
          platformOverride: TargetPlatform.android,
          enabledOverride: true,
        );
        expect(androidService.isEnabled, isFalse);
      },
    );

    test('followed-tags summary is grouped, sorted, and non-spammy', () async {
      expect(
        CompletionNotificationService.buildFollowedTagsNotification(
          newPostCount: 0,
        ),
        isNull,
      );
      final single =
          CompletionNotificationService.buildFollowedTagsNotification(
            newPostCount: 1,
          )!;
      expect(single.title, '1 new post from followed tags');
      expect(single.body, 'Open e305 to view your followed tags feed');

      final service = CompletionNotificationService(
        channel: channel,
        platformOverride: TargetPlatform.iOS,
        enabledOverride: true,
      );
      final shown = await service.notifyFollowedTagsSynced(
        newPostCount: 9,
        artistPostCounts: const {
          'zeta': 1,
          'alpha': 3,
          'beta': 3,
          'gamma': 1,
          'delta': 1,
        },
      );
      expect(shown, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'show');
      final args = Map<String, Object?>.from(calls.single.arguments as Map);
      expect(args['id'], 'e305.followed_tags.summary');
      expect(args['kind'], 'followed_tags');
      expect(args['title'], '9 new posts from followed tags');
      expect(args['body'], 'alpha (3), beta (3), delta (1), gamma (1) +1 more');

      // Zero new posts never posts.
      expect(await service.notifyFollowedTagsSynced(newPostCount: 0), isFalse);
      expect(calls, hasLength(1));
    });

    test('download completion dispatches per job on desktop/iOS', () async {
      final service = CompletionNotificationService(
        channel: channel,
        platformOverride: TargetPlatform.windows,
        enabledOverride: true,
      );
      final notifier = MethodChannelBackgroundDownloadNotifier(
        channel: const MethodChannel('org.snuffyslime.e305/bg_dl_unused'),
        isAndroidOverride: false,
        completionNotifications: service,
      );

      await notifier.finishJob(
        jobId: 'job-7',
        kind: 'post',
        title: 'Downloaded post #7',
        subtitle: 'Saved to Downloads/e305',
        success: true,
      );
      await notifier.finishJob(
        jobId: 'job-8',
        kind: 'post',
        title: 'Hidden result',
        success: true,
        showResult: false,
      );

      expect(calls, hasLength(1));
      final args = Map<String, Object?>.from(calls.single.arguments as Map);
      expect(args['id'], 'e305.download.job-7');
      expect(args['kind'], 'download');
      expect(args['title'], 'Downloaded post #7');
      expect(args['body'], 'Saved to Downloads/e305');
    });

    test('Android finishJob keeps using the native foreground service channel '
        'instead of completion notifications', () async {
      const dlChannel = MethodChannel('org.snuffyslime.e305/bg_dl_android');
      final nativeCalls = <String>[];
      messenger.setMockMethodCallHandler(dlChannel, (call) async {
        nativeCalls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(dlChannel, null));

      final notifier = MethodChannelBackgroundDownloadNotifier(
        channel: dlChannel,
        isAndroidOverride: true,
        completionNotifications: CompletionNotificationService(
          channel: channel,
          platformOverride: TargetPlatform.android,
          enabledOverride: true,
        ),
      );
      await notifier.finishJob(
        jobId: 'a',
        kind: 'post',
        title: 'Downloaded',
        success: true,
      );
      expect(nativeCalls, ['finishJob']);
      expect(calls, isEmpty);
    });

    test(
      'stale followed-tags sync posts one summary when new posts arrive',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        final settingsRepo = SettingsRepository(prefs);
        final apiClient = E621ApiClient();
        final db = FollowedTagsDatabase.inMemory();
        final repo = FollowedTagsRepository(
          accountRepository: accountRepo,
          settingsRepository: settingsRepo,
          apiClient: apiClient,
          database: db,
        );
        addTearDown(() {
          repo.dispose();
          db.close();
          apiClient.close();
          accountRepo.dispose();
          settingsRepo.dispose();
          FollowedTagsSyncScheduler.resetDesktopSyncStateForTesting();
        });
        FollowedTagsSyncScheduler.resetDesktopSyncStateForTesting();
        await accountRepo.saveAndActivate(host: 'https://e926.net');

        final service = CompletionNotificationService(
          channel: channel,
          platformOverride: TargetPlatform.macOS,
          enabledOverride: true,
        );
        final ok = await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          isAndroidOverride: false,
          networkType: NetworkConnectionType.wifi,
          notifications: service,
          syncNewPosts: () async => FollowedTagsSyncResult(
            newPostCount: 2,
            artistPostCounts: const {'artist_a': 2},
            syncedAt: DateTime.utc(2026, 1, 1),
          ),
        );
        expect(ok, isTrue);
        expect(calls, hasLength(1));
        final args = Map<String, Object?>.from(calls.single.arguments as Map);
        expect(args['title'], '2 new posts from followed tags');
        expect(args['body'], 'artist_a (2)');

        // A sync with nothing new stays silent.
        FollowedTagsSyncScheduler.resetDesktopSyncStateForTesting();
        final quiet = await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          isAndroidOverride: false,
          networkType: NetworkConnectionType.wifi,
          notifications: service,
          syncNewPosts: () async => FollowedTagsSyncResult(
            newPostCount: 0,
            artistPostCounts: const {},
            syncedAt: DateTime.utc(2026, 1, 1),
          ),
        );
        expect(quiet, isTrue);
        expect(calls, hasLength(1));
      },
    );

    test('iOS background refresh maps host network types conservatively', () {
      expect(parseBackgroundNetworkType(['wifi']), NetworkConnectionType.wifi);
      expect(
        parseBackgroundNetworkType(['cellular']),
        NetworkConnectionType.mobile,
      );
      expect(
        parseBackgroundNetworkType(['none']),
        NetworkConnectionType.offline,
      );
      expect(parseBackgroundNetworkType([]), NetworkConnectionType.mobile);
    });
  });

  group('Desktop CLI & iOS incoming share parsing', () {
    bool exists(String path) =>
        path.endsWith('art.png') ||
        path.endsWith('photo.JPEG') ||
        path == r'C:\Users\artist\Pictures\sketch.webp';

    test('parses local image paths, file:// URIs, and Windows paths', () {
      expect(
        IncomingShareParser.parseArguments([
          '--verbose',
          '/home/user/Pictures/art.png',
        ], fileExists: exists),
        const IncomingSharedImageFile('/home/user/Pictures/art.png'),
      );
      expect(
        IncomingShareParser.parseArguments([
          'file:///home/user/My%20Pictures/photo.JPEG',
        ], fileExists: exists),
        const IncomingSharedImageFile('/home/user/My Pictures/photo.JPEG'),
      );
      expect(
        IncomingShareParser.parseArguments([
          r'C:\Users\artist\Pictures\sketch.webp',
        ], fileExists: exists),
        const IncomingSharedImageFile(r'C:\Users\artist\Pictures\sketch.webp'),
      );
    });

    test('ignores missing files, non-images, flags, and empty args', () {
      expect(
        IncomingShareParser.parseArguments([
          '',
          '-v',
          '/home/user/missing.png',
          '/home/user/notes.txt',
        ], fileExists: exists),
        isNull,
      );
      expect(IncomingShareParser.parseArguments(const []), isNull);
    });

    test('routes e621/e926 links (https, bare, e305://) natively', () {
      final https = IncomingShareParser.parseArguments([
        'https://e621.net/posts/12345',
      ]);
      expect(https, isA<IncomingSharedE621Link>());
      expect(
        (https! as IncomingSharedE621Link).target,
        isA<E621PostTarget>().having((t) => t.postId, 'postId', 12345),
      );

      final bare = IncomingShareParser.parseValue('e926.net/posts?tags=fox');
      expect(bare, isA<IncomingSharedE621Link>());
      expect((bare! as IncomingSharedE621Link).url, startsWith('https://'));
      expect(
        (bare as IncomingSharedE621Link).target,
        isA<E621PostSearchTarget>(),
      );

      final app = IncomingShareParser.parseUrl('e305://e621.net/pools/77');
      expect(app, isA<IncomingSharedE621Link>());
      expect((app! as IncomingSharedE621Link).url, 'https://e621.net/pools/77');
    });

    test('routes other image URLs to reverse image search and ignores '
        'unrelated URLs', () {
      expect(
        IncomingShareParser.parseUrl('https://example.com/img/cat.WEBP?x=1'),
        const IncomingSharedImageUrl('https://example.com/img/cat.WEBP?x=1'),
      );
      expect(IncomingShareParser.parseUrl('https://example.com/about'), isNull);
      expect(
        IncomingShareParser.parseUrl('mailto:someone@example.com'),
        isNull,
      );
    });

    test('IncomingShareService queues launch args until the UI attaches', () {
      final service = IncomingShareService();
      expect(
        service.handleLaunchArguments(
          ['/home/user/Pictures/art.png'],
          platform: TargetPlatform.android,
          fileExists: exists,
        ),
        isNull,
        reason: 'Android uses ACTION_SEND, not launch arguments',
      );

      final queued = service.handleLaunchArguments([
        'https://e621.net/posts/1',
      ], platform: TargetPlatform.linux);
      expect(queued, isA<IncomingSharedE621Link>());
      expect(service.pending, queued);

      final delivered = <IncomingShareTarget>[];
      void handler(IncomingShareTarget t) => delivered.add(t);
      service.attach(handler);
      expect(delivered, [queued]);
      expect(service.pending, isNull);

      service.deliver(const IncomingSharedImageFile('/tmp/a.png'));
      expect(delivered.last, const IncomingSharedImageFile('/tmp/a.png'));

      service.detach(handler);
      service.handleLaunchArguments(
        [r'C:\Users\artist\Pictures\sketch.webp'],
        platform: TargetPlatform.windows,
        fileExists: exists,
      );
      expect(delivered, hasLength(2));
      expect(
        service.pending,
        const IncomingSharedImageFile(r'C:\Users\artist\Pictures\sketch.webp'),
      );
    });
  });
}
