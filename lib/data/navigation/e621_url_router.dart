import 'app_sections.dart';

/// Parsed native destination for an `e621.net` or `e926.net` URL.
///
/// Returned by [E621UrlRouter.parse] so the app can route pasted or tapped
/// site links directly to native screens with zero WebViews.
sealed class E621UrlTarget {
  const E621UrlTarget();
}

/// Opens a single post in `PostViewerScreen` (`/posts/<id>`, `/post/show/<id>`).
final class E621PostTarget extends E621UrlTarget {
  const E621PostTarget(this.postId);

  final int postId;

  @override
  bool operator ==(Object other) =>
      other is E621PostTarget && other.postId == postId;

  @override
  int get hashCode => Object.hash(E621PostTarget, postId);

  @override
  String toString() => 'E621PostTarget($postId)';
}

/// Switches to post search and runs [tags] (`/posts?tags=...`, `/favorites?user_id=...`).
final class E621PostSearchTarget extends E621UrlTarget {
  const E621PostSearchTarget(this.tags);

  final String tags;

  @override
  bool operator ==(Object other) =>
      other is E621PostSearchTarget && other.tags == tags;

  @override
  int get hashCode => Object.hash(E621PostSearchTarget, tags);

  @override
  String toString() => 'E621PostSearchTarget($tags)';
}

/// Opens `PopularArchiveScreen` (`/posts/popular`, `/explore/posts/popular`, `/popular`).
final class E621PopularTarget extends E621UrlTarget {
  const E621PopularTarget({this.date, this.scale});

  final DateTime? date;

  /// Optional scale (`day`, `week`, or `month`).
  final String? scale;

  @override
  bool operator ==(Object other) =>
      other is E621PopularTarget && other.date == date && other.scale == scale;

  @override
  int get hashCode => Object.hash(E621PopularTarget, date, scale);

  @override
  String toString() => 'E621PopularTarget(date: $date, scale: $scale)';
}

/// Opens a pool natively (`/pools/<id>`, `/pool/show/<id>`).
final class E621PoolTarget extends E621UrlTarget {
  const E621PoolTarget(this.poolId);

  final int poolId;

  @override
  bool operator ==(Object other) =>
      other is E621PoolTarget && other.poolId == poolId;

  @override
  int get hashCode => Object.hash(E621PoolTarget, poolId);

  @override
  String toString() => 'E621PoolTarget($poolId)';
}

/// Opens a post set natively (`/post_sets/<id>`).
final class E621PostSetTarget extends E621UrlTarget {
  const E621PostSetTarget(this.setId);

  final int setId;

  @override
  bool operator ==(Object other) =>
      other is E621PostSetTarget && other.setId == setId;

  @override
  int get hashCode => Object.hash(E621PostSetTarget, setId);

  @override
  String toString() => 'E621PostSetTarget($setId)';
}

/// Opens a user profile natively (`/users/<id>`, `/users/<name>`, `/user/show/<id>`).
final class E621UserTarget extends E621UrlTarget {
  const E621UserTarget(this.idOrName);

  final String idOrName;

  @override
  bool operator ==(Object other) =>
      other is E621UserTarget && other.idOrName == idOrName;

  @override
  int get hashCode => Object.hash(E621UserTarget, idOrName);

  @override
  String toString() => 'E621UserTarget($idOrName)';
}

/// Opens an artist profile natively (`/artists/<id>`, `/artists/show_or_new?name=...`).
final class E621ArtistTarget extends E621UrlTarget {
  const E621ArtistTarget({this.id, this.name})
    : assert(id != null || name != null, 'Either id or name must be set.');

  final int? id;
  final String? name;

  @override
  bool operator ==(Object other) =>
      other is E621ArtistTarget && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(E621ArtistTarget, id, name);

  @override
  String toString() => 'E621ArtistTarget(id: $id, name: $name)';
}

/// Opens a wiki article natively (`/wiki_pages/<id_or_title>`, `/wiki_pages/show_or_new?title=...`).
final class E621WikiTarget extends E621UrlTarget {
  const E621WikiTarget({this.id, this.title})
    : assert(id != null || title != null, 'Either id or title must be set.');

