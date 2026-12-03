import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

/// Shared URL, transport, origin, and error-redaction security helpers.
class NetworkSecurity {
  NetworkSecurity._();

  static final RegExp _urlWithQueryRe = RegExp(
    r'(https?://[^\s?#]+)\?[^\s#]*',
    caseSensitive: false,
  );
  static final RegExp _urlUserInfoRe = RegExp(
    r'(https?://)[^/\s@]+@',
    caseSensitive: false,
  );
  static final RegExp _authSchemeRe = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _sensitiveHeaderRe = RegExp(
    r'\b(x-goog-api-key|x-api-key|authorization)\s*[:=]\s*[^\s,;]+',
    caseSensitive: false,
  );
  static final RegExp _geminiKeyRe = RegExp(r'AIza[0-9A-Za-z_-]{8,}');
  static final RegExp _claudeKeyRe = RegExp(r'sk-ant-[0-9A-Za-z_-]{8,}');
  static final RegExp _openAiKeyRe = RegExp(r'sk-[0-9A-Za-z_-]{10,}');
  static final RegExp _hfTokenRe = RegExp(r'hf_[0-9A-Za-z]{8,}');

  /// Returns `true` when [uri] points to loopback, mDNS `.local`, or RFC1918 /
  /// link-local / IPv6 ULA private address space.
  static bool isLocalOrPrivateHost(Uri uri) {
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) return false;

    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local')) {
      return true;
    }

    final addr = InternetAddress.tryParse(host);
    if (addr == null) return false;

    final raw = addr.rawAddress;
    if (addr.type == InternetAddressType.IPv4 && raw.length == 4) {
      return _isPrivateIpv4Bytes(raw[0], raw[1]);
    }
    if (addr.type == InternetAddressType.IPv6 && raw.length == 16) {
      // Check ::1 loopback
      var isLoopback = true;
      for (var i = 0; i < 15; i++) {
        if (raw[i] != 0) {
          isLoopback = false;
          break;
        }
      }
      if (isLoopback && raw[15] == 1) return true;

      // Check fc00::/7 (Unique Local Addresses)
      if ((raw[0] & 0xfe) == 0xfc) return true;

      // Check IPv4-mapped IPv6 ::ffff:a.b.c.d
      var isV4Mapped = true;
      for (var i = 0; i < 10; i++) {
        if (raw[i] != 0) {
          isV4Mapped = false;
          break;
        }
      }
      if (isV4Mapped && raw[10] == 0xff && raw[11] == 0xff) {
        return _isPrivateIpv4Bytes(raw[12], raw[13]);
      }
    }
    return false;
  }

  static bool _isPrivateIpv4Bytes(int b0, int b1) {
    if (b0 == 127) return true; // 127.0.0.0/8 loopback
    if (b0 == 10) return true; // 10.0.0.0/8 private (includes 10.0.2.2)
    if (b0 == 172 && b1 >= 16 && b1 <= 31) return true; // 172.16.0.0/12
    if (b0 == 192 && b1 == 168) return true; // 192.168.0.0/16
    if (b0 == 169 && b1 == 254) return true; // 169.254.0.0/16 link-local
    return false;
  }

  /// Validates [raw] as an `https://` endpoint (or `http://` when allowed).
  ///
  /// Rejects missing/empty hosts, embedded `userInfo`, and remote cleartext
  /// `http://` unless [allowRemoteHttp] is `true`.
  static Uri validateEndpointUri(
    String raw, {
    bool allowLocalHttp = true,
    bool allowRemoteHttp = false,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('URL cannot be empty.');
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) {
      throw const FormatException('Invalid URL.');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const FormatException('URL must not contain embedded credentials.');
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') {
      return uri;
    }
    if (scheme == 'http') {
      if (allowRemoteHttp || (allowLocalHttp && isLocalOrPrivateHost(uri))) {
        return uri;
      }
      throw FormatException(
        'Insecure http:// is only allowed for local or private hosts (${uri.host}). Use https:// instead.',
      );
    }
    throw FormatException('Unsupported URL scheme: ${uri.scheme}.');
  }

  /// Parses [rawUrl] only if it is an `http` or `https` URL with a non-empty host.
  static Uri? parseLaunchableHttpUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    return uri;
  }

  /// Returns `true` when [a] and [b] share the same scheme, host, and port.
  static bool isSameOrigin(Uri a, Uri b) {
    return a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
        a.host.toLowerCase() == b.host.toLowerCase() &&
        _effectivePort(a) == _effectivePort(b);
  }

  static int _effectivePort(Uri uri) {
    if (uri.hasPort) return uri.port;
    return uri.scheme.toLowerCase() == 'https' ? 443 : 80;
  }

  /// Strips query strings and redacts tokens/keys/credentials from [text].
  static String redactSensitiveText(String text) {
    var sanitized = text;
    sanitized = sanitized.replaceAllMapped(_urlWithQueryRe, (m) => m.group(1)!);
    sanitized = sanitized.replaceAllMapped(
      _urlUserInfoRe,
      (m) => '${m.group(1)!}[redacted]@',
    );
    sanitized = sanitized.replaceAllMapped(
      _authSchemeRe,
      (m) => '${m.group(1)!} [redacted]',
    );
    sanitized = sanitized.replaceAllMapped(
      _sensitiveHeaderRe,
      (m) => '${m.group(1)!}: [redacted]',
    );
    sanitized = sanitized.replaceAll(_geminiKeyRe, '[redacted-key]');
    sanitized = sanitized.replaceAll(_claudeKeyRe, '[redacted-key]');
    sanitized = sanitized.replaceAll(_openAiKeyRe, '[redacted-key]');
    sanitized = sanitized.replaceAll(_hfTokenRe, '[redacted-token]');
    return sanitized;
  }

  /// Produces a user-safe error summary without leaking URL query strings,
  /// headers, API keys, or raw `DioException.message` socket internals.
  static String sanitizeErrorMessage(
    Object error, {
    String fallback = 'Request failed.',
  }) {
    if (error is DioException) {
      if (error.type == DioExceptionType.cancel) {
        return 'Request was cancelled.';
      }
      final status = error.response?.statusCode;
      final typeLabel = _dioTypeLabel(error.type);
      if (status != null) {
        return 'HTTP $status ($typeLabel).';
      }
      return 'Network error ($typeLabel).';
    }

    final raw = error.toString().trim();
    if (raw.isEmpty) return fallback;
    final redacted = redactSensitiveText(raw).trim();
    return redacted.isEmpty ? fallback : redacted;
  }

  static String _dioTypeLabel(DioExceptionType type) {
    return switch (type) {
      DioExceptionType.connectionTimeout => 'connection timeout',
      DioExceptionType.sendTimeout => 'send timeout',
      DioExceptionType.receiveTimeout => 'receive timeout',
      DioExceptionType.badCertificate => 'TLS certificate error',
      DioExceptionType.badResponse => 'bad response',
      DioExceptionType.cancel => 'cancelled',
      DioExceptionType.connectionError => 'connection error',
      DioExceptionType.unknown => 'request error',
      _ => 'request error',
    };
  }

  /// Verifies that [targetPath] resolves strictly inside [rootDirPath],
  /// including canonical symlink resolution on existing directories/files.
  static bool isPathWithinDirectory(String targetPath, String rootDirPath) {
    if (targetPath.isEmpty ||
        rootDirPath.isEmpty ||
        targetPath.contains('\x00') ||
        rootDirPath.contains('\x00')) {
      return false;
    }

    final rootDir = Directory(rootDirPath);
    String canonicalRoot;
    try {
      canonicalRoot = p.normalize(
        rootDir.existsSync()
            ? rootDir.resolveSymbolicLinksSync()
            : p.absolute(rootDirPath),
      );
    } catch (_) {
      return false;
    }

    String candidatePath;
    try {
      if (FileSystemEntity.isLinkSync(targetPath)) {
        return false;
      }
      final targetEntity = File(targetPath);
      final targetType = FileSystemEntity.typeSync(
        targetPath,
        followLinks: false,
      );
      if (targetType != FileSystemEntityType.notFound) {
        candidatePath = p.normalize(targetEntity.resolveSymbolicLinksSync());
      } else {
        // Walk up to the nearest existing ancestor directory and resolve symlinks.
        final rawSegments = targetPath.split(RegExp(r'[/\\]'));
        final lastSegment = rawSegments.lastWhere(
          (s) => s.isNotEmpty,
          orElse: () => '',
        );
        if (lastSegment == '.' || lastSegment == '..') {
          return false;
        }
        var ancestor = targetEntity.parent;
        final trailingSegments = <String>[
          if (lastSegment.isNotEmpty) lastSegment,
        ];
        while (!ancestor.existsSync()) {
          final parent = ancestor.parent;
          if (parent.path == ancestor.path) break;
          final seg = ancestor.path
              .split(RegExp(r'[/\\]'))
              .lastWhere((s) => s.isNotEmpty, orElse: () => '');
          if (seg == '.' || seg == '..') {
            return false;
          }
          if (seg.isNotEmpty) trailingSegments.insert(0, seg);
          ancestor = parent;
        }
        for (final seg in trailingSegments) {
          if (seg == '.' || seg == '..') {
            return false;
          }
        }
        if (!ancestor.existsSync()) {
          candidatePath = p.normalize(p.absolute(targetPath));
        } else {
          final resolvedAncestor = ancestor.resolveSymbolicLinksSync();
          candidatePath = p.normalize(
            p.joinAll(<String>[resolvedAncestor, ...trailingSegments]),
          );
        }
      }
    } catch (_) {
      return false;
    }

    return p.isWithin(canonicalRoot, candidatePath);
  }

  /// Computes lowercase hex SHA-256 of [file] without loading the whole file
  /// into memory at once.
  static Future<String> sha256FileHex(File file) async {
    final digest = _Sha256Sink();
    await for (final chunk in file.openRead()) {
      digest.add(chunk);
    }
    return digest.finalizeHex();
  }

  /// Computes lowercase hex SHA-256 of [bytes].
  static String sha256BytesHex(List<int> bytes) {
    final digest = _Sha256Sink();
    digest.add(bytes);
    return digest.finalizeHex();
  }
}

