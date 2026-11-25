import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import 'site_listings_models.dart';

/// Typed native API methods for all 12 e621/e926 Site Map Listing sections,
/// delegating every request through [E621ApiClient] for consistent rate
/// limiting, authentication, User-Agent, and retry handling.
class SiteListingsApi {
  const SiteListingsApi(this.client);

  final E621ApiClient client;

  // --- 1. Saved Searches ---
  Future<List<SavedSearchItem>> fetchSavedSearches({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/saved_searches.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view your saved searches.',
      cancelToken: cancelToken,
    );
    return _parseList(data, SavedSearchItem.fromJson);
  }

  Future<SavedSearchItem> createSavedSearch({
    required SiteAccount account,
    required String query,
    String name = '',
    bool isTracked = false,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/saved_searches.json',
      formData: {
        'saved_search[query]': query.trim(),
        if (name.trim().isNotEmpty) 'saved_search[name]': name.trim(),
        'saved_search[is_tracked]': isTracked ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in to create saved searches.',
    );
    if (data is Map) {
      return SavedSearchItem.fromJson(Map<String, dynamic>.from(data));
    }
    return SavedSearchItem(id: 0, query: query.trim(), name: name.trim());
  }

  Future<void> deleteSavedSearch({
    required SiteAccount account,
    required int id,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/saved_searches/$id.json',
      authErrorMessage: 'Sign in to delete saved searches.',
    );
  }

  // --- 2. Post Events ---
  Future<List<PostEventItem>> fetchPostEvents({
    required SiteAccount account,
    int? postId,
    String? creatorName,
    String? action,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_events.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (postId != null && postId > 0) 'search[post_id]': postId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (action != null && action.trim().isNotEmpty)
          'search[action]': action.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['post_events'] is List) {
      return _parseList(data['post_events'], PostEventItem.fromJson);
    }
    return _parseList(data, PostEventItem.fromJson);
  }

  // --- 3. Artists ---
  Future<List<ArtistItem>> fetchArtists({
    required SiteAccount account,
    String? nameMatches,
    String order = 'updated_at',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/artists.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[any_name_matches]': nameMatches.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, ArtistItem.fromJson);
  }

  // --- 4. Tags ---
  Future<List<TagListingItem>> fetchTags({
    required SiteAccount account,
    String? nameMatches,
    int? category,
    String order = 'count',
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/tags.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        'search[hide_empty]': 'true',
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[name_matches]': nameMatches.trim(),
        'search[category]': ?category,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, TagListingItem.fromJson);
  }

  // --- 5. Notes ---
  Future<List<PostNoteItem>> fetchNotes({
    required SiteAccount account,
    String? bodyMatches,
    int? postId,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/notes.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (postId != null && postId > 0) 'search[post_id]': postId,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostNoteItem.fromJson);
  }

  // --- 6. Sets ---
  Future<List<PostSetItem>> fetchPostSets({
    required SiteAccount account,
    String? nameMatches,
    String order = 'updated_at',
    int page = 1,
    int limit = 30,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_sets.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[name]': nameMatches.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostSetItem.fromJson);
  }

  // --- 7. Comments ---
  Future<List<CommentItem>> fetchComments({
    required SiteAccount account,
    String? bodyMatches,
    int? postId,
    String? creatorName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/comments.json',
      queryParameters: {
        'group_by': 'comment',
        'page': page,
        'limit': limit,
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (postId != null && postId > 0) 'search[post_id]': postId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, CommentItem.fromJson);
  }

  // --- 8. Blips ---
  Future<List<BlipItem>> fetchBlips({
    required SiteAccount account,
    String? bodyMatches,
    String? creatorName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/blips.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, BlipItem.fromJson);
  }

  Future<BlipItem> createBlip({
    required SiteAccount account,
    required String body,
    int? responseTo,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/blips.json',
      formData: {
        'blip[body]': body.trim(),
        if (responseTo != null && responseTo > 0)
          'blip[response_to]': '$responseTo',
      },
      authErrorMessage: 'Sign in to post a blip.',
    );
    if (data is Map) {
      return BlipItem.fromJson(Map<String, dynamic>.from(data));
    }
    return BlipItem(id: 0, body: body.trim());
  }

  // --- 9. Users ---
  Future<List<UserListingItem>> fetchUsers({
    required SiteAccount account,
    String? nameMatches,
    String order = 'date',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/users.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[name_matches]': nameMatches.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, UserListingItem.fromJson);
  }

  // --- 10. Bans ---
  Future<List<BanItem>> fetchBans({
    required SiteAccount account,
    String? userName,
    String? reasonMatches,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/bans.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (reasonMatches != null && reasonMatches.trim().isNotEmpty)
          'search[reason_matches]': reasonMatches.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, BanItem.fromJson);
  }

  // --- 11. Wiki Pages ---
  Future<List<WikiArticle>> fetchWikiPages({
    required SiteAccount account,
    String? titleMatches,
    String? bodyMatches,
    String order = 'time',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/wiki_pages.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        if (titleMatches != null && titleMatches.trim().isNotEmpty)
          'search[title_matches]': titleMatches.trim(),
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, WikiArticle.fromJson);
  }

  Future<WikiArticle> fetchWikiPageByTitle({
    required SiteAccount account,
    required String titleOrId,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(titleOrId.trim().replaceAll(' ', '_'));
    final data = await client.getEndpointJson(
      account: account,
      path: '/wiki_pages/$encoded.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return WikiArticle.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Wiki page "$titleOrId" not found.', statusCode: 404);
  }

  // --- 12. DMails ---
  Future<List<DMailItem>> fetchDMails({
    required SiteAccount account,
    String? titleMatches,
    String? folder, // null = all, 'received', 'sent'
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final username = account.username?.trim();
    final data = await client.getEndpointJson(
      account: account,
      path: '/dmails.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view your DMails.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (titleMatches != null && titleMatches.trim().isNotEmpty)
          'search[title_matches]': titleMatches.trim(),
        if (folder == 'received' && username != null && username.isNotEmpty)
          'search[to_name]': username,
        if (folder == 'sent' && username != null && username.isNotEmpty)
          'search[from_name]': username,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, DMailItem.fromJson);
  }

  Future<void> markDMailRead({
    required SiteAccount account,
    required int id,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/dmails/$id/mark_as_read.json',
      authErrorMessage: 'Sign in to manage DMails.',
    );
  }

  Future<void> markAllDMailsRead({required SiteAccount account}) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/dmails/mark_all_as_read.json',
      authErrorMessage: 'Sign in to manage DMails.',
    );
  }

  Future<void> deleteDMail({
    required SiteAccount account,
    required int id,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/dmails/$id.json',
      authErrorMessage: 'Sign in to delete DMails.',
    );
  }

  static List<T> _parseList<T>(
    dynamic data,
    T Function(Map<String, dynamic>) parser,
  ) {
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map) parser(Map<String, dynamic>.from(item)),
    ];
  }
}