  final int? id;
  final String? title;

  @override
  bool operator ==(Object other) =>
      other is E621WikiTarget && other.id == id && other.title == title;

  @override
  int get hashCode => Object.hash(E621WikiTarget, id, title);

  @override
  String toString() => 'E621WikiTarget(id: $id, title: $title)';
}

/// Opens a forum topic natively (`/forum_topics/<id>`).
final class E621ForumTopicTarget extends E621UrlTarget {
  const E621ForumTopicTarget(this.topicId);

  final int topicId;

  @override
  bool operator ==(Object other) =>
      other is E621ForumTopicTarget && other.topicId == topicId;

  @override
  int get hashCode => Object.hash(E621ForumTopicTarget, topicId);

  @override
  String toString() => 'E621ForumTopicTarget($topicId)';
}

/// Resolves a forum post's parent topic and opens it (`/forum_posts/<id>`).
final class E621ForumPostTarget extends E621UrlTarget {
  const E621ForumPostTarget(this.postId);

  final int postId;

  @override
  bool operator ==(Object other) =>
      other is E621ForumPostTarget && other.postId == postId;

  @override
  int get hashCode => Object.hash(E621ForumPostTarget, postId);

  @override
  String toString() => 'E621ForumPostTarget($postId)';
}

/// Resolves a comment's parent post (or opens Comments) (`/comments/<id>`).
final class E621CommentTarget extends E621UrlTarget {
  const E621CommentTarget(this.commentId);

  final int commentId;

  @override
  bool operator ==(Object other) =>
      other is E621CommentTarget && other.commentId == commentId;

  @override
  int get hashCode => Object.hash(E621CommentTarget, commentId);

  @override
  String toString() => 'E621CommentTarget($commentId)';
}

/// Opens a blip thread or Blips listing (`/blips/<id>`).
final class E621BlipTarget extends E621UrlTarget {
  const E621BlipTarget(this.blipId);

  final int blipId;

  @override
  bool operator ==(Object other) =>
      other is E621BlipTarget && other.blipId == blipId;

  @override
  int get hashCode => Object.hash(E621BlipTarget, blipId);

  @override
  String toString() => 'E621BlipTarget($blipId)';
}

/// Opens a DMail message natively (`/dmails/<id>`).
final class E621DMailTarget extends E621UrlTarget {
  const E621DMailTarget(this.dmailId);

  final int dmailId;

  @override
  bool operator ==(Object other) =>
      other is E621DMailTarget && other.dmailId == dmailId;

  @override
  int get hashCode => Object.hash(E621DMailTarget, dmailId);

  @override
  String toString() => 'E621DMailTarget($dmailId)';
}

/// Opens a specific help page (`/help/<name>`, `/help_pages/<name>`).
final class E621HelpPageTarget extends E621UrlTarget {
  const E621HelpPageTarget(this.name);

  final String name;

  @override
  bool operator ==(Object other) =>
      other is E621HelpPageTarget && other.name == name;

  @override
  int get hashCode => Object.hash(E621HelpPageTarget, name);

  @override
  String toString() => 'E621HelpPageTarget($name)';
}

/// Opens Reverse Image Search (`/iqdb_queries`).
final class E621IqdbTarget extends E621UrlTarget {
  const E621IqdbTarget({this.postId, this.url, this.hash});

  final int? postId;
  final String? url;
  final String? hash;

  @override
  bool operator ==(Object other) =>
      other is E621IqdbTarget &&
      other.postId == postId &&
      other.url == url &&
      other.hash == hash;

  @override
  int get hashCode => Object.hash(E621IqdbTarget, postId, url, hash);

  @override
  String toString() =>
      'E621IqdbTarget(postId: $postId, url: $url, hash: $hash)';
}

/// Opens a native app section (listing/tool screen) directly.
final class E621SectionTarget extends E621UrlTarget {
  const E621SectionTarget(this.sectionId, {this.itemId});

  final AppSectionId sectionId;
  final int? itemId;

  @override
  bool operator ==(Object other) =>
      other is E621SectionTarget &&
      other.sectionId == sectionId &&
      other.itemId == itemId;

