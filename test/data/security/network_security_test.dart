import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/security/network_security.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NetworkSecurity.isLocalOrPrivateHost', () {
    test('returns true for loopback, mDNS .local, RFC1918, link-local, and IPv6 ULA', () {
      const localUrls = [
        'http://localhost:3000',
        'http://sub.localhost:8080',
        'http://local.booru.local:3000',
        'http://127.0.0.1:8080',
        'http://127.255.0.1',
        'http://[::1]:8080',
        'http://10.0.2.2:3000',
        'http://10.20.30.40',
        'http://172.16.0.1',
        'http://172.31.255.254',
        'http://192.168.1.50:11434',
        'http://169.254.1.10',
        'http://[fc00::1]:8080',
        'http://[fd12:3456::1]',
        'http://[::ffff:127.0.0.1]:8080',
      ];
      for (final raw in localUrls) {
        expect(
          NetworkSecurity.isLocalOrPrivateHost(Uri.parse(raw)),
          isTrue,
          reason: 'Expected $raw to be classified as local/private',
        );
      }
    });

    test('returns false for public domains and public IPs', () {
      const remoteUrls = [
        'https://e621.net',
        'https://e926.net',
        'http://example.com',
        'http://8.8.8.8',
        'http://172.15.255.255',
        'http://172.32.0.1',
        'http://192.169.0.1',
        'http://[2001:4860:4860::8888]',
      ];
      for (final raw in remoteUrls) {
        expect(
          NetworkSecurity.isLocalOrPrivateHost(Uri.parse(raw)),
          isFalse,
          reason: 'Expected $raw to be classified as remote/public',
        );
      }
    });
  });

  group('NetworkSecurity.validateEndpointUri', () {
    test('allows https and local http, rejects remote http, userInfo, and non-HTTP schemes', () {
      expect(
        NetworkSecurity.validateEndpointUri('https://e621.net/posts.json').host,
        'e621.net',
      );
      expect(
        NetworkSecurity.validateEndpointUri('http://localhost:11434/v1').port,
        11434,
      );
      expect(
        NetworkSecurity.validateEndpointUri('http://10.0.2.2:3000').host,
        '10.0.2.2',
      );

      expect(
        () => NetworkSecurity.validateEndpointUri('http://e621.net'),
        throwsFormatException,
      );
      expect(
        () => NetworkSecurity.validateEndpointUri('http://evil.example.com/v1'),
        throwsFormatException,
      );
      expect(
        () => NetworkSecurity.validateEndpointUri('https://user:pass@e621.net'),
        throwsFormatException,
      );
      expect(
        () => NetworkSecurity.validateEndpointUri('file:///etc/passwd'),
        throwsFormatException,
      );
      expect(
        () => NetworkSecurity.validateEndpointUri('javascript:alert(1)'),
        throwsFormatException,
      );
      expect(
        () => NetworkSecurity.validateEndpointUri('   '),
        throwsFormatException,
      );
    });
  });

  group('NetworkSecurity.parseLaunchableHttpUrl & isSameOrigin', () {
    test('only permits http/https URLs with non-empty host', () {
      expect(
        NetworkSecurity.parseLaunchableHttpUrl('https://e621.net/posts/1')
            ?.host,
        'e621.net',
      );
      expect(
        NetworkSecurity.parseLaunchableHttpUrl('http://localhost:3000')?.port,
        3000,
      );
      expect(
        NetworkSecurity.parseLaunchableHttpUrl('javascript:alert(1)'),
        isNull,
      );
      expect(
        NetworkSecurity.parseLaunchableHttpUrl('file:///etc/passwd'),
        isNull,
      );
      expect(NetworkSecurity.parseLaunchableHttpUrl('intent://open'), isNull);
      expect(NetworkSecurity.parseLaunchableHttpUrl('tel:+123456'), isNull);
      expect(NetworkSecurity.parseLaunchableHttpUrl('https://'), isNull);
      expect(NetworkSecurity.parseLaunchableHttpUrl('   '), isNull);
    });

    test('isSameOrigin handles default ports and cross-origin differences', () {
      expect(
        NetworkSecurity.isSameOrigin(
          Uri.parse('https://e621.net/a'),
          Uri.parse('https://E621.NET:443/b'),
        ),
        isTrue,
      );
      expect(
        NetworkSecurity.isSameOrigin(
          Uri.parse('https://huggingface.co/a'),
          Uri.parse('https://cdn-lfs.huggingface.co/b'),
        ),
        isFalse,
      );
      expect(
        NetworkSecurity.isSameOrigin(
          Uri.parse('https://e621.net/a'),
          Uri.parse('http://e621.net/a'),
        ),
        isFalse,
      );
      expect(
        NetworkSecurity.isSameOrigin(
          Uri.parse('https://e621.net:8443/a'),
          Uri.parse('https://e621.net/a'),
        ),
        isFalse,
      );
    });
  });

  group('NetworkSecurity.sanitizeErrorMessage & redactSensitiveText', () {
    test('strips URL query strings and redacts tokens, headers, and userInfo', () {
      const leaky =
          'Failed GET https://alice:s3cr3t@generativelanguage.googleapis.com/v1beta/models:generateContent?key=AIzaSyTestSecretKey123 '
          'with Bearer sk-ant-api03-secretToken123 and Basic YWxpY2U6c2VjcmV0 '
          'x-goog-api-key: AIzaSyHeaderSecret99 x-api-key=sk-proj-OpenAiSecret99 hf_secretTokenValue123';

      final sanitized = NetworkSecurity.redactSensitiveText(leaky);
      expect(sanitized, isNot(contains('s3cr3t')));
      expect(sanitized, isNot(contains('?key=')));
      expect(sanitized, isNot(contains('AIzaSyTestSecretKey123')));
      expect(sanitized, isNot(contains('AIzaSyHeaderSecret99')));
      expect(sanitized, isNot(contains('sk-ant-api03-secretToken123')));
      expect(sanitized, isNot(contains('YWxpY2U6c2VjcmV0')));
      expect(sanitized, isNot(contains('sk-proj-OpenAiSecret99')));
      expect(sanitized, isNot(contains('hf_secretTokenValue123')));
    });

    test(
      'summarizes DioException without leaking request URL or query params',
      () {
        final err = DioException(
          requestOptions: RequestOptions(
            path: 'https://generativelanguage.googleapis.com/v1beta?key=AIzaSecret123',
          ),
          response: Response(
            requestOptions: RequestOptions(path: '/v1beta'),
            statusCode: 401,
          ),
          type: DioExceptionType.badResponse,
          message: 'The request returned an invalid status code of 401 for https://generativelanguage.googleapis.com/v1beta?key=AIzaSecret123',
        );
        final msg = NetworkSecurity.sanitizeErrorMessage(err);
        expect(msg, 'HTTP 401 (bad response).');
        expect(msg, isNot(contains('AIzaSecret123')));
        expect(msg, isNot(contains('?key=')));
      },
    );
  });

  group('NetworkSecurity SHA-256 and path containment', () {
    test(
      'sha256BytesHex and sha256FileHex match FIPS 180-4 test vectors',
      () async {
        expect(
          NetworkSecurity.sha256BytesHex(utf8.encode('')),
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        );
        expect(
          NetworkSecurity.sha256BytesHex(utf8.encode('abc')),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
        );

        final tmpDir = Directory.systemTemp.createTempSync('e305_sha_test_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));
        final f = File('${tmpDir.path}/sample.txt')..writeAsStringSync('abc');
        expect(
          await NetworkSecurity.sha256FileHex(f),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
        );
      },
    );

    test(
      'isPathWithinDirectory blocks parent traversal and symlink escapes',
      () {
        final tmpDir = Directory.systemTemp.createTempSync('e305_path_test_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        final root = Directory('${tmpDir.path}/root')..createSync();
        final outside = Directory('${tmpDir.path}/outside')..createSync();
        final outsideFile = File('${outside.path}/secret.txt')
          ..writeAsStringSync('secret');

        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${root.path}/sub/image.png',
            root.path,
          ),
          isTrue,
        );
        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${outside.path}/secret.txt',
            root.path,
          ),
          isFalse,
        );

        final symlinkFile = Link('${root.path}/escape_link.txt')
          ..createSync(outsideFile.path);
        expect(
          NetworkSecurity.isPathWithinDirectory(symlinkFile.path, root.path),
          isFalse,
        );

        // Non-existent intermediate directory followed by `..` traversal must be rejected.
        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${root.path}/nonexistent/../../outside/secret.txt',
            root.path,
          ),
          isFalse,
        );
        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${root.path}/../outside/new_file.txt',
            root.path,
          ),
          isFalse,
        );
        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${root.path}/nonexistent/./image.png',
            root.path,
          ),
          isFalse,
        );
        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${root.path}/nonexistent/..',
            root.path,
          ),
          isFalse,
        );
        expect(
          NetworkSecurity.isPathWithinDirectory(root.path, root.path),
          isFalse,
        );
        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${root.path}_evil/image.png',
            root.path,
          ),
          isFalse,
        );

        // Broken symlink pointing outside must be rejected.
        final brokenLink = Link('${root.path}/broken_link.txt')
          ..createSync('${outside.path}/does_not_exist.txt');
        expect(
          NetworkSecurity.isPathWithinDirectory(brokenLink.path, root.path),
          isFalse,
        );

        // Ancestor directory symlink escaping root must be rejected for non-existent child.
        final dirLink = Link('${root.path}/dir_escape')
          ..createSync(outside.path);
        expect(
          NetworkSecurity.isPathWithinDirectory(
            '${dirLink.path}/new_file.txt',
            root.path,
          ),
          isFalse,
        );
      },
    );
  });
}
