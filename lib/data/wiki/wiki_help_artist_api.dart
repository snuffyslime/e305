import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';

/// Maximum entries accepted by e621 for artist `other_names` and `urls`.
const int kArtistMaxListEntries = 25;

/// Maximum length of a single artist `other_name` entry before e621 truncates.
const int kArtistMaxOtherNameLength = 100;

/// Maximum length of a single artist URL enforced by e621.
const int kArtistMaxUrlLength = 512;

// ---------------------------------------------------------------------------
// Wiki Models
// ---------------------------------------------------------------------------

/// Full e621/e926 wiki page payload (`GET /wiki_pages/{idOrTitle}.json`).
class WikiPageDetail {
  const WikiPageDetail({
    required this.id,
    required this.title,
    required this.body,
    required this.creatorId,
    this.creatorName = '',
    this.updaterId,
    this.isLocked = false,
    this.isDeleted = false,
    this.otherNames = const [],
    this.parent,
    this.categoryId = 0,
    this.featuredPosts = const [],
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String title;
  final String body;
  final int creatorId;
  final String creatorName;
  final int? updaterId;
  final bool isLocked;
  final bool isDeleted;
  final List<String> otherNames;
  final String? parent;
  final int categoryId;
  final List<int> featuredPosts;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Human-readable page title with underscores replaced by spaces.
  String get displayTitle => title.replaceAll('_', ' ');

  /// Space-separated featured post IDs suitable for `wiki_page[featured_posts_string]`.
  String get featuredPostsString => featuredPosts.join(' ');

  WikiPageDetail copyWith({
    int? id,
    String? title,
    String? body,
    int? creatorId,
    String? creatorName,
    int? updaterId,
    bool? isLocked,
    bool? isDeleted,
    List<String>? otherNames,
    String? parent,
    bool clearParent = false,
    int? categoryId,
    List<int>? featuredPosts,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return WikiPageDetail(
      id: id ?? this.id,
      title: title ?? this.title,
      body: body ?? this.body,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      updaterId: updaterId ?? this.updaterId,
      isLocked: isLocked ?? this.isLocked,
      isDeleted: isDeleted ?? this.isDeleted,
      otherNames: otherNames ?? this.otherNames,
      parent: clearParent ? null : (parent ?? this.parent),
      categoryId: categoryId ?? this.categoryId,
      featuredPosts: featuredPosts ?? this.featuredPosts,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory WikiPageDetail.fromJson(Map<String, dynamic> json) {
    final rawParent = _asOptStr(json['parent']);
    return WikiPageDetail(
      id: _asInt(json['id']) ?? 0,
      title: _asStr(json['title']),
      body: _asStr(json['body']),
      creatorId: _asInt(json['creator_id']) ?? 0,
      creatorName: _asStr(json['creator_name']),
      updaterId: _asInt(json['updater_id']),
      isLocked: json['is_locked'] == true,
      isDeleted: json['is_deleted'] == true,
      otherNames: _asStringList(json['other_names']),
      parent: (rawParent != null && rawParent.isNotEmpty) ? rawParent : null,
      categoryId: _asInt(json['category_id']) ?? 0,
      featuredPosts: _asIntList(json['featured_posts']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Historical revision of a wiki page (`GET /wiki_page_versions.json`).
class WikiVersionItem {
  const WikiVersionItem({
    required this.id,
    required this.wikiPageId,
    required this.title,
    required this.body,
    required this.updaterId,
    this.updaterName,
    this.isLocked = false,
    this.isDeleted = false,
    this.otherNames = const [],
    this.parent,
    this.reason,
    this.featuredPosts = const [],
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int wikiPageId;
  final String title;
  final String body;
  final int updaterId;
  final String? updaterName;
  final bool isLocked;
  final bool isDeleted;
  final List<String> otherNames;
  final String? parent;
  final String? reason;
  final List<int> featuredPosts;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get displayUpdater =>
      (updaterName != null && updaterName!.trim().isNotEmpty)
      ? updaterName!.trim()
      : 'User #$updaterId';

  factory WikiVersionItem.fromJson(Map<String, dynamic> json) {
    final rawParent = _asOptStr(json['parent']);
    final rawReason = _asOptStr(json['reason']);
    return WikiVersionItem(
      id: _asInt(json['id']) ?? 0,
      wikiPageId: _asInt(json['wiki_page_id']) ?? 0,
      title: _asStr(json['title']),
      body: _asStr(json['body']),
      updaterId: _asInt(json['updater_id']) ?? 0,
      updaterName: _asOptStr(json['updater_name']),
      isLocked: json['is_locked'] == true,
      isDeleted: json['is_deleted'] == true,
      otherNames: _asStringList(json['other_names']),
      parent: (rawParent != null && rawParent.isNotEmpty) ? rawParent : null,
      reason: (rawReason != null && rawReason.isNotEmpty) ? rawReason : null,
      featuredPosts: _asIntList(json['featured_posts']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

// ---------------------------------------------------------------------------
// Help Page Models
// ---------------------------------------------------------------------------

/// Official e621/e926 Help Page metadata (`GET /help/list.json`, `GET /help/{idOrName}.json`).
class HelpPageItem {
  const HelpPageItem({
    required this.id,
    required this.name,
    required this.title,
    required this.wikiPage,
    this.related = '',
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String name;
  final String title;
  final String wikiPage;
  final String related;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Human-readable title falling back to [name] with spaces.
  String get displayTitle {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isNotEmpty) return trimmedTitle;
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return 'Help';
    final words = trimmedName.replaceAll('_', ' ').split(RegExp(r'\s+'));
    return words
        .map(
          (w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}',
        )
        .join(' ');
  }

  /// Parsed list of related help page slugs from [related].
  List<String> get relatedSlugs {
    final trimmed = related.trim();
    if (trimmed.isEmpty) return const [];
    final seen = <String>{};
    final result = <String>[];
    for (final raw in trimmed.split(RegExp(r'[\s,]+'))) {
      final clean = raw.trim();
      if (clean.isNotEmpty && seen.add(clean)) {
        result.add(clean);
      }
    }
    return List.unmodifiable(result);
  }

  factory HelpPageItem.fromJson(Map<String, dynamic> json) => HelpPageItem(
    id: _asInt(json['id']) ?? 0,
    name: _asStr(json['name']),
    title: _asStr(json['title']),
    wikiPage: _asStr(json['wiki_page']),
    related: _asStr(json['related']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

// ---------------------------------------------------------------------------
// Artist Models
// ---------------------------------------------------------------------------

/// Structured artist URL entry (`ArtistURL` schema).
class ArtistUrlEntry {
  const ArtistUrlEntry({
    required this.id,
    required this.artistId,
    required this.url,
    required this.normalizedUrl,
    this.isActive = true,
    this.artistName,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int artistId;
  final String url;
  final String normalizedUrl;
  final bool isActive;

  /// Optional artist tag name when embedded or resolved alongside the URL.
  final String? artistName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Formats this URL for `artist[url_string]` (`-url` marks dead/inactive).
  String get editorLine => isActive ? url : '-$url';

  /// Extracts a clean lowercase hostname (without leading `www.`).
  String get domain {
    final candidate = url.trim().isNotEmpty ? url.trim() : normalizedUrl.trim();
    final uri = Uri.tryParse(candidate);
    if (uri != null && uri.host.isNotEmpty) {
      return uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    }
    return '';
  }

  ArtistUrlEntry copyWith({
    int? id,
    int? artistId,
    String? url,
    String? normalizedUrl,
    bool? isActive,
    String? artistName,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ArtistUrlEntry(
      id: id ?? this.id,
      artistId: artistId ?? this.artistId,
      url: url ?? this.url,
      normalizedUrl: normalizedUrl ?? this.normalizedUrl,
      isActive: isActive ?? this.isActive,
      artistName: artistName ?? this.artistName,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory ArtistUrlEntry.fromJson(Map<String, dynamic> json) {
    final rawUrl = _asStr(json['url']);
    final rawNormalized = _asStr(json['normalized_url']);
    String? embeddedArtistName = _asOptStr(json['artist_name']);
    if (embeddedArtistName == null && json['artist'] is Map) {
      embeddedArtistName = _asOptStr(
        (json['artist'] as Map)['name'],
      );
    }
    return ArtistUrlEntry(
      id: _asInt(json['id']) ?? 0,
      artistId: _asInt(json['artist_id']) ?? 0,
      url: rawUrl,
      normalizedUrl: rawNormalized.isNotEmpty ? rawNormalized : rawUrl,
      isActive: json['is_active'] != false,
      artistName: embeddedArtistName,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Full e621/e926 artist profile (`GET /artists/{idOrName}.json`).
class ArtistDetailItem {
  const ArtistDetailItem({
    required this.id,
    required this.name,
    this.otherNames = const [],
    this.groupName = '',
    this.isActive = true,
    this.isLocked = false,
    this.linkedUserId,
    this.notes = '',
    this.urls = const [],
    this.domains = const [],
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String name;
  final List<String> otherNames;
  final String groupName;
  final bool isActive;
  final bool isLocked;
  final int? linkedUserId;
  final String notes;
  final List<ArtistUrlEntry> urls;
  final List<String> domains;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get displayName => name.replaceAll('_', ' ');

  List<ArtistUrlEntry> get activeUrls =>
      urls.where((u) => u.isActive).toList(growable: false);

  List<ArtistUrlEntry> get deadUrls =>
      urls.where((u) => !u.isActive).toList(growable: false);

  factory ArtistDetailItem.fromJson(Map<String, dynamic> json) {
    final artistId = _asInt(json['id']) ?? 0;
    final parsedUrls = <ArtistUrlEntry>[];
    if (json['urls'] is List) {
      for (final raw in json['urls'] as List) {
        if (raw is Map) {
          parsedUrls.add(
            ArtistUrlEntry.fromJson(Map<String, dynamic>.from(raw)),
          );
        } else if (raw is String && raw.trim().isNotEmpty) {
          final trimmed = raw.trim();
          final isDead = trimmed.startsWith('-');
          final clean = isDead ? trimmed.substring(1).trim() : trimmed;
          if (clean.isNotEmpty) {
            parsedUrls.add(
              ArtistUrlEntry(
                id: 0,
                artistId: artistId,
                url: clean,
                normalizedUrl: clean,
                isActive: !isDead,
              ),
            );
          }
        }
      }
    }

    final parsedDomains = <String>[];
    final seenDomains = <String>{};
    if (json['domains'] is List) {
      for (final item in json['domains'] as List) {
        String? domain;
        if (item is String) {
          domain = item.trim();
        } else if (item is List && item.isNotEmpty && item.first is String) {
          domain = (item.first as String).trim();
        }
        if (domain != null &&
            domain.isNotEmpty &&
            seenDomains.add(domain.toLowerCase())) {
          parsedDomains.add(domain);
        }
      }
    }
    if (parsedDomains.isEmpty) {
      for (final entry in parsedUrls) {
        final d = entry.domain;
        if (d.isNotEmpty && seenDomains.add(d)) {
          parsedDomains.add(d);
        }
      }
    }

    return ArtistDetailItem(
      id: artistId,
      name: _asStr(json['name']),
      otherNames: _asStringList(json['other_names']),
      groupName: _asStr(json['group_name']),
      isActive: json['is_active'] != false,
      isLocked: json['is_locked'] == true,
      linkedUserId: _asInt(json['linked_user_id']),
      notes: _asStr(json['notes']),
      urls: List.unmodifiable(parsedUrls),
      domains: List.unmodifiable(parsedDomains),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Historical revision of an artist entry (`GET /artist_versions.json`).
class ArtistVersionItem {
  const ArtistVersionItem({
    required this.id,
    required this.artistId,
    required this.name,
    this.otherNames = const [],
    this.groupName = '',
    this.urls = const [],
    required this.updaterId,
    this.updaterName,
    this.notesChanged = false,
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int artistId;
  final String name;
  final List<String> otherNames;
  final String groupName;
  final List<String> urls;
  final int updaterId;
  final String? updaterName;
  final bool notesChanged;
  final bool isActive;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get displayUpdater =>
      (updaterName != null && updaterName!.trim().isNotEmpty)
      ? updaterName!.trim()
      : 'User #$updaterId';

  factory ArtistVersionItem.fromJson(Map<String, dynamic> json) =>
      ArtistVersionItem(
        id: _asInt(json['id']) ?? 0,
        artistId: _asInt(json['artist_id']) ?? 0,
        name: _asStr(json['name']),
        otherNames: _asStringList(json['other_names']),
        groupName: _asStr(json['group_name']),
        urls: _asStringList(json['urls']),
        updaterId: _asInt(json['updater_id']) ?? 0,
        updaterName: _asOptStr(json['updater_name']),
        notesChanged: json['notes_changed'] == true,
        isActive: json['is_active'] != false,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

// ---------------------------------------------------------------------------
// API Service
// ---------------------------------------------------------------------------

/// Native e621/e926 API wrapper for two-way Wiki pages & versions, Help pages,
/// full Artist profiles & versions, and Artist URL reverse-lookup.
class WikiHelpArtistApi {
  const WikiHelpArtistApi(this.client);

  final E621ApiClient client;

  // -------------------------------------------------------------------------
  // Wiki Pages & Versions
  // -------------------------------------------------------------------------

  /// Fetches a single wiki page by numeric ID or title slug
  /// (`GET /wiki_pages/{idOrTitle}.json`).
  Future<WikiPageDetail> fetchWikiPage({
    required SiteAccount account,
    required Object idOrTitle,
    CancelToken? cancelToken,
  }) async {
    final encoded = _encodeIdOrSlug(idOrTitle);
    final data = await client.getEndpointJson(
      account: account,
      path: '/wiki_pages/$encoded.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return WikiPageDetail.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected wiki page response format.');
  }

  /// Creates a new wiki page (`POST /wiki_pages.json`).
  Future<WikiPageDetail> createWikiPage({
    required SiteAccount account,
    required String title,
    required String body,
    String? parent,
    List<String>? otherNames,
    List<int>? featuredPosts,
    String? featuredPostsString,
    String? editReason,
    bool? isLocked,
    bool? isDeleted,
    CancelToken? cancelToken,
  }) async {
    final cleanTitle = _normalizeSlug(title);
    if (cleanTitle.isEmpty) {
      throw const ApiException('Wiki page title cannot be empty.');
    }
    final form = <String, dynamic>{
      'wiki_page[title]': cleanTitle,
      'wiki_page[body]': body,
    };
    if (parent != null) {
      form['wiki_page[parent]'] = _normalizeSlug(parent);
    }
    if (otherNames != null) {
      final cleaned = _cleanOtherNames(otherNames);
      form['wiki_page[other_names_string]'] = cleaned.join(' ');
    }
    final featuredStr = _resolveFeaturedPostsString(
      featuredPosts: featuredPosts,
      featuredPostsString: featuredPostsString,
    );
    if (featuredStr != null) {
      form['wiki_page[featured_posts_string]'] = featuredStr;
    }
    if (editReason != null && editReason.trim().isNotEmpty) {
      form['wiki_page[edit_reason]'] = editReason.trim();
    }
    if (isLocked != null) {
      form['wiki_page[is_locked]'] = isLocked.toString();
    }
    if (isDeleted != null) {
      form['wiki_page[is_deleted]'] = isDeleted.toString();
    }

    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/wiki_pages.json',
      formData: form,
      authErrorMessage: 'Sign in to create wiki pages.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return WikiPageDetail.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected create wiki page response format.');
  }

  /// Updates an existing wiki page (`PATCH /wiki_pages/{id}.json`).
  Future<void> updateWikiPage({
    required SiteAccount account,
    required int id,
    String? title,
    String? body,
    String? parent,
    List<String>? otherNames,
    List<int>? featuredPosts,
    String? featuredPostsString,
    String? editReason,
    bool? isLocked,
    bool? isDeleted,
    CancelToken? cancelToken,
  }) async {
    final form = <String, dynamic>{};
    if (title != null) {
      final cleanTitle = _normalizeSlug(title);
      if (cleanTitle.isEmpty) {
        throw const ApiException('Wiki page title cannot be empty.');
      }
      form['wiki_page[title]'] = cleanTitle;
    }
    if (body != null) {
      form['wiki_page[body]'] = body;
    }
    if (parent != null) {
      form['wiki_page[parent]'] = _normalizeSlug(parent);
    }
    if (otherNames != null) {
      final cleaned = _cleanOtherNames(otherNames);
      form['wiki_page[other_names_string]'] = cleaned.join(' ');
    }
    final featuredStr = _resolveFeaturedPostsString(
      featuredPosts: featuredPosts,
      featuredPostsString: featuredPostsString,
    );
    if (featuredStr != null) {
      form['wiki_page[featured_posts_string]'] = featuredStr;
    }
    if (editReason != null && editReason.trim().isNotEmpty) {
      form['wiki_page[edit_reason]'] = editReason.trim();
    }
    if (isLocked != null) {
      form['wiki_page[is_locked]'] = isLocked.toString();
    }
    if (isDeleted != null) {
      form['wiki_page[is_deleted]'] = isDeleted.toString();
    }

    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/wiki_pages/$id.json',
      formData: form,
      authErrorMessage: 'Sign in to edit wiki pages.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently deletes a wiki page (Admin+, `DELETE /wiki_pages/{id}.json`).
  Future<void> deleteWikiPage({
    required SiteAccount account,
    required int id,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/wiki_pages/$id.json',
      authErrorMessage: 'Sign in as an Admin to delete wiki pages.',
      cancelToken: cancelToken,
    );
  }

  /// Fetches version history for a wiki page (`GET /wiki_page_versions.json`).
  Future<List<WikiVersionItem>> fetchWikiVersions({
    required SiteAccount account,
    int? wikiPageId,
    String? title,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'limit': limit.clamp(1, 320),
      'page': page.clamp(1, 750),
    };
    if (wikiPageId != null && wikiPageId > 0) {
      query['search[wiki_page_id]'] = wikiPageId;
    }
    final cleanTitle = title?.trim() ?? '';
    if (cleanTitle.isNotEmpty) {
      query['search[title]'] = _normalizeSlug(cleanTitle);
    }

    final data = await client.getEndpointJson(
      account: account,
      path: '/wiki_page_versions.json',
      queryParameters: query,
      cancelToken: cancelToken,
    );
    return _extractList(data)
        .whereType<Map>()
        .map((m) => WikiVersionItem.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  }

  /// Reverts a wiki page to [versionId] (`PUT /wiki_pages/{id}/revert.json`).
  Future<void> revertWikiPage({
    required SiteAccount account,
    required int id,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/wiki_pages/$id/revert.json',
      queryParameters: {'version_id': versionId},
      authErrorMessage: 'Sign in to revert wiki pages.',
      cancelToken: cancelToken,
    );
  }

  // -------------------------------------------------------------------------
  // Help Pages
  // -------------------------------------------------------------------------

  /// Lists all site help pages (`GET /help/list.json`).
  Future<List<HelpPageItem>> fetchHelpPages({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/help/list.json',
      cancelToken: cancelToken,
    );
    return _extractList(data)
        .whereType<Map>()
        .map((m) => HelpPageItem.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  }

  /// Fetches a single help page by numeric ID or slug (`GET /help/{idOrName}.json`).
  Future<HelpPageItem> fetchHelpPage({
    required SiteAccount account,
    required Object idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = _encodeIdOrSlug(idOrName);
    final data = await client.getEndpointJson(
      account: account,
      path: '/help/$encoded.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return HelpPageItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected help page response format.');
  }

  /// Creates a help page (Admin+, `POST /help.json`).
  Future<HelpPageItem> createHelpPage({
    required SiteAccount account,
    required String name,
    required String wikiPage,
    String? title,
    String? related,
    CancelToken? cancelToken,
  }) async {
    final form = <String, dynamic>{
      'help_page[name]': _normalizeSlug(name),
      'help_page[wiki_page]': _normalizeSlug(wikiPage),
    };
    if (title != null && title.trim().isNotEmpty) {
      form['help_page[title]'] = title.trim();
    }
    if (related != null && related.trim().isNotEmpty) {
      form['help_page[related]'] = related.trim();
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/help.json',
      formData: form,
      authErrorMessage: 'Sign in as an Admin to create help pages.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return HelpPageItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected create help page response format.');
  }

  /// Updates a help page (Admin+, `PATCH /help/{id}.json`).
  Future<void> updateHelpPage({
    required SiteAccount account,
    required int id,
    String? name,
    String? wikiPage,
    String? title,
    String? related,
    CancelToken? cancelToken,
  }) async {
    final form = <String, dynamic>{};
    if (name != null) form['help_page[name]'] = _normalizeSlug(name);
    if (wikiPage != null) {
      form['help_page[wiki_page]'] = _normalizeSlug(wikiPage);
    }
    if (title != null) form['help_page[title]'] = title.trim();
    if (related != null) form['help_page[related]'] = related.trim();
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/help/$id.json',
      formData: form,
      authErrorMessage: 'Sign in as an Admin to update help pages.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes a help page (Admin+, `DELETE /help/{id}.json`).
  Future<void> deleteHelpPage({
    required SiteAccount account,
    required int id,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/help/$id.json',
      authErrorMessage: 'Sign in as an Admin to delete help pages.',
      cancelToken: cancelToken,
    );
  }

  // -------------------------------------------------------------------------
  // Artists, Artist URLs & Artist Versions
  // -------------------------------------------------------------------------

  /// Fetches full artist details by numeric ID or artist tag name
  /// (`GET /artists/{idOrName}.json`).
  Future<ArtistDetailItem> fetchArtist({
    required SiteAccount account,
    required Object idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = _encodeIdOrSlug(idOrName);
    final data = await client.getEndpointJson(
      account: account,
      path: '/artists/$encoded.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ArtistDetailItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected artist response format.');
  }

  /// Fetches multiple artists by numeric IDs in one batch
  /// (`GET /artists.json?search[id]=...`).
  Future<List<ArtistDetailItem>> fetchArtistsByIds({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    final uniqueIds = <int>[];
    final seen = <int>{};
    for (final id in ids) {
      if (id > 0 && seen.add(id)) uniqueIds.add(id);
    }
    if (uniqueIds.isEmpty) return const [];

    final data = await client.getEndpointJson(
      account: account,
      path: '/artists.json',
      queryParameters: {
        'search[id]': uniqueIds.join(','),
        'limit': uniqueIds.length.clamp(1, 320),
      },
      cancelToken: cancelToken,
    );
    return _extractList(data)
        .whereType<Map>()
        .map((m) => ArtistDetailItem.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  }

  /// Creates a new artist entry (`POST /artists.json`).
  ///
  /// Enforces e621's 25-entry cap on [otherNames] and [urls].
  Future<ArtistDetailItem> createArtist({
    required SiteAccount account,
    required String name,
    List<String> otherNames = const [],
    List<String> urls = const [],
    String? notes,
    String? groupName,
    bool? isLocked,
    int? linkedUserId,
    CancelToken? cancelToken,
  }) async {
    final cleanName = _normalizeSlug(name);
    if (cleanName.isEmpty) {
      throw const ApiException('Artist name cannot be empty.');
    }
    final form = <String, dynamic>{
      'artist[name]': cleanName,
      'artist[other_names_string]': _cleanOtherNames(
        otherNames,
        maxCount: kArtistMaxListEntries,
      ).join(' '),
      'artist[url_string]': _cleanArtistUrls(urls).join('\n'),
    };
    if (notes != null) {
      form['artist[notes]'] = notes;
    }
    if (groupName != null) {
      form['artist[group_name]'] = _normalizeSlug(groupName);
    }
    if (isLocked != null) {
      form['artist[is_locked]'] = isLocked.toString();
    }
    if (linkedUserId != null) {
      form['artist[linked_user_id]'] = linkedUserId.toString();
    }

    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/artists.json',
      formData: form,
      authErrorMessage: 'Sign in to create artist entries.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ArtistDetailItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected create artist response format.');
  }

  /// Updates an existing artist entry (`PATCH /artists/{idOrName}.json`).
  Future<void> updateArtist({
    required SiteAccount account,
    required Object idOrName,
    String? name,
    List<String>? otherNames,
    List<String>? urls,
    String? notes,
    String? groupName,
    bool? isLocked,
    int? linkedUserId,
    bool clearLinkedUserId = false,
    CancelToken? cancelToken,
  }) async {
    final encoded = _encodeIdOrSlug(idOrName);
    final form = <String, dynamic>{};
    if (name != null) {
      final cleanName = _normalizeSlug(name);
      if (cleanName.isEmpty) {
        throw const ApiException('Artist name cannot be empty.');
      }
      form['artist[name]'] = cleanName;
    }
    if (otherNames != null) {
      form['artist[other_names_string]'] = _cleanOtherNames(
        otherNames,
        maxCount: kArtistMaxListEntries,
      ).join(' ');
    }
    if (urls != null) {
      form['artist[url_string]'] = _cleanArtistUrls(urls).join('\n');
    }
    if (notes != null) {
      form['artist[notes]'] = notes;
    }
    if (groupName != null) {
      form['artist[group_name]'] = _normalizeSlug(groupName);
    }
    if (isLocked != null) {
      form['artist[is_locked]'] = isLocked.toString();
    }
    if (clearLinkedUserId) {
      form['artist[linked_user_id]'] = '';
    } else if (linkedUserId != null) {
      form['artist[linked_user_id]'] = linkedUserId.toString();
    }

    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/artists/$encoded.json',
      formData: form,
      authErrorMessage: 'Sign in to edit artist entries.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes an artist entry (Admin+, `DELETE /artists/{idOrName}.json`).
  Future<void> deleteArtist({
    required SiteAccount account,
    required Object idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = _encodeIdOrSlug(idOrName);
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/artists/$encoded.json',
      authErrorMessage: 'Sign in as an Admin to delete artist entries.',
      cancelToken: cancelToken,
    );
  }

  /// Reverts an artist entry to [versionId] (`PUT /artists/{idOrName}/revert.json`).
  Future<void> revertArtist({
    required SiteAccount account,
    required Object idOrName,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    final encoded = _encodeIdOrSlug(idOrName);
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/artists/$encoded/revert.json',
      queryParameters: {'version_id': versionId},
      authErrorMessage: 'Sign in to revert artist entries.',
      cancelToken: cancelToken,
    );
  }

  /// Searches artist URL records (`GET /artist_urls.json`).
  ///
  /// Supports `search[normalized_url_matches]`, `search[url_matches]`, and
  /// `search[artist_name]`.
  Future<List<ArtistUrlEntry>> searchArtistUrls({
    required SiteAccount account,
    String? normalizedUrlMatches,
    String? urlMatches,
    String? artistName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'limit': limit.clamp(1, 320),
      'page': page.clamp(1, 750),
    };
    final cleanNormalized = normalizedUrlMatches?.trim() ?? '';
    if (cleanNormalized.isNotEmpty) {
      query['search[normalized_url_matches]'] = cleanNormalized;
    }
    final cleanUrl = urlMatches?.trim() ?? '';
    if (cleanUrl.isNotEmpty) {
      query['search[url_matches]'] = cleanUrl;
    }
    final cleanArtist = artistName?.trim() ?? '';
    if (cleanArtist.isNotEmpty) {
      query['search[artist_name]'] = _normalizeSlug(cleanArtist);
    }

    final data = await client.getEndpointJson(
      account: account,
      path: '/artist_urls.json',
      queryParameters: query,
      cancelToken: cancelToken,
    );
    return _extractList(data)
        .whereType<Map>()
        .map((m) => ArtistUrlEntry.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  }

  /// Fetches version history for an artist (`GET /artist_versions.json`).
  Future<List<ArtistVersionItem>> fetchArtistVersions({
    required SiteAccount account,
    required int artistId,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/artist_versions.json',
      queryParameters: {
        'search[artist_id]': artistId,
        'limit': limit.clamp(1, 320),
        'page': page.clamp(1, 750),
      },
      cancelToken: cancelToken,
    );
    return _extractList(data)
        .whereType<Map>()
        .map((m) => ArtistVersionItem.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  }

  // -------------------------------------------------------------------------
  // Formatting & Parsing Helpers
  // -------------------------------------------------------------------------

  static String _normalizeSlug(String raw) =>
      raw.trim().replaceAll(RegExp(r'\s+'), '_');

  static String _encodeIdOrSlug(Object idOrName) {
    if (idOrName is int) return '$idOrName';
    final raw = '$idOrName'.trim();
    if (RegExp(r'^\d+$').hasMatch(raw)) return raw;
    return Uri.encodeComponent(_normalizeSlug(raw));
  }

  static List<String> _cleanOtherNames(
    List<String> names, {
    int? maxCount,
  }) {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final raw in names) {
      var normalized = _normalizeSlug(raw);
      if (normalized.isEmpty) continue;
      if (normalized.length > kArtistMaxOtherNameLength) {
        normalized = normalized.substring(0, kArtistMaxOtherNameLength);
      }
      if (seen.add(normalized.toLowerCase())) {
        cleaned.add(normalized);
        if (maxCount != null && cleaned.length >= maxCount) break;
      }
    }
    return cleaned;
  }

  static List<String> _cleanArtistUrls(List<String> urls) {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final raw in urls) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.length > kArtistMaxUrlLength + 1) continue;
      if (seen.add(trimmed)) {
        cleaned.add(trimmed);
        if (cleaned.length >= kArtistMaxListEntries) break;
      }
    }
    return cleaned;
  }

  static String? _resolveFeaturedPostsString({
    List<int>? featuredPosts,
    String? featuredPostsString,
  }) {
    if (featuredPostsString != null) {
      final parsed = parseFeaturedPostIds(featuredPostsString);
      return parsed.join(' ');
    }
    if (featuredPosts != null) {
      final unique = <int>[];
      final seen = <int>{};
      for (final id in featuredPosts) {
        if (id > 0 && seen.add(id)) unique.add(id);
      }
      return unique.join(' ');
    }
    return null;
  }
}

/// Parses a user-entered string of featured post IDs (spaces, commas, `#123`,
/// or `post #123` tokens) into a deduplicated ordered list of positive IDs.
List<int> parseFeaturedPostIds(String raw) {
  final ids = <int>[];
  final seen = <int>{};
  for (final match in RegExp(r'\b(\d+)\b').allMatches(raw)) {
    final id = int.tryParse(match.group(1)!);
    if (id != null && id > 0 && seen.add(id)) {
      ids.add(id);
    }
  }
  return List.unmodifiable(ids);
}

List<dynamic> _extractList(dynamic data) {
  if (data is List) return data;
  if (data is Map) {
    for (final value in data.values) {
      if (value is List) return value;
    }
  }
  return const [];
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asStr(dynamic value) => value is String ? value : '';

String? _asOptStr(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _parseDate(dynamic value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}

List<String> _asStringList(dynamic value) {
  if (value is List) {
    return List.unmodifiable([
      for (final item in value)
        if ('$item'.trim().isNotEmpty) '$item'.trim(),
    ]);
  }
  if (value is String && value.trim().isNotEmpty) {
    return List.unmodifiable(
      value
          .trim()
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty),
    );
  }
  return const [];
}

List<int> _asIntList(dynamic value) {
  final result = <int>[];
  final seen = <int>{};
  if (value is List) {
    for (final item in value) {
      final id = _asInt(item);
      if (id != null && id > 0 && seen.add(id)) {
        result.add(id);
      }
    }
  } else if (value is String && value.trim().isNotEmpty) {
    return parseFeaturedPostIds(value);
  }
  return List.unmodifiable(result);
}
