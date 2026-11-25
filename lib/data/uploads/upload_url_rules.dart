/// Upload URL whitelist rules, remote URL rewrite rules, and built-in art-site
/// URL auto-fixer used in Single and Batch / Pool Uploads.
library;

/// Single whitelist rule returned by `GET /upload_whitelists.json`.
class UploadWhitelistRule {
  UploadWhitelistRule({
    required this.id,
    required this.domain,
    required this.path,
    required this.allowed,
    this.reason = '',
    this.note = '',
    this.hidden = false,
  }) : _domainRegex = _tryAnchoredRegex(domain),
       _pathRegex = _tryAnchoredRegex(path);

  final int id;
  final String domain;
  final String path;
  final bool allowed;
  final String reason;
  final String note;
  final bool hidden;

  final RegExp? _domainRegex;
  final RegExp? _pathRegex;

  /// Whether [uri] matches both [domain] and [path] regex patterns.
  bool matchesUri(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    final domRe = _domainRegex;
    final pathRe = _pathRegex;
    if (domRe == null || pathRe == null) return false;
    if (!domRe.hasMatch(host)) return false;
    final fullPath = uri.path.isEmpty ? '/' : uri.path;
    final pathWithQuery = uri.hasQuery ? '$fullPath?${uri.query}' : fullPath;
    return pathRe.hasMatch(fullPath) || pathRe.hasMatch(pathWithQuery);
  }

  factory UploadWhitelistRule.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final id = rawId is int ? rawId : int.tryParse('$rawId') ?? 0;
    return UploadWhitelistRule(
      id: id,
      domain: (json['domain'] as String? ?? '').trim(),
      path: (json['path'] as String? ?? '').trim(),
      allowed: json['allowed'] == true,
      reason: (json['reason'] as String? ?? '').trim(),
      note: (json['note'] as String? ?? '').trim(),
      hidden: json['hidden'] == true,
    );
  }

  static RegExp? _tryAnchoredRegex(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final pattern =
          '${trimmed.startsWith('^') ? '' : '^'}$trimmed${trimmed.endsWith(r'$') ? '' : r'$'}';
      return RegExp(pattern, caseSensitive: false);
    } catch (_) {
      return null;
    }
  }
}

/// Optional server-provided URL rewrite rule (from `GET /upload_url_rules.json`
/// when available on a host).
class UploadUrlRewriteRule {
  UploadUrlRewriteRule({
    required this.id,
    required this.pattern,
    required this.replacement,
    this.note = '',
    this.isActive = true,
  }) : _regex = _tryRegex(pattern);

  final int id;
  final String pattern;
  final String replacement;
  final String note;
  final bool isActive;
  final RegExp? _regex;

  /// Applies this regex replacement to [url] if active and matching.
  String? tryRewrite(String url) {
    if (!isActive || _regex == null || replacement.isEmpty) return null;
    final match = _regex.firstMatch(url);
    if (match == null) return null;
    final rewritten = url.replaceFirstMapped(_regex, (m) {
      var out = replacement;
      for (var g = 1; g <= m.groupCount; g++) {
        final val = m.group(g) ?? '';
        out = out.replaceAll('\$$g', val).replaceAll('\\$g', val);
      }
      return out;
    });
    return rewritten != url ? rewritten : null;
  }

  factory UploadUrlRewriteRule.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final id = rawId is int ? rawId : int.tryParse('$rawId') ?? 0;
    return UploadUrlRewriteRule(
      id: id,
      pattern: (json['pattern'] ?? json['regex'] ?? '').toString().trim(),
      replacement: (json['replacement'] ?? json['rewrite'] ?? '')
          .toString()
          .trim(),
      note: (json['note'] ?? json['reason'] ?? json['description'] ?? '')
          .toString()
          .trim(),
      isActive: json['is_active'] != false,
    );
  }

  static RegExp? _tryRegex(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      return RegExp(trimmed, caseSensitive: false);
    } catch (_) {
      return null;
    }
  }
}

