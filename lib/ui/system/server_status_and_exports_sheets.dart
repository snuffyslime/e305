import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/downloads/background_download_notifier.dart';
import '../../data/posts/download_filename_template.dart';
import '../../data/security/network_security.dart';
import '../../data/security/secure_secret_store.dart';
import '../../data/settings/app_settings.dart';
import '../../data/storage/app_storage_service.dart';
import '../../data/system/system_diagnostics_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/expressive_ui.dart';

Future<bool> _defaultOpenExternalUrl(Uri uri) {
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Opens a Material 3 bottom sheet that runs a live health check against
/// `GET /status.json` (falling back to `GET /health`), displaying latency,
/// server clock drift, and a link to `https://status.e621.church`.
Future<void> showServerDiagnosticsSheet({
  required BuildContext context,
  required SiteAccount account,
  required E621ApiClient apiClient,
  SystemDiagnosticsApi? diagnosticsApi,
  Future<bool> Function(Uri uri)? onOpenUrl,
  DateTime Function()? clock,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    showDragHandle: true,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) {
      return ServerDiagnosticsSheet(
        account: account,
        apiClient: apiClient,
        diagnosticsApi: diagnosticsApi,
        onOpenUrl: onOpenUrl,
        clock: clock,
      );
    },
  );
}

