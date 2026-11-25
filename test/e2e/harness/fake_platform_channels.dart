import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:e305/data/security/secure_secret_store.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/ui/post_viewer/post_video_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Valid 1×1 transparent PNG used by [TestImageHttpOverrides] so `CachedPostImage`
/// and `ImageCacheService` decode real `ui.Image` frames with zero network I/O.
final Uint8List kTinyTestPngBytes = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR length + type
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, // 1x1
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, // RGBA, CRC
  0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, // IDAT length + type
  0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, // compressed
  0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, // CRC + IEND length
  0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, // IEND + CRC
]);

/// Scoped [HttpOverrides] serving [kTinyTestPngBytes] for image HTTP requests
/// without making real socket connections.
class TestImageHttpOverrides extends HttpOverrides {
  TestImageHttpOverrides();

  final List<Uri> fetchedUris = [];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _FakeImageHttpClient(this);
  }
}

class _FakeImageHttpClient implements HttpClient {
  _FakeImageHttpClient(this._overrides);

  final TestImageHttpOverrides _overrides;

  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  int? maxConnectionsPerHost;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    _overrides.fetchedUris.add(url);
    return _FakeImageHttpClientRequest(url);
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    _overrides.fetchedUris.add(url);
    return _FakeImageHttpClientRequest(url);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeImageHttpClientRequest implements HttpClientRequest {
  _FakeImageHttpClientRequest(this.uri);

  @override
  final Uri uri;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeImageHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeImageHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  int get statusCode => 200;

  @override
  int get contentLength => kTinyTestPngBytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(kTinyTestPngBytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => []).add('$value');
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = ['$value'];
  }

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Captures and stubs platform MethodChannels for headless E2E tests.
class FakePlatformChannels {
  static const MethodChannel _urlLauncherChannel = MethodChannel(
    'plugins.flutter.io/url_launcher',
  );
  static const MethodChannel _pathProviderChannel = MethodChannel(
    'plugins.flutter.io/path_provider',
  );
  static const MethodChannel _shareChannel = MethodChannel(
    'org.snuffyslime.e305/share',
  );
  static const MethodChannel _appIconChannel = MethodChannel(
    'org.snuffyslime.e305/app_icon',
  );
  static const MethodChannel _secureStorageChannel = MethodChannel(
    'org.snuffyslime.e305/secure_storage',
  );
  static const MethodChannel _networkStatusChannel = MethodChannel(
    'org.snuffyslime.e305/network_status',
  );
  static const MethodChannel _bgDownloadsChannel = MethodChannel(
    'org.snuffyslime.e305/background_downloads',
  );
  static const MethodChannel _aiTaggerChannel = MethodChannel(
    'org.snuffyslime.e305/ai_tagger',
  );

  String? clipboardText;
  final List<String> launchedUrls = [];
  final List<Map<String, dynamic>> sharedPayloads = [];
  final Map<String, String> secureSecrets = {};
  final List<String> orientationCalls = [];
  Directory? tempRootDir;