/// A concrete recommended rewrite for either a Direct Media URL or a Source URL.
class UrlFixSuggestion {
  const UrlFixSuggestion({
    required this.originalUrl,
    required this.fixedUrl,
    required this.reason,
    required this.ruleName,
  });

  final String originalUrl;
  final String fixedUrl;
  final String reason;
  final String ruleName;
}

/// Full evaluation of a Direct Media URL pasted into an upload form.
class DirectUrlEvaluation {
  const DirectUrlEvaluation({
    required this.url,
    required this.isValidHttpUrl,
    this.whitelistMatch,
    this.hasWhitelistCatalog = false,
    this.fixSuggestion,
    this.isLikelyWebPage = false,
    this.warningMessage,
  });

  final String url;
  final bool isValidHttpUrl;

  /// Matching rule from cached `GET /upload_whitelists.json`, if any.
  final UploadWhitelistRule? whitelistMatch;

  /// Whether a live whitelist catalog was loaded when evaluating this URL.
  final bool hasWhitelistCatalog;

  /// Recommended direct-URL rewrite (e.g. `name=large` → `name=orig` or
  /// `media.discordapp.net` → `cdn.discordapp.com`).
  final UrlFixSuggestion? fixSuggestion;

  /// True when the URL looks like a social/gallery HTML page (e.g. Twitter
  /// status, FurAffinity submission page, Bluesky post) rather than a direct
  /// image/video file.
  final bool isLikelyWebPage;

  /// Optional extra advisory warning (e.g. FurAffinity thumbnail URL).
  final String? warningMessage;

  bool get isWhitelisted => whitelistMatch != null && whitelistMatch!.allowed;
  bool get isExplicitlyDisallowed =>
      whitelistMatch != null && !whitelistMatch!.allowed;
  bool get isUnknownDomain =>
      hasWhitelistCatalog &&
      isValidHttpUrl &&
      whitelistMatch == null &&
      !isLikelyWebPage;
}

/// In-memory per-host cache for live `GET /upload_whitelists.json` and
/// optional `GET /upload_url_rules.json` rules so upload forms evaluate URLs
/// instantaneously without repeated network requests.
class UploadUrlRulesCache {
  UploadUrlRulesCache._();

  static final UploadUrlRulesCache instance = UploadUrlRulesCache._();

  final Map<String, List<UploadWhitelistRule>> _whitelistsByHost = {};
  final Map<String, List<UploadUrlRewriteRule>> _rewriteRulesByHost = {};

  List<UploadWhitelistRule> whitelistsFor(String host) =>
      _whitelistsByHost[host] ?? const [];

  List<UploadUrlRewriteRule> rewriteRulesFor(String host) =>
      _rewriteRulesByHost[host] ?? const [];

  bool hasLoaded(String host) => _whitelistsByHost.containsKey(host);

  void store(
    String host, {
    required List<UploadWhitelistRule> whitelists,
    List<UploadUrlRewriteRule> rewriteRules = const [],
  }) {
    _whitelistsByHost[host] = List.unmodifiable(whitelists);
    _rewriteRulesByHost[host] = List.unmodifiable(rewriteRules);
  }

  void clear() {
    _whitelistsByHost.clear();
    _rewriteRulesByHost.clear();
  }
}

/// Pure, instant client-side rule engine that evaluates Direct Media URLs
/// against e621's upload whitelists and recommends high-resolution / canonical
/// URL fixes for Direct URLs and Source URLs.
class UploadUrlRuleEngine {
  const UploadUrlRuleEngine._();

  static const Set<String> _trackingParams = {
    'utm_source',
    'utm_medium',
    'utm_campaign',
    'utm_term',
    'utm_content',
    'utm_id',
    'fbclid',
    'gclid',
    'si',
    'ref_src',
    'ref_url',
    'share_id',
  };

