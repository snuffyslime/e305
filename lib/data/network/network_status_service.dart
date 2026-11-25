import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Active device network transport category used to pick Wi-Fi vs mobile-data
/// image loading and preloading preferences.
enum NetworkConnectionType {
  /// Unmetered Wi-Fi or Ethernet (also default on desktop/tests).
  wifi,

  /// Cellular / metered mobile data connection.
  mobile,

  /// No active internet transport.
  offline,
}

/// Tracks whether the device is currently on Wi-Fi or mobile data via the
/// Android `ConnectivityManager` platform channel.
class NetworkStatusService extends ChangeNotifier {
  NetworkStatusService({
    NetworkConnectionType initialType = NetworkConnectionType.wifi,
    MethodChannel? channel,
  }) : _connectionType = initialType,
       _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'org.snuffyslime.e305/network_status';

  /// Shared singleton used across the app.
  static final NetworkStatusService instance = NetworkStatusService();

  final MethodChannel _channel;
  NetworkConnectionType _connectionType;
  bool _initialized = false;

  NetworkConnectionType get connectionType => _connectionType;
  bool get isMobileData => _connectionType == NetworkConnectionType.mobile;
  bool get isWifi => _connectionType == NetworkConnectionType.wifi;
  bool get isOffline => _connectionType == NetworkConnectionType.offline;

  /// Queries the initial network type and listens for live transport changes.
  ///
  /// Fails softly on non-Android platforms or in widget tests where no native
  /// channel is registered, keeping the current [connectionType].
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'networkChanged' && call.arguments is String) {
        setConnectionType(_parseType(call.arguments as String));
      }
    });
    try {
      final raw = await _channel.invokeMethod<String>('getNetworkType');
      if (raw != null) {
        setConnectionType(_parseType(raw));
      }
    } on MissingPluginException {
      // Non-Android platforms and widget tests remain on default (Wi-Fi).
    } on PlatformException {
      // Keep default on transient platform error.
    }
  }

  /// Updates the active connection type and notifies listeners when changed.
  void setConnectionType(NetworkConnectionType nextType) {
    if (_connectionType == nextType) return;
    _connectionType = nextType;
    notifyListeners();
  }

  static NetworkConnectionType _parseType(String raw) => switch (raw) {
    'mobile' => NetworkConnectionType.mobile,
    'none' => NetworkConnectionType.offline,
    _ => NetworkConnectionType.wifi,
  };
}