  @override
  int get hashCode => Object.hash(E621SectionTarget, sectionId, itemId);

  @override
  String toString() =>
      'E621SectionTarget($sectionId${itemId != null ? ', itemId: $itemId' : ''})';
}

/// Pure, zero-I/O parser mapping `e621.net` and `e926.net` URLs to native
/// [E621UrlTarget] destinations.
///
/// Only intercepts input when the ENTIRE trimmed string is a single e621/e926
/// URL so normal tag searches (such as `fox order:score` or
/// `source:https://e621.net/posts/1`) are never hijacked.
abstract final class E621UrlRouter {
  static const Set<String> _siteHosts = {
    'e621.net',
    'www.e621.net',
    'e926.net',
    'www.e926.net',
  };

  static const Set<String> _cdnHosts = {
    'static1.e621.net',
    'static1.e926.net',
  };

  static final RegExp _bareSiteUrlPattern = RegExp(
    r'^(?:www\.|static1\.)?(?:e621|e926)\.net/',
    caseSensitive: false,
  );

  static final RegExp _schemePattern = RegExp(
    r'^https?://',
    caseSensitive: false,
  );

  static final RegExp _whitespacePattern = RegExp(r'\s');

  static final RegExp _md5FilenamePattern = RegExp(
    r'^([a-f0-9]{32})(?:\.[a-z0-9]+)?$',
    caseSensitive: false,
  );

  static final RegExp _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  static const Set<String> _reservedUserSegments = {
    'new',
    'search',
    'upload_limit',
    'name_change_requests',
    'edit',
  };

  static const Set<String> _reservedArtistSegments = {
    'new',
    'search',
    'urls',
    'versions',
  };

  static const Set<String> _reservedWikiSegments = {
    'new',
    'search',
  };