  static const Set<String> _twitterMirrorHosts = {
    'twitter.com',
    'www.twitter.com',
    'mobile.twitter.com',
    'vxtwitter.com',
    'www.vxtwitter.com',
    'fxtwitter.com',
    'www.fxtwitter.com',
    'fixvx.com',
    'www.fixvx.com',
    'fixupx.com',
    'www.fixupx.com',
    'mobile.x.com',
    'www.x.com',
  };

  static const Set<String> _httpsUpgradeHosts = {
    'pbs.twimg.com',
    'd.furaffinity.net',
    'd.facdn.net',
    'cdn.discordapp.com',
    'media.discordapp.net',
    'i.imgur.com',
    'imgur.com',
    'i.redd.it',
    'preview.redd.it',
    'media.tumblr.com',
    'i.pximg.net',
    'cdn.weasyl.com',
    'art.ngfiles.com',
    'images.artfight.net',
    'dl.dropboxusercontent.com',
    'x.com',
    'twitter.com',
    'www.furaffinity.net',
    'furaffinity.net',
    'bsky.app',
    'www.pixiv.net',
    'pixiv.net',
    'inkbunny.net',
    'www.weasyl.com',
    'itaku.ee',
  };

  /// Evaluates a Direct Media URL against cached [whitelists], optional
  /// [remoteRules], and built-in art-site URL fixers.
  static DirectUrlEvaluation evaluateDirectUrl(
    String rawUrl, {
    List<UploadWhitelistRule> whitelists = const [],
    List<UploadUrlRewriteRule> remoteRules = const [],
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return DirectUrlEvaluation(
        url: '',
        isValidHttpUrl: false,
        hasWhitelistCatalog: whitelists.isNotEmpty,
      );
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return DirectUrlEvaluation(
        url: trimmed,
        isValidHttpUrl: false,
        hasWhitelistCatalog: whitelists.isNotEmpty,
      );
    }

    // Check remote server rewrite rules first when present.
    UrlFixSuggestion? fix;
    for (final rule in remoteRules) {
      final rewritten = rule.tryRewrite(trimmed);
      if (rewritten != null) {
        fix = UrlFixSuggestion(
          originalUrl: trimmed,
          fixedUrl: rewritten,
          reason: rule.note.isNotEmpty
              ? rule.note
              : 'Matches site upload URL rule.',
          ruleName: 'Site URL rule',
        );
        break;
      }
    }

    // Apply built-in direct-media URL fixers if no remote rule matched.
    fix ??= _suggestDirectUrlFix(trimmed, uri);

    final isWebPage = _isLikelyGalleryWebPage(uri);
    final warning = _detectDirectUrlWarning(uri);

    // Match against cached whitelist rules (preferring disallowed rules if both match).
    UploadWhitelistRule? matched;
    for (final rule in whitelists) {
      if (rule.matchesUri(uri)) {
        matched = rule;
        if (!rule.allowed) break;
      }
    }

    return DirectUrlEvaluation(
      url: trimmed,
      isValidHttpUrl: true,
      whitelistMatch: matched,
      hasWhitelistCatalog: whitelists.isNotEmpty,
      fixSuggestion: fix,
      isLikelyWebPage: isWebPage,
      warningMessage: warning,
    );
  }