class _Sha256Sink {
  _Sha256Sink() {
    for (var i = 0; i < 8; i++) {
      _h[i] = _frac32(math.sqrt(_primes[i]));
    }
  }

  static final List<int> _primes = _firstPrimes(64);
  static final List<int> _roundK = List<int>.generate(
    64,
    (i) => _frac32(math.pow(_primes[i], 1.0 / 3.0).toDouble()),
    growable: false,
  );

  static List<int> _firstPrimes(int count) {
    final found = <int>[];
    var candidate = 2;
    while (found.length < count) {
      var prime = true;
      for (final p in found) {
        if (p * p > candidate) break;
        if (candidate % p == 0) {
          prime = false;
          break;
        }
      }
      if (prime) found.add(candidate);
      candidate++;
    }
    return found;
  }

  static int _frac32(double value) {
    final frac = value - value.floorToDouble();
    return (frac * 4294967296.0).floor() & 0xffffffff;
  }

  final Uint32List _h = Uint32List(8);
  final Uint8List _block = Uint8List(64);
  final Uint32List _w = Uint32List(64);
  int _blockLen = 0;
  int _totalBytes = 0;

  static int _rotr(int x, int n) =>
      ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

  void add(List<int> data) {
    var offset = 0;
    while (offset < data.length) {
      final take = math.min(64 - _blockLen, data.length - offset);
      _block.setRange(_blockLen, _blockLen + take, data, offset);
      _blockLen += take;
      offset += take;
      _totalBytes += take;
      if (_blockLen == 64) {
        _compress();
        _blockLen = 0;
      }
    }
  }