  /// Parses [raw] into an [E621UrlTarget], or returns `null` if [raw] is not
  /// a standalone recognized `e621.net` / `e926.net` URL.
  static E621UrlTarget? parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _whitespacePattern.hasMatch(trimmed)) {
      return null;
    }

    final String normalized;
    if (_schemePattern.hasMatch(trimmed)) {
      normalized = trimmed;
    } else if (_bareSiteUrlPattern.hasMatch(trimmed)) {
      normalized = 'https://$trimmed';
    } else {
      return null;
    }

    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasAuthority) {
      return null;
    }
    return parseUri(uri);
  }

  /// Parses an already-constructed [Uri] into an [E621UrlTarget], or returns
  /// `null` if its host/path is not a recognized `e621.net` / `e926.net` route.
  static E621UrlTarget? parseUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (_cdnHosts.contains(host)) {
      return _parseCdnUri(uri);
    }
    if (!_siteHosts.contains(host)) {
      return null;
    }

    final segments = _normalizedSegments(uri);
    final params = uri.queryParameters;

    if (segments.isEmpty) {
      final tags = _extractTagsParam(params);
      if (tags != null && tags.isNotEmpty) {
        return E621PostSearchTarget(tags);
      }
      return const E621SectionTarget(AppSectionId.search);
    }

    final root = segments.first.toLowerCase();
    final second = segments.length >= 2 ? segments[1] : null;
    final third = segments.length >= 3 ? segments[2] : null;

    switch (root) {
      case 'posts':
        return _parsePostsRoute(second, params);
      case 'post':
        return _parseLegacyPostRoute(second, third, params);
      case 'popular':
        return _parsePopularParams(params);
      case 'explore':
        return _parseExploreRoute(segments, params);
      case 'favorites':
        return _parseFavoritesRoute(params);
      case 'pools':
        return _parsePoolsRoute(second);
      case 'pool':
        if (second?.toLowerCase() == 'show') {
          final id = _parsePositiveInt(third);
          if (id != null) return E621PoolTarget(id);
        }
        return const E621SectionTarget(AppSectionId.pools);
      case 'post_sets':
        final setId = _parsePositiveInt(second);
        if (setId != null) return E621PostSetTarget(setId);
        return const E621SectionTarget(AppSectionId.sets);
      case 'users':
        return _parseUsersRoute(second);
      case 'user':
        if (second?.toLowerCase() == 'show' &&
            third != null &&
            third.trim().isNotEmpty) {
          return E621UserTarget(third.trim());
        }
        return const E621SectionTarget(AppSectionId.users);
      case 'artists':
        return _parseArtistsRoute(second, params);
      case 'artist':
        if (second?.toLowerCase() == 'show') {
          final id = _parsePositiveInt(third);
          if (id != null) return E621ArtistTarget(id: id);
        }
        return const E621SectionTarget(AppSectionId.artists);
      case 'wiki_pages':
        return _parseWikiRoute(second, params);
      case 'wiki':
        if (second?.toLowerCase() == 'show') {
          final title = _firstNonEmpty(params, const [
            'title',
            'search[title]',
          ]);
          if (title != null) return E621WikiTarget(title: title);
        }
        return const E621SectionTarget(AppSectionId.wiki);
      case 'forum_topics':
        final topicId = _parsePositiveInt(second);
        if (topicId != null) return E621ForumTopicTarget(topicId);
        return const E621SectionTarget(AppSectionId.forums);
      case 'forum_posts':
        final postId = _parsePositiveInt(second);
        if (postId != null) return E621ForumPostTarget(postId);
        return const E621SectionTarget(AppSectionId.forums);
      case 'blips':
        final blipId = _parsePositiveInt(second);
        if (blipId != null) return E621BlipTarget(blipId);
        return const E621SectionTarget(AppSectionId.blips);
      case 'comments':
        final commentId = _parsePositiveInt(second);
        if (commentId != null) return E621CommentTarget(commentId);
        return const E621SectionTarget(AppSectionId.comments);
      case 'dmails':
        final dmailId = _parsePositiveInt(second);
        if (dmailId != null) return E621DMailTarget(dmailId);
        return const E621SectionTarget(AppSectionId.dmails);
      case 'tickets':
        return E621SectionTarget(
          AppSectionId.tickets,
          itemId: _parsePositiveInt(second),
        );
      case 'tags':
        return E621SectionTarget(
          AppSectionId.tags,
          itemId: _parsePositiveInt(second),
        );
      case 'tag_aliases':
      case 'tag_implications':
      case 'bulk_update_requests':
        return E621SectionTarget(
          AppSectionId.tagProposals,
          itemId: _parsePositiveInt(second),
        );
      case 'notes':
      case 'note_versions':
        return E621SectionTarget(
          AppSectionId.notes,
          itemId: _parsePositiveInt(second),
        );
      case 'post_versions':
        return E621SectionTarget(
          AppSectionId.postVersions,
          itemId: _parsePositiveInt(second),
        );
      case 'post_events':
        return E621SectionTarget(
          AppSectionId.postEvents,
          itemId: _parsePositiveInt(second),
        );
      case 'post_flags':
        return E621SectionTarget(
          AppSectionId.modqueue,
          itemId: _parsePositiveInt(second),
        );
      case 'post_replacements':
        return E621SectionTarget(
          AppSectionId.replacementsQueue,
          itemId: _parsePositiveInt(second),
        );
      case 'post_appeals':
        return E621SectionTarget(
          AppSectionId.appealsDesk,
          itemId: _parsePositiveInt(second),
        );
      case 'mod_actions':
        return E621SectionTarget(
          AppSectionId.modActions,
          itemId: _parsePositiveInt(second),
        );
      case 'takedowns':
        return E621SectionTarget(
          AppSectionId.takedowns,
          itemId: _parsePositiveInt(second),
        );
      case 'avoid_postings':
        return E621SectionTarget(
          AppSectionId.avoidPostings,
          itemId: _parsePositiveInt(second),
        );
      case 'bans':
        return E621SectionTarget(
          AppSectionId.bans,
          itemId: _parsePositiveInt(second),
        );
      case 'help':
      case 'help_pages':
        if (second != null &&
            second.trim().isNotEmpty &&
            second.toLowerCase() != 'new') {
          return E621HelpPageTarget(second.trim());
        }
        return const E621SectionTarget(AppSectionId.helpPages);
      case 'news_updates':
        return E621SectionTarget(
          AppSectionId.newsUpdates,
          itemId: _parsePositiveInt(second),
        );
      case 'mascots':
        return E621SectionTarget(
          AppSectionId.mascots,
          itemId: _parsePositiveInt(second),
        );
      case 'iqdb_queries':
        return E621IqdbTarget(
          postId: _parsePositiveInt(
            _firstNonEmpty(params, const ['post_id', 'search[post_id]']),
          ),
          url: _firstNonEmpty(params, const ['url', 'search[url]']),
          hash: _firstNonEmpty(params, const ['hash', 'search[hash]']),
        );
      case 'uploads':
        if (second?.toLowerCase() == 'new') {
          return const E621SectionTarget(AppSectionId.uploadPost);
        }
        return E621SectionTarget(
          AppSectionId.myUploads,
          itemId: _parsePositiveInt(second),
        );
      case 'upload_whitelists':
        return const E621SectionTarget(AppSectionId.uploadWhitelists);
      case 'stats':
        return const E621SectionTarget(AppSectionId.siteStats);
      case 'db_exports':
        return const E621SectionTarget(AppSectionId.dbExports);
      case 'search_trends':
        return const E621SectionTarget(AppSectionId.searchTrends);
      case 'saved_searches':
        return const E621SectionTarget(AppSectionId.savedSearches);
      default:
        return null;
    }
  }

  static E621UrlTarget? _parseCdnUri(Uri uri) {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;
    final match = _md5FilenamePattern.firstMatch(segments.last);
    if (match == null) return null;
    final md5 = match.group(1)!.toLowerCase();
    return E621PostSearchTarget('md5:$md5');
  }

  static E621UrlTarget? _parsePostsRoute(
    String? second,
    Map<String, String> params,
  ) {
    if (second == null) {
      return E621PostSearchTarget(_extractTagsParam(params) ?? '');
    }
    final lower = second.toLowerCase();
    if (lower == 'popular') {
      return _parsePopularParams(params);
    }
    if (lower == 'hot') {
      return const E621SectionTarget(AppSectionId.hot);
    }
    final postId = _parsePositiveInt(second);
    if (postId != null) {
      return E621PostTarget(postId);
    }
    return null;
  }

  static E621UrlTarget? _parseLegacyPostRoute(
    String? second,
    String? third,
    Map<String, String> params,
  ) {
    final lower = second?.toLowerCase();
    if (lower == 'show') {
      final postId = _parsePositiveInt(third);
      if (postId != null) return E621PostTarget(postId);
      return null;
    }
    if (lower == null || lower == 'index') {
      return E621PostSearchTarget(_extractTagsParam(params) ?? '');
    }
    if (lower == 'popular_by_day' ||
        lower == 'popular_by_week' ||
        lower == 'popular_by_month') {
      final scale = lower.substring('popular_by_'.length);
      return E621PopularTarget(
        date: _parseDateParam(params['date']),
        scale: scale,
      );
    }
    return null;
  }

  static E621UrlTarget? _parseExploreRoute(
    List<String> segments,
    Map<String, String> params,
  ) {
    if (segments.length >= 3 && segments[1].toLowerCase() == 'posts') {
      final leaf = segments[2].toLowerCase();
      if (leaf == 'popular') {
        return _parsePopularParams(params);
      }
      if (leaf == 'searches') {
        return const E621SectionTarget(AppSectionId.searchTrends);
      }
    }
    return null;
  }

  static E621PopularTarget _parsePopularParams(Map<String, String> params) {
    final rawScale = params['scale']?.trim().toLowerCase();
    final scale =
        rawScale == 'day' || rawScale == 'week' || rawScale == 'month'
        ? rawScale
        : null;
    return E621PopularTarget(
      date: _parseDateParam(params['date']),
      scale: scale,
    );
  }

  static E621UrlTarget _parseFavoritesRoute(Map<String, String> params) {
    final userId = _parsePositiveInt(params['user_id']);
    final tags = _extractTagsParam(params);
    if (userId != null) {
      final combined = (tags != null && tags.isNotEmpty)
          ? 'fav:$userId $tags'
          : 'fav:$userId';
      return E621PostSearchTarget(combined);
    }
    if (tags != null && tags.isNotEmpty) {
      return E621PostSearchTarget(tags);
    }
    return const E621SectionTarget(AppSectionId.favorites);
  }

  static E621UrlTarget _parsePoolsRoute(String? second) {
    final poolId = _parsePositiveInt(second);
    if (poolId != null) return E621PoolTarget(poolId);
    return const E621SectionTarget(AppSectionId.pools);
  }

  static E621UrlTarget _parseUsersRoute(String? second) {
    if (second == null || second.trim().isEmpty) {
      return const E621SectionTarget(AppSectionId.users);
    }
    final trimmed = second.trim();
    final lower = trimmed.toLowerCase();
    if (lower == 'home' || lower == 'me') {
      return const E621UserTarget('me');
    }
    if (_reservedUserSegments.contains(lower)) {
      return const E621SectionTarget(AppSectionId.users);
    }
    return E621UserTarget(trimmed);
  }

  static E621UrlTarget _parseArtistsRoute(
    String? second,
    Map<String, String> params,
  ) {
    if (second == null || second.trim().isEmpty) {
      return const E621SectionTarget(AppSectionId.artists);
    }
    final trimmed = second.trim();
    final lower = trimmed.toLowerCase();
    if (lower == 'banned') {
      return const E621SectionTarget(AppSectionId.avoidPostings);
    }
    if (lower == 'show_or_new') {
      final name = _firstNonEmpty(params, const ['name', 'search[name]']);
      if (name != null) return E621ArtistTarget(name: name);
      return const E621SectionTarget(AppSectionId.artists);
    }
    if (_reservedArtistSegments.contains(lower)) {
      return const E621SectionTarget(AppSectionId.artists);
    }
    final artistId = _parsePositiveInt(trimmed);
    if (artistId != null) {
      return E621ArtistTarget(id: artistId);
    }
    return E621ArtistTarget(name: trimmed);
  }

  static E621UrlTarget _parseWikiRoute(
    String? second,
    Map<String, String> params,
  ) {
    if (second == null || second.trim().isEmpty) {
      return const E621SectionTarget(AppSectionId.wiki);
    }
    final trimmed = second.trim();
    final lower = trimmed.toLowerCase();
    if (lower == 'show_or_new') {
      final title = _firstNonEmpty(params, const ['title', 'search[title]']);
      if (title != null) return E621WikiTarget(title: title);
      return const E621SectionTarget(AppSectionId.wiki);
    }
    if (_reservedWikiSegments.contains(lower)) {
      return const E621SectionTarget(AppSectionId.wiki);
    }
    final wikiId = _parsePositiveInt(trimmed);
    if (wikiId != null) {
      return E621WikiTarget(id: wikiId);
    }
    return E621WikiTarget(title: trimmed);
  }

  static List<String> _normalizedSegments(Uri uri) {
    final rawSegments = uri.pathSegments
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (rawSegments.isEmpty) return rawSegments;
    final last = rawSegments.last;
    final lowerLast = last.toLowerCase();
    if (lowerLast.endsWith('.json') && last.length > 5) {
      rawSegments[rawSegments.length - 1] = last.substring(0, last.length - 5);
    } else if (lowerLast.endsWith('.html') && last.length > 5) {
      rawSegments[rawSegments.length - 1] = last.substring(0, last.length - 5);
    }
    return rawSegments;
  }

  static String? _extractTagsParam(Map<String, String> params) {
    final raw = params['tags'] ?? params['search[tags]'];
    if (raw == null) return null;
    return raw.trim();
  }

  static String? _firstNonEmpty(Map<String, String> params, List<String> keys) {
    for (final key in keys) {
      final value = params[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  static int? _parsePositiveInt(String? raw) {
    if (raw == null) return null;
    final value = int.tryParse(raw.trim());
    if (value == null || value <= 0) return null;
    return value;
  }

  static DateTime? _parseDateParam(String? raw) {
    if (raw == null) return null;
    final match = _datePattern.firstMatch(raw.trim());
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }
}