  /// Evaluates newline-separated Source URLs and returns all recommended cleanups.
  static List<UrlFixSuggestion> evaluateSourceUrls(String rawSources) {
    final fixes = <UrlFixSuggestion>[];
    for (final rawLine in rawSources.split('\n')) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty || trimmed.startsWith('-')) continue;
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        continue;
      }
      final fix = _suggestSourceUrlFix(trimmed, uri);
      if (fix != null) {
        fixes.add(fix);
      }
    }
    return fixes;
  }

  /// Applies all recommended source URL cleanups while preserving blank lines,
  /// struck (`-...`) sources, and plain-text notes untouched.
  static String applySourceUrlFixes(String rawSources) {
    final lines = rawSources.split('\n');
    final updated = <String>[];
    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty || trimmed.startsWith('-')) {
        updated.add(rawLine);
        continue;
      }
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        updated.add(rawLine);
        continue;
      }
      final fix = _suggestSourceUrlFix(trimmed, uri);
      updated.add(fix?.fixedUrl ?? rawLine);
    }
    return updated.join('\n');
  }

  static UrlFixSuggestion? _suggestDirectUrlFix(String original, Uri uri) {
    final host = uri.host.toLowerCase();
    final path = uri.path;

    // 1. Twitter/X media (`pbs.twimg.com/media/...`): enforce `name=orig`.
    if (host == 'pbs.twimg.com' && path.startsWith('/media/')) {
      // Legacy `:large` / `:small` / `:medium` / `:orig` suffix format.
      final legacyMatch = RegExp(
        r'^(/media/[A-Za-z0-9_-]+)\.([a-z0-9]+)(?::([a-z0-9]+))?$',
        caseSensitive: false,
      ).firstMatch(path);
      if (legacyMatch != null) {
        final basePath = legacyMatch.group(1)!;
        final ext = legacyMatch.group(2)!.toLowerCase();
        final size = (legacyMatch.group(3) ?? '').toLowerCase();
        if (size != 'orig') {
          final fixed = Uri(
            scheme: 'https',
            host: 'pbs.twimg.com',
            path: basePath,
            queryParameters: {'format': ext, 'name': 'orig'},
          ).toString();
          if (fixed != original) {
            return UrlFixSuggestion(
              originalUrl: original,
              fixedUrl: fixed,
              reason:
                  'Upgrade Twitter/X image URL to full original resolution (name=orig).',
              ruleName: 'Twitter/X Original',
            );
          }
        }
      }

      // Modern `?format=jpg&name=large` format.
      final params = Map<String, String>.from(uri.queryParameters);
      final currentName = (params['name'] ?? '').toLowerCase();
      if (params.containsKey('format') && currentName != 'orig') {
        params['name'] = 'orig';
        final fixed = uri
            .replace(scheme: 'https', queryParameters: params)
            .toString();
        if (fixed != original) {
          return UrlFixSuggestion(
            originalUrl: original,
            fixedUrl: fixed,
            reason:
                'Use name=orig instead of "${currentName.isEmpty ? 'default' : currentName}" for full-resolution Twitter/X media.',
            ruleName: 'Twitter/X Original',
          );
        }
      }
    }

    // 2. Discord proxy (`media.discordapp.net` -> `cdn.discordapp.com`, drop resize params).
    if (host == 'media.discordapp.net' && path.startsWith('/attachments/')) {
      final cleanedParams = Map<String, String>.from(uri.queryParameters)
        ..remove('width')
        ..remove('height')
        ..remove('format')
        ..remove('quality');
      final fixed = _withCleanedQuery(
        uri.replace(scheme: 'https', host: 'cdn.discordapp.com'),
        cleanedParams,
      ).toString();
      if (fixed != original) {
        return UrlFixSuggestion(
          originalUrl: original,
          fixedUrl: fixed,
          reason:
              'Switch media.discordapp.net to whitelisted cdn.discordapp.com and remove resize parameters.',
          ruleName: 'Discord CDN',
        );
      }
    }

    // 3. FurAffinity legacy CDN (`d.facdn.net` -> `d.furaffinity.net`).
    if (host == 'd.facdn.net') {
      final fixed = uri
          .replace(scheme: 'https', host: 'd.furaffinity.net')
          .toString();
      if (fixed != original) {
        return UrlFixSuggestion(
          originalUrl: original,
          fixedUrl: fixed,
          reason:
              'Rewrite legacy d.facdn.net to whitelisted d.furaffinity.net.',
          ruleName: 'FurAffinity CDN',
        );
      }
    }

    // 4. Reddit preview (`preview.redd.it` -> `i.redd.it`).
    if (host == 'preview.redd.it' && path.length > 1) {
      final fixed = Uri(
        scheme: 'https',
        host: 'i.redd.it',
        path: path,
      ).toString();
      if (fixed != original) {
        return UrlFixSuggestion(
          originalUrl: original,
          fixedUrl: fixed,
          reason:
              'Rewrite preview.redd.it thumbnail to full-resolution whitelisted i.redd.it.',
          ruleName: 'Reddit Direct',
        );
      }
    }

    // 5. Dropbox share link (`dropbox.com` -> `dl.dropboxusercontent.com`).
    if ((host == 'www.dropbox.com' || host == 'dropbox.com') &&
        (path.startsWith('/s/') || path.startsWith('/scl/fi/'))) {
      final cleanedParams = Map<String, String>.from(uri.queryParameters)
        ..remove('dl');
      final fixed = _withCleanedQuery(
        uri.replace(scheme: 'https', host: 'dl.dropboxusercontent.com'),
        cleanedParams,
      ).toString();
      if (fixed != original) {
        return UrlFixSuggestion(
          originalUrl: original,
          fixedUrl: fixed,
          reason:
              'Rewrite Dropbox preview page to direct whitelisted dl.dropboxusercontent.com link.',
          ruleName: 'Dropbox Direct',
        );
      }
    }

    // 6. Imgur direct file on root/mobile host (`imgur.com/abc.png` -> `i.imgur.com/abc.png`).
    if ((host == 'imgur.com' || host == 'www.imgur.com' || host == 'm.imgur.com') &&
        RegExp(r'^/[A-Za-z0-9]+\.(png|jpe?g|gif|webp|mp4)$', caseSensitive: false)
            .hasMatch(path)) {
      final fixed = Uri(
        scheme: 'https',
        host: 'i.imgur.com',
        path: path,
      ).toString();
      if (fixed != original) {
        return UrlFixSuggestion(
          originalUrl: original,
          fixedUrl: fixed,
          reason: 'Use whitelisted direct host i.imgur.com.',
          ruleName: 'Imgur Direct',
        );
      }
    }

    // 7. Upgrade insecure HTTP to HTTPS on known art media hosts.
    if (uri.scheme == 'http' && _httpsUpgradeHosts.contains(host)) {
      final fixed = uri.replace(scheme: 'https').toString();
      return UrlFixSuggestion(
        originalUrl: original,
        fixedUrl: fixed,
        reason: 'Upgrade http:// to https://.',
        ruleName: 'HTTPS Upgrade',
      );
    }

    return null;
  }

  static UrlFixSuggestion? _suggestSourceUrlFix(String original, Uri uri) {
    var next = uri;
    final reasons = <String>[];
    final host = uri.host.toLowerCase();

    // Normalize Twitter/X mirror & mobile domains (`vxtwitter`, `fxtwitter`, `mobile.twitter.com`).
    if (_twitterMirrorHosts.contains(host)) {
      final isMirror =
          host.contains('vxtwitter') ||
          host.contains('fxtwitter') ||
          host.contains('fixvx') ||
          host.contains('fixupx');
      if (isMirror || host.startsWith('mobile.')) {
        next = next.replace(scheme: 'https', host: 'x.com');
        reasons.add('Normalize $host to x.com');
      }
    }

    // Strip X/Twitter tracking query params (`s`, `t`).
    final nextHost = next.host.toLowerCase();
    if (nextHost == 'x.com' ||
        nextHost == 'twitter.com' ||
        nextHost == 'www.twitter.com') {
      final params = Map<String, String>.from(next.queryParameters);
      final removed = <String>[];
      for (final key in ['s', 't', ..._trackingParams]) {
        if (params.remove(key) != null) removed.add(key);
      }
      if (removed.isNotEmpty) {
        next = _withCleanedQuery(next, params);
        reasons.add('Remove tracking parameters');
      }
    } else if (next.hasQuery) {
      final params = Map<String, String>.from(next.queryParameters);
      var removedAny = false;
      for (final key in _trackingParams) {
        if (params.remove(key) != null) removedAny = true;
      }
      if (removedAny) {
        next = _withCleanedQuery(next, params);
        reasons.add('Remove tracking parameters');
      }
    }

    // FurAffinity `/full/<id>` -> canonical `/view/<id>/`.
    if (nextHost == 'furaffinity.net' || nextHost == 'www.furaffinity.net') {
      final faFull = RegExp(r'^/full/(\d+)/?$').firstMatch(next.path);
      if (faFull != null) {
        next = next.replace(
          scheme: 'https',
          host: 'www.furaffinity.net',
          path: '/view/${faFull.group(1)}/',
        );
        reasons.add('Normalize FurAffinity /full/ link to /view/');
      }
    }

    // Also clean direct media URLs pasted as sources (e.g. Twitter `name=large` -> `name=orig`).
    final directFix = _suggestDirectUrlFix(next.toString(), next);
    if (directFix != null) {
      return UrlFixSuggestion(
        originalUrl: original,
        fixedUrl: directFix.fixedUrl,
        reason: reasons.isEmpty
            ? directFix.reason
            : '${reasons.join('; ')}; ${directFix.reason}',
        ruleName: directFix.ruleName,
      );
    }

    // Upgrade HTTP -> HTTPS on known hosts.
    if (next.scheme == 'http' && _httpsUpgradeHosts.contains(nextHost)) {
      next = next.replace(scheme: 'https');
      reasons.add('Upgrade to https://');
    }

    final fixed = next.toString();
    if (fixed == original || reasons.isEmpty) return null;
    return UrlFixSuggestion(
      originalUrl: original,
      fixedUrl: fixed,
      reason: reasons.join('; '),
      ruleName: 'Source Cleanup',
    );
  }

  static bool _isLikelyGalleryWebPage(Uri uri) {
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();
    if ((host == 'x.com' ||
            host.endsWith('.x.com') ||
            host == 'twitter.com' ||
            host.endsWith('.twitter.com') ||
            _twitterMirrorHosts.contains(host)) &&
        path.contains('/status/')) {
      return true;
    }
    if ((host == 'furaffinity.net' || host == 'www.furaffinity.net') &&
        (path.startsWith('/view/') || path.startsWith('/full/'))) {
      return true;
    }
    if (host == 'bsky.app' && path.contains('/post/')) return true;
    if ((host == 'pixiv.net' || host == 'www.pixiv.net') &&
        path.contains('/artworks/')) {
      return true;
    }
    if ((host == 'deviantart.com' || host == 'www.deviantart.com') &&
        path.contains('/art/')) {
      return true;
    }
    if ((host == 'inkbunny.net' || host == 'www.inkbunny.net') &&
        path.startsWith('/s/')) {
      return true;
    }
    if ((host == 'weasyl.com' || host == 'www.weasyl.com') &&
        path.contains('/submissions/')) {
      return true;
    }
    if (host == 'itaku.ee' && path.startsWith('/images/')) return true;
    if ((host == 'newgrounds.com' || host == 'www.newgrounds.com') &&
        path.startsWith('/art/view/')) {
      return true;
    }
    if ((host == 'artstation.com' || host == 'www.artstation.com') &&
        path.startsWith('/artwork/')) {
      return true;
    }
    return false;
  }

  static String? _detectDirectUrlWarning(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host == 't.furaffinity.net' || host == 't.facdn.net') {
      return 'This looks like a FurAffinity thumbnail URL. Use the full-resolution d.furaffinity.net download link instead.';
    }
    if (host == 'cdn.bsky.app' && uri.path.contains('/feed_thumbnail/')) {
      return 'This is a Bluesky thumbnail URL. Use the full-resolution image or upload the downloaded original file.';
    }
    return null;
  }

  /// Replaces [uri]'s query parameters with [params], cleanly stripping `?`
  /// altogether when [params] is empty (since `Uri.replace(queryParameters: null)`
  /// preserves the existing query in Dart).
  static Uri _withCleanedQuery(Uri uri, Map<String, String> params) {
    if (params.isEmpty) {
      return Uri(
        scheme: uri.scheme,
        userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: uri.path,
        fragment: uri.hasFragment ? uri.fragment : null,
      );
    }
    return uri.replace(queryParameters: params);
  }
}