  void install() {
    SecureSecretStore.instance.resetForTesting(nativeSupportedOverride: true);
    tempRootDir ??= Directory.systemTemp.createTempSync('e305_e2e_');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          final args = call.arguments as Map?;
          clipboardText = args?['text'] as String?;
          return null;
        case 'Clipboard.getData':
          return clipboardText == null
              ? null
              : <String, dynamic>{'text': clipboardText};
        case 'SystemChrome.setPreferredOrientations':
          orientationCalls.add('${call.arguments}');
          return null;
        case 'SystemChrome.setEnabledSystemUIMode':
          return null;
        default:
          return null;
      }
    });

    messenger.setMockMethodCallHandler(_urlLauncherChannel, (call) async {
      switch (call.method) {
        case 'canLaunch':
          return true;
        case 'launch':
        case 'launchUrl':
          final args = call.arguments as Map?;
          final url = args?['url'] as String?;
          if (url != null) launchedUrls.add(url);
          return true;
        default:
          return true;
      }
    });

    messenger.setMockMethodCallHandler(_pathProviderChannel, (call) async {
      final root = tempRootDir!;
      final sub = switch (call.method) {
        'getTemporaryDirectory' => 'tmp',
        'getApplicationSupportDirectory' => 'support',
        'getApplicationDocumentsDirectory' => 'docs',
        'getDownloadsDirectory' => 'downloads',
        _ => 'other',
      };
      final dir = Directory('${root.path}/$sub')..createSync(recursive: true);
      return dir.path;
    });

    messenger.setMockMethodCallHandler(_shareChannel, (call) async {
      sharedPayloads.add(<String, dynamic>{
        'method': call.method,
        'arguments': call.arguments,
      });
      return true;
    });

    messenger.setMockMethodCallHandler(_appIconChannel, (call) async {
      return true;
    });

    messenger.setMockMethodCallHandler(_secureStorageChannel, (call) async {
      final args = call.arguments as Map?;
      final key = args?['key'] as String?;
      switch (call.method) {
        case 'read':
          return key == null ? null : secureSecrets[key];
        case 'write':
          if (key != null) {
            secureSecrets[key] = '${args?['value'] ?? ''}';
          }
          return null;
        case 'delete':
          if (key != null) secureSecrets.remove(key);
          return null;
        case 'deleteAll':
          secureSecrets.clear();
          return null;
        default:
          return null;
      }
    });

    messenger.setMockMethodCallHandler(_networkStatusChannel, (call) async {
      return 'wifi';
    });

    messenger.setMockMethodCallHandler(_bgDownloadsChannel, (call) async {
      return null;
    });

    messenger.setMockMethodCallHandler(_aiTaggerChannel, (call) async {
      return null;
    });
  }

  void dispose() {
    SecureSecretStore.instance.resetForTesting();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_urlLauncherChannel, null);
    messenger.setMockMethodCallHandler(_pathProviderChannel, null);
    messenger.setMockMethodCallHandler(_shareChannel, null);
    messenger.setMockMethodCallHandler(_appIconChannel, null);
    messenger.setMockMethodCallHandler(_secureStorageChannel, null);
    messenger.setMockMethodCallHandler(_networkStatusChannel, null);
    messenger.setMockMethodCallHandler(_bgDownloadsChannel, null);
    messenger.setMockMethodCallHandler(_aiTaggerChannel, null);

    try {
      tempRootDir?.deleteSync(recursive: true);
    } catch (_) {}
    tempRootDir = null;
  }
}

/// In-memory [AppStorageService] avoiding native SAF/filesystem side effects.
class InMemoryAppStorageService implements AppStorageService {
  InMemoryAppStorageService({
    this.pickedDirectoryToReturn,
    this.defaultBackupDir = '/default/backup',
  });

  PickedDirectory? pickedDirectoryToReturn;
  final String defaultBackupDir;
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
  Future<String> resolveDefaultBackupDirectory() async => defaultBackupDir;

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

  Map<String, dynamic>? readBackupJson({String? directory}) {
    final dir = directory ?? defaultBackupDir;
    final raw = filesByDir[dir]?['e305_backup.json'];
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  }
}

/// Tracks fake video player lifecycle and identity across layout/rotation transitions.
class FakeVideoControllerTracker {
  int initCount = 0;
  int disposeCount = 0;
  int buildCount = 0;
  final List<String> initializedUrls = [];
  PostVideoPlayerConfig? lastConfig;

  PostVideoPlayerBuilder get builder => (context, config) {
        buildCount++;
        lastConfig = config;
        return _FakeTrackedVideoWidget(
          key: ValueKey('fake_video_${config.url}'),
          tracker: this,
          config: config,
        );
      };
}

class _FakeTrackedVideoWidget extends StatefulWidget {
  const _FakeTrackedVideoWidget({
    super.key,
    required this.tracker,
    required this.config,
  });

  final FakeVideoControllerTracker tracker;
  final PostVideoPlayerConfig config;

  @override
  State<_FakeTrackedVideoWidget> createState() =>
      _FakeTrackedVideoWidgetState();
}

class _FakeTrackedVideoWidgetState extends State<_FakeTrackedVideoWidget> {
  late final int _instanceId;

  @override
  void initState() {
    super.initState();
    widget.tracker.initCount++;
    _instanceId = widget.tracker.initCount;
    widget.tracker.initializedUrls.add(widget.config.url);
  }

  @override
  void dispose() {
    widget.tracker.disposeCount++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('fake_video_surface_$_instanceId'),
      height: 240,
      color: Colors.black87,
      alignment: Alignment.center,
      child: Text(
        'Video #$_instanceId (${widget.config.isActive ? 'active' : 'paused'})',
        style: const TextStyle(color: Colors.white),
      ),
    );
  }
}