/// Live server availability and latency diagnostics bottom-sheet body.
class ServerDiagnosticsSheet extends StatefulWidget {
  const ServerDiagnosticsSheet({
    super.key,
    required this.account,
    required this.apiClient,
    this.diagnosticsApi,
    this.onOpenUrl,
    this.clock,
    this.secretStore,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final SystemDiagnosticsApi? diagnosticsApi;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final DateTime Function()? clock;
  final SecureSecretStore? secretStore;

  @override
  State<ServerDiagnosticsSheet> createState() => _ServerDiagnosticsSheetState();
}

class _ServerDiagnosticsSheetState extends State<ServerDiagnosticsSheet> {
  late final SystemDiagnosticsApi _api;
  CancelToken? _cancelToken;
  ServerHealthCheckResult? _result;
  bool _isChecking = true;

  @override
  void initState() {
    super.initState();
    _api =
        widget.diagnosticsApi ??
        SystemDiagnosticsApi(widget.apiClient, clock: widget.clock);
    _runCheck();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    super.dispose();
  }

  Future<void> _runCheck() async {
    _cancelToken?.cancel('recheck');
    final token = CancelToken();
    _cancelToken = token;
    if (mounted) {
      setState(() => _isChecking = true);
    }

    try {
      final result = await _api.checkServerHealth(
        account: widget.account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _result = result;
        _isChecking = false;
      });
    } on ApiException catch (error) {
      if (error.isCancelled || !mounted) return;
      setState(() {
        _result = ServerHealthCheckResult(
          isHealthy: false,
          statusText: 'unreachable',
          latencyMs: 0,
          errorMessage: error.message,
        );
        _isChecking = false;
      });
    }
  }

  Future<void> _openStatusPage() async {
    final uri = Uri.parse(SystemDiagnosticsApi.statusPageUrl);
    final opener = widget.onOpenUrl ?? _defaultOpenExternalUrl;
    await opener(uri);
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final drift = result?.clockDrift(referenceTime: widget.clock?.call());
    final usingFallbackStore =
        (widget.secretStore ?? SecureSecretStore.instance).isUsingFallback;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              icon: Icons.monitor_heart_outlined,
              title: 'Server Diagnostics',
              subtitle: widget.account.displayHost,
              padding: EdgeInsets.zero,
            ),
            if (!_isChecking && result != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppStatusPill(
                    key: const ValueKey('server_diagnostics_status_pill'),
                    label: result.isHealthy ? 'Online' : 'Unreachable',
                    icon: result.isHealthy
                        ? Icons.check_circle_rounded
                        : Icons.error_rounded,
                    tone: result.isHealthy
                        ? AppStatusTone.primary
                        : AppStatusTone.error,
                    useMediumLabel: true,
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            if (_isChecking)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('Pinging /status.json…'),
                  ],
                ),
              )
            else if (result != null) ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final textScale =
                      MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                  final stackCards =
                      constraints.maxWidth < 360 || textScale >= 1.7;
                  final latencyCard = AppMetricCard(
                    key: const ValueKey('server_diagnostics_latency_card'),
                    icon: Icons.speed_rounded,
                    label: 'Latency',
                    value: '${result.latencyMs} ms',
                    subtitle: _latencyQualityLabel(result),
                    compact: true,
                  );
                  final driftCard = AppMetricCard(
                    key: const ValueKey('server_diagnostics_drift_card'),
                    icon: Icons.access_time_rounded,
                    label: 'Clock Drift',
                    value: drift != null
                        ? _formatClockDrift(drift)
                        : 'Unavailable',
                    subtitle: result.serverTimestamp != null
                        ? _formatUtcTime(result.serverTimestamp!)
                        : (result.usedFallbackHealthEndpoint
                              ? 'Checked via ${result.probeEndpoint ?? '/health'}'
                              : 'No server timestamp'),
                    compact: true,
                  );
                  if (stackCards) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        latencyCard,
                        const SizedBox(height: 12),
                        driftCard,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: latencyCard),
                      const SizedBox(width: 12),
                      Expanded(child: driftCard),
                    ],
                  );
                },
              ),
              if (result.errorMessage != null &&
                  result.errorMessage!.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                ExpressiveBannerCard(
                  key: const ValueKey('server_diagnostics_error_card'),
                  tone: ExpressiveBannerTone.error,
                  icon: Icons.warning_amber_rounded,
                  message: result.errorMessage!,
                  padding: const EdgeInsets.all(16),
                ),
              ],
              const SizedBox(height: 16),
              if (usingFallbackStore) ...[
                const ExpressiveBannerCard(
                  key: ValueKey('secure_storage_fallback_notice'),
                  tone: ExpressiveBannerTone.secondary,
                  icon: Icons.info_outline_rounded,
                  message: 'OS secure credential storage is unavailable on this platform. API keys are stored in local app preferences.',
                  padding: EdgeInsets.all(16),
                ),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('server_diagnostics_recheck_button'),
                    onPressed: _runCheck,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Re-check'),
                  ),
                  if (!result.isHealthy)
                    FilledButton.icon(
                      key: const ValueKey(
                        'server_diagnostics_status_page_button',
                      ),
                      onPressed: _openStatusPage,
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('Open status.e621.church'),
                    )
                  else
                    FilledButton.tonalIcon(
                      key: const ValueKey(
                        'server_diagnostics_status_page_button',
                      ),
                      onPressed: _openStatusPage,
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('status.e621.church'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _latencyQualityLabel(ServerHealthCheckResult result) {
    if (!result.isHealthy) return 'Probe failed';
    if (result.latencyMs < 200) return 'Fast response';
    if (result.latencyMs < 700) return 'Normal response';
    return 'High latency';
  }
}

/// Result describing where a downloaded Daily DB Export `.csv.gz` archive
/// was saved natively.
class DbExportDownloadResult {
  const DbExportDownloadResult({
    required this.fileName,
    required this.destinationDescription,
    this.filePath,
  });

  final String fileName;
  final String destinationDescription;
  final String? filePath;
}

/// Callback signature for natively downloading a [DbExportEntry] archive.
typedef DbExportDownloader = Future<DbExportDownloadResult> Function(
  DbExportEntry entry, {
  void Function(double? progress)? onProgress,
  CancelToken? cancelToken,
});

/// Native cross-platform downloader for e621 Daily DB Export `.csv.gz` files.
///
/// Streams archives to disk with backpressure (safe for multi-gigabyte exports),
/// honors the user's configured custom download directory (including Android SAF
/// `content://` tree URIs via [AppStorageService]), falls back to the platform
/// Downloads / Documents `e305` folder, and drives Android's
/// `DownloadForegroundService` progress & completion notifications via
/// [BackgroundDownloadNotifier].
class DefaultDbExportDownloader {
  DefaultDbExportDownloader({
    Dio? dio,
    this.settingsRepository,
    AppStorageService? storageService,
    BackgroundDownloadNotifier? backgroundNotifier,
    Future<Directory?> Function()? downloadsDirResolver,
    Future<Directory?> Function()? documentsDirResolver,
    Future<Directory?> Function()? tempDirResolver,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(minutes: 15),
             ),
           ),
       _storageService = storageService ?? DefaultAppStorageService(),
       _backgroundNotifierOverride = backgroundNotifier,
       _downloadsDirResolver = downloadsDirResolver ?? _safeDownloadsDir,
       _documentsDirResolver =
           documentsDirResolver ?? getApplicationDocumentsDirectory,
       _tempDirResolver = tempDirResolver ?? getTemporaryDirectory;

  static const String _defaultSubfolder = 'e305';
  static const int _flushChunkThresholdBytes = 1024 * 1024;
  static const int _maxRedirects = 5;
  static int _jobSequence = 0;

  final Dio _dio;
  final SettingsRepository? settingsRepository;
  final AppStorageService _storageService;
  final BackgroundDownloadNotifier? _backgroundNotifierOverride;
  final Future<Directory?> Function() _downloadsDirResolver;
  final Future<Directory?> Function() _documentsDirResolver;
  final Future<Directory?> Function() _tempDirResolver;

  BackgroundDownloadNotifier get _notifier =>
      _backgroundNotifierOverride ?? BackgroundDownloadNotifier.instance;

  static Future<Directory?> _safeDownloadsDir() async {
    try {
      return await getDownloadsDirectory();
    } catch (_) {
      return null;
    }
  }

  static String _sanitizeFileName(DbExportEntry entry) {
    final raw = entry.fileName.trim().isNotEmpty
        ? entry.fileName.trim()
        : '${entry.name.trim().isEmpty ? 'db_export' : entry.name.trim()}.csv.gz';
    final baseName = splitDownloadRelativePath(raw).fileName;
    return baseName.isEmpty ? 'db_export.csv.gz' : baseName;
  }

  static String _mimeTypeForExport(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.gz')) return 'application/gzip';
    if (lower.endsWith('.csv')) return 'text/csv';
    return 'application/octet-stream';
  }

  static String _trimTrailingSeparators(String path) {
    var out = path;
    while (out.length > 1 &&
        (out.endsWith(Platform.pathSeparator) || out.endsWith('/'))) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static String _resolveSafePath(String rootDir, String fileName) {
    final base = _trimTrailingSeparators(rootDir);
    final resolved = '$base${Platform.pathSeparator}$fileName';
    if (!NetworkSecurity.isPathWithinDirectory(resolved, base)) {
      throw const ApiException('Blocked unsafe export download path.');
    }
    return resolved;
  }

  Future<DbExportDownloadResult> download(
    DbExportEntry entry, {
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final rawUrl = entry.url.trim();
    if (rawUrl.isEmpty) {
      throw const ApiException('This export has no downloadable URL.');
    }
    try {
      NetworkSecurity.validateEndpointUri(
        rawUrl,
        allowLocalHttp: true,
        allowRemoteHttp: false,
      );
    } on FormatException {
      throw const ApiException(
        'Export URL uses an insecure or unsupported scheme.',
      );
    }

    final fileName = _sanitizeFileName(entry);
    final effectiveToken = cancelToken ?? CancelToken();
    final jobId = 'db_export_${entry.name}_${++_jobSequence}';
    final displayTitle = 'Downloading ${entry.displayName}';

    unawaited(_notifier.requestNotificationPermission());
    _notifier.registerCancelHandler(jobId, () {
      if (!effectiveToken.isCancelled) {
        effectiveToken.cancel('Cancelled from notification');
      }
    });
    _notifier.registerTimeoutHandler(jobId, () {
      if (!effectiveToken.isCancelled) {
        effectiveToken.cancel('Paused by Android service timeout');
      }
    });
    await _notifier.startJob(
      jobId: jobId,
      kind: 'db_export',
      title: displayTitle,
      subtitle: fileName,
      indeterminate: true,
    );

    void reportProgress(double? fraction) {
      onProgress?.call(fraction);
      final pct = fraction != null
          ? (fraction * 100).round().clamp(0, 100)
          : null;
      unawaited(
        _notifier.updateJob(
          jobId: jobId,
          kind: 'db_export',
          title: displayTitle,
          subtitle: pct != null ? '$fileName · $pct%' : fileName,
          progress: pct,
          indeterminate: pct == null,
        ),
      );
    }

    try {
      final result = await _downloadToDestination(
        url: rawUrl,
        fileName: fileName,
        expectedSizeBytes: entry.fileSize > 0 ? entry.fileSize : null,
        onProgress: reportProgress,
        cancelToken: effectiveToken,
      );
      await _notifier.finishJob(
        jobId: jobId,
        kind: 'db_export',
        title: 'Downloaded ${entry.displayName}',
        subtitle: result.destinationDescription,
        success: true,
      );
      return result;
    } on ApiException catch (error) {
      if (error.isCancelled) {
        await _notifier.cancelJob(jobId);
      } else {
        await _notifier.finishJob(
          jobId: jobId,
          kind: 'db_export',
          title: 'Failed to download ${entry.displayName}',
          subtitle: error.message,
          success: false,
        );
      }
      rethrow;
    } catch (error) {
      final message = NetworkSecurity.sanitizeErrorMessage(
        error,
        fallback: 'Download failed. Please try again.',
      );
      await _notifier.finishJob(
        jobId: jobId,
        kind: 'db_export',
        title: 'Failed to download ${entry.displayName}',
        subtitle: message,
        success: false,
      );
      throw ApiException(message);
    } finally {
      _notifier.unregisterCancelHandler(jobId);
      _notifier.unregisterTimeoutHandler(jobId);
    }
  }

  Future<DbExportDownloadResult> _downloadToDestination({
    required String url,
    required String fileName,
    required int? expectedSizeBytes,
    required void Function(double? progress) onProgress,
    required CancelToken cancelToken,
  }) async {
    final settings = settingsRepository?.settings;
    final customDir = settings?.downloadDirectory?.trim();
    if (customDir != null && customDir.isNotEmpty) {
      final displayFolder = _storageService.describeDirectory(
        customDir,
        label: settings?.downloadDirectoryLabel,
        defaultDescription: customDir,
      );
      if (DefaultAppStorageService.isContentUri(customDir)) {
        final tempDir = await _tempDirResolver() ?? Directory.systemTemp;
        final tempPath =
            '${tempDir.path}${Platform.pathSeparator}e305_db_export_${DateTime.now().microsecondsSinceEpoch}_$fileName';
        try {
          await _streamUrlToPath(
            url: url,
            savePath: tempPath,
            expectedSizeBytes: expectedSizeBytes,
            onProgress: onProgress,
            cancelToken: cancelToken,
          );
          final saved = await _storageService.saveLocalFileToDirectory(
            directory: customDir,
            sourcePath: tempPath,
            fileName: fileName,
            mimeType: _mimeTypeForExport(fileName),
          );
          return DbExportDownloadResult(
            fileName: saved.name,
            filePath: saved.location,
            destinationDescription: 'Saved to $displayFolder/${saved.name}',
          );
        } finally {
          await _deleteQuietly(tempPath);
        }
      }

      final savePath = _resolveSafePath(customDir, fileName);
      await File(savePath).parent.create(recursive: true);
      await _streamUrlToPath(
        url: url,
        savePath: savePath,
        expectedSizeBytes: expectedSizeBytes,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      return DbExportDownloadResult(
        fileName: fileName,
        filePath: savePath,
        destinationDescription: 'Saved to $savePath',
      );
    }

    final baseDir =
        await _downloadsDirResolver() ?? await _documentsDirResolver();
    if (baseDir == null) {
      throw const ApiException('Could not locate a Downloads folder.');
    }
    final targetDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}$_defaultSubfolder',
    );
    final savePath = _resolveSafePath(targetDir.path, fileName);
    await File(savePath).parent.create(recursive: true);
    await _streamUrlToPath(
      url: url,
      savePath: savePath,
      expectedSizeBytes: expectedSizeBytes,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    return DbExportDownloadResult(
      fileName: fileName,
      filePath: savePath,
      destinationDescription: 'Saved to $savePath',
    );
  }

  Future<void> _streamUrlToPath({
    required String url,
    required String savePath,
    required int? expectedSizeBytes,
    required void Function(double? progress) onProgress,
    required CancelToken cancelToken,
  }) async {
    final partPath = '$savePath.part';
    final partFile = File(partPath);

    try {
      var currentUri = NetworkSecurity.validateEndpointUri(
        url,
        allowLocalHttp: true,
        allowRemoteHttp: false,
      );
      late Response<ResponseBody> response;
      for (var hop = 0; hop <= _maxRedirects; hop++) {
        final candidate = await _dio.get<ResponseBody>(
          currentUri.toString(),
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            headers: const {'User-Agent': E621ApiClient.userAgent},
            followRedirects: false,
            validateStatus: (status) =>
                status != null && ((status >= 200 && status < 400)),
          ),
        );
        final hopCode = candidate.statusCode ?? 200;
        if (hopCode >= 300 && hopCode < 400) {
          try {
            await candidate.data?.stream.drain<void>();
          } catch (_) {}
          if (hop >= _maxRedirects) {
            throw const ApiException('Too many redirects while downloading.');
          }
          final location = candidate.headers.value('location')?.trim();
          if (location == null || location.isEmpty) {
            throw const ApiException('Redirect missing destination.');
          }
          final resolved = currentUri.resolve(location);
          final Uri nextUri;
          try {
            nextUri = NetworkSecurity.validateEndpointUri(
              resolved.toString(),
              allowLocalHttp: currentUri.scheme.toLowerCase() == 'http',
              allowRemoteHttp: false,
            );
          } on FormatException {
            throw const ApiException(
              'Blocked insecure redirect while downloading export.',
            );
          }
          if (currentUri.scheme.toLowerCase() == 'https' &&
              nextUri.scheme.toLowerCase() != 'https') {
            throw const ApiException(
              'Blocked HTTPS to HTTP downgrade redirect.',
            );
          }
          currentUri = nextUri;
          continue;
        }
        response = candidate;
        break;
      }

      final body = response.data;
      if (body == null) {
        throw const ApiException('Empty response body while downloading file.');
      }
      final contentLength = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      final totalBytes = (contentLength != null && contentLength > 0)
          ? contentLength
          : expectedSizeBytes;

      await _writeStreamToPart(
        stream: body.stream,
        partFile: partFile,
        expectedTotal: totalBytes,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );

      if (!partFile.existsSync() || partFile.lengthSync() <= 0) {
        throw const ApiException('Downloaded export file was empty.');
      }
      final targetFile = File(savePath);
      if (targetFile.existsSync()) {
        await targetFile.delete();
      }
      await partFile.rename(savePath);
      onProgress(1.0);
    } on ApiException {
      await _deleteQuietly(partPath);
      rethrow;
    } on DioException catch (error) {
      await _deleteQuietly(partPath);
      if (CancelToken.isCancel(error)) {
        throw const ApiException('Download cancelled.', isCancelled: true);
      }
      throw ApiException(
        NetworkSecurity.sanitizeErrorMessage(
          error,
          fallback: 'Download failed. Please try again.',
        ),
        statusCode: error.response?.statusCode,
      );
    } catch (error) {
      await _deleteQuietly(partPath);
      throw ApiException(
        NetworkSecurity.sanitizeErrorMessage(
          error,
          fallback: 'Download failed. Please try again.',
        ),
      );
    }
  }

  Future<void> _writeStreamToPart({
    required Stream<Uint8List> stream,
    required File partFile,
    required int? expectedTotal,
    required CancelToken cancelToken,
    required void Function(double? progress) onProgress,
  }) async {
    final sink = partFile.openWrite(mode: FileMode.write);
    var written = 0;
    var sinceLastFlush = 0;
    var finished = false;
    final completer = Completer<void>();
    StreamSubscription<Uint8List>? subscription;

    void finishError(Object err, StackTrace st) {
      if (finished) return;
      finished = true;
      if (!completer.isCompleted) {
        completer.completeError(err, st);
      }
    }

    void finishOk() {
      if (finished) return;
      finished = true;
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    if (cancelToken.isCancelled) {
      await sink.close();
      throw const ApiException('Download cancelled.', isCancelled: true);
    }
    unawaited(
      cancelToken.whenCancel.then((_) {
        if (finished) return;
        unawaited(subscription?.cancel());
        finishError(
          const ApiException('Download cancelled.', isCancelled: true),
          StackTrace.current,
        );
      }),
    );

    subscription = stream.listen(
      (chunk) {
        if (finished) return;
        if (cancelToken.isCancelled) {
          unawaited(subscription?.cancel());
          finishError(
            const ApiException('Download cancelled.', isCancelled: true),
            StackTrace.current,
          );
          return;
        }
        if (chunk.isEmpty) return;
        sink.add(chunk);
        written += chunk.length;
        sinceLastFlush += chunk.length;
        if (expectedTotal != null && expectedTotal > 0) {
          onProgress((written / expectedTotal).clamp(0.0, 1.0));
        } else {
          onProgress(null);
        }
        if (sinceLastFlush >= _flushChunkThresholdBytes) {
          sinceLastFlush = 0;
          subscription?.pause(
            sink.flush().catchError((Object e, StackTrace st) {
              finishError(e, st);
            }),
          );
        }
      },
      onError: finishError,
      onDone: finishOk,
      cancelOnError: true,
    );

    try {
      await completer.future;
    } finally {
      try {
        await subscription.cancel();
      } catch (_) {}
      try {
        await sink.flush();
      } catch (_) {}
      try {
        await sink.close();
      } catch (_) {}
    }
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Non-fatal temp cleanup failure.
    }
  }
}

/// Native browser for the 10 daily e621 database exports (`GET /db_exports.json`).
class DbExportsBrowserScreen extends StatefulWidget {
  const DbExportsBrowserScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.diagnosticsApi,
    this.settingsRepository,
    this.storageService,
    this.backgroundNotifier,
    this.downloadDio,
    this.onDownloadExport,
    this.onOpenUrl,
    this.clock,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final SystemDiagnosticsApi? diagnosticsApi;
  final SettingsRepository? settingsRepository;
  final AppStorageService? storageService;
  final BackgroundDownloadNotifier? backgroundNotifier;
  final Dio? downloadDio;
  final DbExportDownloader? onDownloadExport;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final DateTime Function()? clock;

  @override
  State<DbExportsBrowserScreen> createState() => _DbExportsBrowserScreenState();
}

class _DbExportsBrowserScreenState extends State<DbExportsBrowserScreen>
    with AppScrollToTopStateMixin {
  late final SystemDiagnosticsApi _api;
  late final DefaultDbExportDownloader _defaultDownloader;
  CancelToken? _cancelToken;
  List<DbExportEntry> _exports = const <DbExportEntry>[];
  bool _isLoading = true;
  String? _error;

  final Map<String, double?> _downloadProgress = <String, double?>{};
  final Map<String, CancelToken> _downloadTokens = <String, CancelToken>{};
  final Map<String, String> _downloadedDescriptions = <String, String>{};

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'guest', host: 'https://e926.net');

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _api =
        widget.diagnosticsApi ??
        SystemDiagnosticsApi(widget.apiClient, clock: widget.clock);
    _defaultDownloader = DefaultDbExportDownloader(
      dio: widget.downloadDio,
      settingsRepository: widget.settingsRepository,
      storageService: widget.storageService,
      backgroundNotifier: widget.backgroundNotifier,
    );
    _loadExports();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    super.dispose();
  }

  Future<void> _loadExports() async {
    _cancelToken?.cancel('reload');
    final token = CancelToken();
    _cancelToken = token;

    if (mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final items = await _api.fetchDbExports(
        account: _account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _exports = items;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (error.isCancelled || !mounted) return;
      setState(() {
        _isLoading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error =
            'Failed to load database exports: ${NetworkSecurity.sanitizeErrorMessage(error)}';
      });
    }
  }

  Future<void> _copyChecksum(DbExportEntry entry) async {
    await Clipboard.setData(ClipboardData(text: entry.checksum));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied SHA-256 checksum for ${entry.displayName}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openExportUrl(DbExportEntry entry) async {
    final uri = NetworkSecurity.parseLaunchableHttpUrl(entry.url);
    if (uri == null) return;
    final opener = widget.onOpenUrl ?? _defaultOpenExternalUrl;
    await opener(uri);
  }

  Future<void> _downloadExport(DbExportEntry entry) async {
    if (_downloadTokens.containsKey(entry.name)) return;
    final token = CancelToken();
    setState(() {
      _downloadTokens[entry.name] = token;
      _downloadProgress[entry.name] = null;
    });

    final downloader = widget.onDownloadExport ?? _defaultDownloader.download;
    var lastReportedPct = -1;

    try {
      final result = await downloader(
        entry,
        cancelToken: token,
        onProgress: (fraction) {
          if (!mounted) return;
          if (fraction == null) {
            if (_downloadProgress[entry.name] != null) {
              setState(() => _downloadProgress[entry.name] = null);
            }
            return;
          }
          final clamped = fraction.clamp(0.0, 1.0);
          final pct = (clamped * 100).round();
          if (pct != lastReportedPct) {
            lastReportedPct = pct;
            setState(() => _downloadProgress[entry.name] = clamped);
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _downloadTokens.remove(entry.name);
        _downloadProgress.remove(entry.name);
        _downloadedDescriptions[entry.name] = result.destinationDescription;
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(result.destinationDescription)));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _downloadTokens.remove(entry.name);
        _downloadProgress.remove(entry.name);
      });
      final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
      if (error.isCancelled) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Download cancelled for ${entry.displayName}'),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(error.message),
            action: entry.url.isNotEmpty
                ? SnackBarAction(
                    label: 'Open in browser',
                    onPressed: () => _openExportUrl(entry),
                  )
                : null,
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloadTokens.remove(entry.name);
        _downloadProgress.remove(entry.name);
      });
      final message = NetworkSecurity.sanitizeErrorMessage(
        error,
        fallback: 'Download failed. Please try again.',
      );
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            action: entry.url.isNotEmpty
                ? SnackBarAction(
                    label: 'Open in browser',
                    onPressed: () => _openExportUrl(entry),
                  )
                : null,
          ),
        );
    }
  }

  void _cancelDownload(DbExportEntry entry) {
    final token = _downloadTokens[entry.name];
    if (token != null && !token.isCancelled) {
      token.cancel('Cancelled by user');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Daily DB Exports'),
            Text(
              _account.displayHost,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: Stack(
        children: [
          _buildBody(context),
          Positioned(
            left: shouldDockFloatingActionsTopRight(context) ? null : 0,
            right: 0,
            top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
            bottom: shouldDockFloatingActionsTopRight(context) ? null : 0,
            child: ListingFloatingBottomActions(
              actions: [
                IconButton(
                  key: const ValueKey('db_exports_refresh_button'),
                  tooltip: 'Refresh exports',
                  onPressed: _isLoading ? null : _loadExports,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final totalBytes = _exports.fold<int>(0, (sum, e) => sum + e.fileSize);
    final now = _now();

    return ListingStateBody(
      isLoading: _isLoading,
      isEmpty: _exports.isEmpty,
      error: _error,
      emptyLabel: 'No database exports are currently published.',
      emptyIcon: Icons.archive_outlined,
      onRetry: _loadExports,
      child: RefreshIndicator(
        onRefresh: _loadExports,
        child: ListView.separated(
          key: const ValueKey('db_exports_list_view'),
          controller: primaryScrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            12,
            12,
            12,
            listingBottomDockClearanceFor(
              context,
              hasSearchBar: false,
              hasTopRow: true,
            ),
          ),
          itemCount: _exports.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            if (index == 0) {
              return ExpressiveBannerCard(
                tone: ExpressiveBannerTone.secondary,
                icon: Icons.archive_outlined,
                message:
                    '${_exports.length} daily CSV archives · ${formatByteSize(totalBytes)} combined',
                padding: const EdgeInsets.all(16),
              );
            }

            final entry = _exports[index - 1];
            final isDownloading = _downloadTokens.containsKey(entry.name);
            return _DbExportCard(
              entry: entry,
              now: now,
              isDownloading: isDownloading,
              downloadProgress: _downloadProgress[entry.name],
              downloadedDescription: _downloadedDescriptions[entry.name],
              onCopyChecksum: () => _copyChecksum(entry),
              onDownload: () => _downloadExport(entry),
              onCancelDownload: () => _cancelDownload(entry),
            );
          },
        ),
      ),
    );
  }
}

class _DbExportCard extends StatelessWidget {
  const _DbExportCard({
    required this.entry,
    required this.now,
    required this.isDownloading,
    required this.downloadProgress,
    required this.downloadedDescription,
    required this.onCopyChecksum,
    required this.onDownload,
    required this.onCancelDownload,
  });

  final DbExportEntry entry;
  final DateTime now;
  final bool isDownloading;
  final double? downloadProgress;
  final String? downloadedDescription;
  final VoidCallback onCopyChecksum;
  final VoidCallback onDownload;
  final VoidCallback onCancelDownload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fresh = entry.isFresh(now: now);
    final ageLabel = entry.updatedAt != null
        ? _formatRelativeAge(now.toUtc().difference(entry.updatedAt!.toUtc()))
        : 'Unknown age';
    final shortHash = entry.checksum.length > 20
        ? '${entry.checksum.substring(0, 12)}…${entry.checksum.substring(entry.checksum.length - 8)}'
        : entry.checksum;

    return Card(
      key: ValueKey('db_export_card_${entry.name}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                final titleColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.displayName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      entry.fileName,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                );
                final pill = AppStatusPill(
                  key: ValueKey('db_export_freshness_${entry.name}'),
                  label: fresh ? 'Fresh · $ageLabel' : ageLabel,
                  tone: fresh ? AppStatusTone.primary : AppStatusTone.neutral,
                );
                if (constraints.maxWidth < 340 || textScale >= 1.5) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [titleColumn, const SizedBox(height: 8), pill],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: titleColumn),
                    const SizedBox(width: 8),
                    pill,
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AppMetaPill(
                  icon: Icons.sd_storage_outlined,
                  label: formatByteSize(entry.fileSize),
                ),
                if (entry.checksum.isNotEmpty)
                  AppMetaPill(
                    icon: Icons.verified_user_outlined,
                    label: 'SHA-256: $shortHash',
                  ),
              ],
            ),
            if (isDownloading) ...[
              const SizedBox(height: 12),
              Text(
                downloadProgress != null
                    ? 'Downloading… ${(downloadProgress! * 100).round()}%'
                    : 'Downloading…',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: LinearProgressIndicator(
                  key: ValueKey('db_export_progress_${entry.name}'),
                  value: downloadProgress,
                ),
              ),
            ] else if (downloadedDescription != null) ...[
              const SizedBox(height: 8),
              Text(
                downloadedDescription!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (entry.checksum.isNotEmpty)
                  OutlinedButton.icon(
                    key: ValueKey('db_export_copy_sha_${entry.name}'),
                    onPressed: onCopyChecksum,
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy SHA-256'),
                  ),
                if (entry.url.isNotEmpty)
                  if (isDownloading)
                    OutlinedButton.icon(
                      key: ValueKey('db_export_cancel_${entry.name}'),
                      onPressed: onCancelDownload,
                      icon: const Icon(Icons.close_rounded, size: 16),
                      label: const Text('Cancel'),
                    )
                  else
                    FilledButton.tonalIcon(
                      key: ValueKey('db_export_download_${entry.name}'),
                      onPressed: onDownload,
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: const Text('Download'),
                    ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens a Material 3 bottom sheet inspecting the signed-in account's
/// `GET /api_keys.json` entries, with a clear notice and web shortcut when the
/// server requires browser-session reauthentication.
Future<void> showApiKeysSheet({
  required BuildContext context,
  required SiteAccount account,
  required E621ApiClient apiClient,
  SystemDiagnosticsApi? diagnosticsApi,
  Future<bool> Function(Uri uri)? onOpenUrl,
  DateTime Function()? clock,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    showDragHandle: true,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) {
      return ApiKeysViewerSheet(
        account: account,
        apiClient: apiClient,
        diagnosticsApi: diagnosticsApi,
        onOpenUrl: onOpenUrl,
        clock: clock,
      );
    },
  );
}

/// Sheet body listing `GET /api_keys.json` entries or guiding the user to
/// `<host>/api_keys` when web-session reauthentication is required.
class ApiKeysViewerSheet extends StatefulWidget {
  const ApiKeysViewerSheet({
    super.key,
    required this.account,
    required this.apiClient,
    this.diagnosticsApi,
    this.onOpenUrl,
    this.clock,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final SystemDiagnosticsApi? diagnosticsApi;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final DateTime Function()? clock;

  @override
  State<ApiKeysViewerSheet> createState() => _ApiKeysViewerSheetState();
}

class _ApiKeysViewerSheetState extends State<ApiKeysViewerSheet> {
  late final SystemDiagnosticsApi _api;
  CancelToken? _cancelToken;
  List<ApiKeyEntry> _keys = const <ApiKeyEntry>[];
  bool _isLoading = true;
  bool _requiresWebReauth = false;
  String? _error;

  Uri get _apiKeysWebUri => Uri.parse('${widget.account.host}/api_keys');

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _api =
        widget.diagnosticsApi ??
        SystemDiagnosticsApi(widget.apiClient, clock: widget.clock);
    _loadKeys();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    super.dispose();
  }

  Future<void> _loadKeys() async {
    _cancelToken?.cancel('reload');
    final token = CancelToken();
    _cancelToken = token;

    if (widget.account.isAnonymous) {
      setState(() {
        _isLoading = false;
        _requiresWebReauth = true;
        _error = null;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _requiresWebReauth = false;
      _error = null;
    });

    try {
      final keys = await _api.fetchApiKeys(
        account: widget.account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _keys = keys;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (error.isCancelled || !mounted) return;
      setState(() {
        _isLoading = false;
        _requiresWebReauth =
            error.isUnauthorized ||
            error.statusCode == 401 ||
            error.statusCode == 403;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error =
            'Failed to fetch API keys: ${NetworkSecurity.sanitizeErrorMessage(error)}';
      });
    }
  }

  Future<void> _openWebApiKeys() async {
    final opener = widget.onOpenUrl ?? _defaultOpenExternalUrl;
    await opener(_apiKeysWebUri);
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExpressiveHeaderBar(
                icon: Icons.vpn_key_outlined,
                title: 'API Keys',
                subtitle: widget.account.displayLabel,
                padding: EdgeInsets.zero,
                trailing: [
                  IconButton(
                    key: const ValueKey('api_keys_refresh_button'),
                    tooltip: 'Refresh API keys',
                    onPressed: _isLoading ? null : _loadKeys,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_isLoading)
                const Flexible(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  ),
                )
              else if (_requiresWebReauth)
                Flexible(
                  child: SingleChildScrollView(
                    child: _buildWebReauthNotice(context),
                  ),
                )
              else if (_error != null)
                Flexible(
                  child: SingleChildScrollView(
                    child: _buildErrorCard(context, _error!),
                  ),
                )
              else if (_keys.isEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: ExpressiveEmptyState(
                        icon: Icons.vpn_key_off_outlined,
                        title: 'No API keys',
                        subtitle: 'No API keys were returned for this account.',
                        action: FilledButton.tonalIcon(
                          key: const ValueKey('api_keys_open_web_button'),
                          onPressed: _openWebApiKeys,
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: Text(
                            'Open ${widget.account.displayHost}/api_keys',
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else ...[
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _keys.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) =>
                        _ApiKeyCard(entry: _keys[index], now: _now()),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  key: const ValueKey('api_keys_open_web_button'),
                  onPressed: _openWebApiKeys,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(
                    'Manage on ${widget.account.displayHost}/api_keys',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWebReauthNotice(BuildContext context) {
    final isAnon = widget.account.isAnonymous;

    return ExpressiveBannerCard(
      key: const ValueKey('api_keys_reauth_notice'),
      tone: ExpressiveBannerTone.secondary,
      icon: Icons.verified_user_outlined,
      title: isAnon
          ? 'Sign in to manage API keys'
          : 'Web-session reauthentication required',
      message: isAnon
          ? 'API keys belong to signed-in accounts. Open ${widget.account.displayHost}/api_keys in your browser to create or revoke keys.'
          : 'For security, ${widget.account.displayHost} restricts /api_keys.json to active browser sessions with recent password confirmation. Open the site directly to view, regenerate, or revoke keys.',
      padding: const EdgeInsets.all(16),
      action: FilledButton.icon(
        key: const ValueKey('api_keys_open_web_button'),
        onPressed: _openWebApiKeys,
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        label: Text('Open ${widget.account.displayHost}/api_keys'),
      ),
    );
  }

  Widget _buildErrorCard(BuildContext context, String message) {
    return ExpressiveBannerCard(
      tone: ExpressiveBannerTone.error,
      message: message,
      padding: const EdgeInsets.all(16),
      action: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _loadKeys,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
          FilledButton.tonalIcon(
            key: const ValueKey('api_keys_open_web_button'),
            onPressed: _openWebApiKeys,
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text('Open ${widget.account.displayHost}/api_keys'),
          ),
        ],
      ),
    );
  }
}

class _ApiKeyCard extends StatelessWidget {
  const _ApiKeyCard({required this.entry, required this.now});

  final ApiKeyEntry entry;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final expired = entry.isExpired(now: now);
    final remaining = entry.timeUntilExpiry(now: now);

    final expiryLabel = remaining == null
        ? 'Never expires'
        : expired
        ? 'Expired'
        : 'Expires in ${_formatExpiryCountdown(remaining)}';

    return Card(
      key: ValueKey('api_key_card_${entry.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  entry.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                AppStatusPill(
                  label: expiryLabel,
                  tone: expired ? AppStatusTone.error : AppStatusTone.primary,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  '${formatGroupedNumber(entry.uses)} uses',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (entry.lastUsedAt != null)
                  Text(
                    'Last used ${_formatRelativeAge(now.toUtc().difference(entry.lastUsedAt!.toUtc()))}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (entry.lastIpAddress != null)
                  Text(
                    'IP ${entry.lastIpAddress}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontFamily: 'monospace',
                    ),
                  ),
              ],
            ),
            if (entry.lastUserAgent != null) ...[
              const SizedBox(height: 8),
              Text(
                entry.lastUserAgent!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFamily: 'monospace',
                ),
              ),
            ],
            if (entry.permissions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final perm in entry.permissions)
                    AppStatusPill(label: perm, tone: AppStatusTone.neutral),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _formatClockDrift(Duration drift) {
  final absMs = drift.inMilliseconds.abs();
  if (absMs < 1000) {
    return 'In sync (${drift.inMilliseconds >= 0 ? '+' : ''}${drift.inMilliseconds} ms)';
  }
  final sign = drift.isNegative ? '-' : '+';
  final absSec = absMs / 1000.0;
  if (absSec < 60) return '$sign${absSec.toStringAsFixed(1)}s';
  final mins = drift.inMinutes.abs();
  return '$sign${mins}m';
}

String _formatUtcTime(DateTime dt) {
  final utc = dt.toUtc();
  final hh = utc.hour.toString().padLeft(2, '0');
  final mm = utc.minute.toString().padLeft(2, '0');
  final ss = utc.second.toString().padLeft(2, '0');
  return 'Server $hh:$mm:$ss UTC';
}

String _formatRelativeAge(Duration diff) {
  if (diff.isNegative || diff.inMinutes < 1) return 'just now';
  if (diff.inHours < 1) return '${diff.inMinutes}m ago';
  if (diff.inHours < 48) return '${diff.inHours}h ago';
  return '${diff.inDays}d ago';
}

String _formatExpiryCountdown(Duration remaining) {
  if (remaining.inDays >= 1) return '${remaining.inDays}d';
  if (remaining.inHours >= 1) return '${remaining.inHours}h';
  if (remaining.inMinutes >= 1) return '${remaining.inMinutes}m';
  return '<1m';
}