  String finalizeHex() {
    final totalBits = _totalBytes * 8;
    _block[_blockLen++] = 0x80;
    if (_blockLen > 56) {
      _block.fillRange(_blockLen, 64, 0);
      _compress();
      _blockLen = 0;
    }
    _block.fillRange(_blockLen, 56, 0);
    final bd = ByteData.sublistView(_block, 56, 64);
    bd.setUint32(0, (totalBits ~/ 0x100000000) & 0xffffffff);
    bd.setUint32(4, totalBits & 0xffffffff);
    _compress();

    final buf = StringBuffer();
    for (var i = 0; i < 8; i++) {
      buf.write(_h[i].toRadixString(16).padLeft(8, '0'));
    }
    return buf.toString();
  }

  void _compress() {
    for (var i = 0; i < 16; i++) {
      final b = i * 4;
      _w[i] =
          ((_block[b] << 24) |
              (_block[b + 1] << 16) |
              (_block[b + 2] << 8) |
              _block[b + 3]) &
          0xffffffff;
    }
    for (var i = 16; i < 64; i++) {
      final s0 =
          _rotr(_w[i - 15], 7) ^
          _rotr(_w[i - 15], 18) ^
          ((_w[i - 15] & 0xffffffff) >>> 3);
      final s1 =
          _rotr(_w[i - 2], 17) ^
          _rotr(_w[i - 2], 19) ^
          ((_w[i - 2] & 0xffffffff) >>> 10);
      _w[i] = (_w[i - 16] + s0 + _w[i - 7] + s1) & 0xffffffff;
    }

    var a = _h[0];
    var b = _h[1];
    var c = _h[2];
    var d = _h[3];
    var e = _h[4];
    var f = _h[5];
    var g = _h[6];
    var h = _h[7];

    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e) & g);
      final temp1 = (h + s1 + ch + _roundK[i] + _w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    _h[0] = (_h[0] + a) & 0xffffffff;
    _h[1] = (_h[1] + b) & 0xffffffff;
    _h[2] = (_h[2] + c) & 0xffffffff;
    _h[3] = (_h[3] + d) & 0xffffffff;
    _h[4] = (_h[4] + e) & 0xffffffff;
    _h[5] = (_h[5] + f) & 0xffffffff;
    _h[6] = (_h[6] + g) & 0xffffffff;
    _h[7] = (_h[7] + h) & 0xffffffff;
  }
}
