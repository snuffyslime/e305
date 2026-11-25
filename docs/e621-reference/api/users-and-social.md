# e621 API Reference — Users, Auth, Comments, Forums & Social

> Source: `https://e621.wiki/openapi.yaml` (spec `81d8e3f`, `e621ng` commit `13366ed4d735ce5446c8d934fd00d0c5697591ec`) · Base URLs: `https://e621.net` / `https://e926.net`
> Shared conventions: `*` = required param/field · `limit` (`0..320`), `page` (`1..750`, `b<id>`, `a<id>`), `mode` (`basic`/`extended`/`thumbnail`), `v1` (deprecated). See [Schemas & Enums](schemas.md) and [API Guides](../guides.md).

**Groups:** [Users](#users) (17) · [Sessions](#sessions) (3) · [API Keys](#api-keys) (4) · [OpenID Connect](#openid-connect) (7) · [Saved Searches](#saved-searches) (7) · [User Feedbacks](#user-feedbacks) (7) · [User Name Change Requests](#user-name-change-requests) (4) · [User Alts](#user-alts) (1) · [User Cleanups](#user-cleanups) (5) · [Comments](#comments) (9) · [Comment Votes](#comment-votes) (5) · [Blips](#blips) (8) · [DMails](#dmails) (13) · [Forum Topics](#forum-topics) (10) · [Forum Posts](#forum-posts) (8) · [Forum Post Votes](#forum-post-votes) (3) · [Tickets](#tickets) (5) · [News Updates](#news-updates) (4) · [Mascots](#mascots) (4)

## Users

### `GET /users.json` — Users Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc,name,post_upload_count,note_count,post_update_count,…]), `search[name_matches]` (string), `search[about_me]` (string), `search[avatar_id]` (integer), `search[level]` (integer[0,10,20,30,40,50,…]), `search[min_level]` (integer[0,10,20,30,40,50,…]), `search[max_level]` (integer[0,10,20,30,40,50,…]), `search[can_upload_free]` (boolean), `search[can_karma_free]` (boolean), `search[can_approve_posts]` (boolean), `search[email_matches]` (string)
- **Responses:** `200`:[User|FullCurrentUser]

### `GET /users/me.json` — Get Current User
- **Notes:** This will return the default settings for anonymous users if no authentication is used. This most interesting part is probably the default blacklist, located in `blacklisted_tags`.
- **Responses:** `200`:FullCurrentUser

### `GET /users/avatar_menu.json` — Get Avatar Menu *(auth)*
- **Responses:** `200`:UserAvatarMenu · `403`:AccessDeniedResponse

### `GET /users/upload_tags.json` — Get Upload Tags *(auth)*
- **Notes:** Returns the current user's favorite tags and recently used tags, for use in the upload tag editor.
- **Responses:** `200`:{upload_tags,recent_tags} · `403`:AccessDeniedResponse

### `GET /users/custom_style.css` — Get Custom Style *(auth)*
- **Responses:** `200`:application/css · `406`(Not Logged In)

### `GET /users/{idOrName}.json` — Get User
- **Params:** `idOrName*` (integer|string)
- **Responses:** `200`:oneOf(FullUser,FullCurrentUser) · `404`:NotFoundResponse

### `PATCH /users/{idOrName}.json` — Update Current User *(auth)*
- **Params:** `idOrName*` (integer|string)
- **Body (form):** `user[comment_threshold]` (integer), `user[default_image_size]` (string[large,fit,fitv,original]), `user[favorite_tags]` (string), `user[blacklisted_tags]` (string), `user[time_zone]` (string), `user[per_page]` (integer), `user[custom_style]` (string), `user[description_collapsed_initially]` (boolean), `user[hide_comments]` (boolean), `user[receive_email_notifications]` (boolean), `user[enable_keyboard_navigation]` (boolean), `user[enable_privacy_mode]` (boolean), `user[disable_user_dmails]` (boolean), `user[blacklist_users]` (boolean), `user[show_post_statistics]` (boolean), `user[show_hidden_comments]` (boolean), `user[enable_autocomplete]` (boolean), `user[disable_cropped_thumbnails]` (boolean), `user[enable_safe_mode]` (boolean), `user[disable_responsive_mode]` (boolean), `user[dmail_filter_attributes][id]` (integer), `user[dmail_filter_attributes][words]` (string), `user[profile_about]` (string), `user[profile_artinfo]` (string), `user[avatar_id]` (integer), `user[enable_compact_uploader]` (boolean), `user[forum_notification_dot]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /users/{idOrName}/upload_limit.json` — Get User Upload Limit *(auth)*
- **Params:** `idOrName*` (integer|string)
- **Responses:** `200`:oneOf(FullUser,FullCurrentUser) · `403`:AccessDeniedResponse

### `POST /users/{idOrName}/flush_favorites.json` — Clear User Favorites *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /users/{idOrName}/fix_counts.json` — Staff Fix User Counts *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /users/{idOrName}/toggle_uploads` — Toggle User Uploads *(auth)*
- **Notes:** You must be Janitor+. This endpoint will return HTML when disabling uploads (due to a reason being required), this endpoint should only be used for reenabling. Use [Disable User Uploads](#post-usersidorname-disable_uploads--disable-user-uploads-auth) to disable uploads.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /users/{idOrName}/toggle_karma_free` — User Toggle Karma Free *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /users/{idOrName}/disable_uploads` — Disable User Uploads *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `idOrName*` (integer|string)
- **Body (form):** `staff_note[body]*` (string)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /users/{idOrName}/disable_karma_free` — User Disable Karma Free *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `idOrName*` (integer|string)
- **Body (form):** `staff_note[body]*` (string)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /user_reverts` — Revert User *(auth)*
- **Notes:** You must be Moderator+.
- **Body (form):** `user_id*` (integer)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /maintenance/user/count_fixes.json` — Fix User Counts *(auth)*
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse

### `PATCH /maintenance/user/avatar.json` — Update Avatar Crop *(auth)*
- **Body (form):** `avatar_crop_x*` (integer), `avatar_crop_y*` (integer), `avatar_crop_w*` (integer)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse

## Sessions

### `POST /session.json` — Login *(auth)*
- **Body (form):** `authenticity_token*` (string), `session[url]` (string), `session[name]*` (string), `session[password]*` (string), `session[remember]` (boolean)
- **Responses:** `200`:{url} · `401`:{error,code,url} · `403`:AccessDeniedResponse · `406`(Failure) · `429`:{error,code,url}

### `DELETE /session.json` — Logout *(auth)*
- **Body (form):** `authenticity_token*` (string)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `406`(Failure)

### `POST /session/verify_totp.json` — Verify TOTP *(auth)*
- **Body (form):** `authenticity_token*` (string), `totp[code]*` (string)
- **Responses:** `200`:{url} · `401`:{error,code} · `403`:AccessDeniedResponse · `429`:{error}

## API Keys

### `GET /api_keys.json` — API Keys Index *(auth)*
- **Notes:** Requires browser authentication (`POST /session.json`, username & password), as well as hourly password confirmations (reauthentication).
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id,id_asc,id_desc,name,name_asc,name_desc,…]), `search[name_matches]` (string), `search[is_expired]` (boolean)
- **Responses:** `200`:[APIKey] · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /api_keys.json` — Create API Key *(auth)*
- **Notes:** Requires browser authentication (`POST /session.json`, username & password), as well as hourly password confirmations (reauthentication).
- **Body (form):** `authenticity_token*` (string), `api_key[name]*` (string), `api_key[duration]` (integer|string[never,custom]), `api_key[expires_at]` (string)
- **Responses:** `201`:APIKey · `403`:AccessDeniedResponse · `422`:{errors}

### `DELETE /api_keys/{id}.json` — Delete API Key *(auth)*
- **Notes:** Requires browser authentication (`POST /session.json`, username & password), as well as hourly password confirmations (reauthentication).
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /api_keys/{id}/regenerate.json` — Regenerate API Key *(auth)*
- **Notes:** Requires browser authentication (`POST /session.json`, username & password), as well as hourly password confirmations (reauthentication).
- **Params:** `id*` (integer)
- **Body (form):** `authenticity_token*` (string)
- **Responses:** `201`:APIKey · `403`:AccessDeniedResponse · `422`:{errors}

## OpenID Connect

### `GET /.well-known/openid-configuration` — Get OpenID Connect Discovery Document
- **Notes:** Returns e621's [OpenID Connect discovery document](https://openid.net/specs/openid-connect-discovery-1_0.html), advertising its OAuth 2.0/OIDC endpoints and the capabilities it supports on them.
- **Responses:** `200`:OpenIDConfiguration

### `GET /oauth/discovery/keys` — Get OpenID Connect JSON Web Key Set
- **Notes:** Returns the [JSON Web Key Set](https://www.rfc-editor.org/rfc/rfc7517) used to verify the signature of issued ID tokens, as advertised by `jwks_uri` in the discovery document.
- **Responses:** `200`:JWKS

### `GET /oauth/userinfo` — Get OpenID Connect User Info *(auth)*
- **Notes:** Returns claims about the authenticated user, gated by the scopes granted to the access token. Also reachable via POST with an identical response.
- **Responses:** `200`:OAuthUserInfo · `401`:OAuthError

### `POST /oauth/token` — Create OAuth Token
- **Notes:** OAuth 2.0 token endpoint. Supports the `authorization_code` and `refresh_token` grant types. The client can authenticate with `client_id`/`client_secret` as form fields (below) or via HTTP Basic Auth instead.
- **Body (form):** `grant_type*` (string[authorization_code,refresh_token]), `code` (string), `redirect_uri` (string), `code_verifier` (string), `refresh_token` (string), `scope` (string), `client_id` (string), `client_secret` (string)
- **Responses:** `200`:OAuthToken · `400`:OAuthError · `401`:OAuthError

### `POST /oauth/revoke` — Revoke OAuth Token
- **Notes:** [RFC 7009](https://datatracker.ietf.org/doc/html/rfc7009) token revocation. Always responds with 200 and an empty body, even if the token was already invalid - the client can authenticate with `client_id`/`client_secret` as form fields (below) or via HTTP Basic Auth instead.
- **Body (form):** `token*` (string), `token_type_hint` (string[access_token,refresh_token]), `client_id` (string), `client_secret` (string)
- **Responses:** `200`:object · `403`:OAuthError

### `POST /oauth/introspect` — Introspect OAuth Token
- **Notes:** [RFC 7662](https://datatracker.ietf.org/doc/html/rfc7662) token introspection. The caller must authenticate as the token's OAuth client (`client_id`/`client_secret` as form fields below, or HTTP Basic Auth), or present the token itself as a Bearer token in the `Authorization` header.
- **Body (form):** `token*` (string), `token_type_hint` (string[access_token,refresh_token]), `client_id` (string), `client_secret` (string)
- **Responses:** `200`:OAuthIntrospection · `401`:OAuthError

### `GET /oauth/token/info` — Get OAuth Token Info *(auth)*
- **Notes:** Returns metadata about the access token used to authenticate the request.
- **Responses:** `200`:OAuthTokenInfo · `401`:OAuthError

## Saved Searches

### `GET /saved_searches.json` — List Saved Searches *(auth)*
- **Notes:** Lists the current user's saved searches. New post counts are refreshed when this is called.
- **Responses:** `200`:[SavedSearch] · `403`:AccessDeniedResponse

### `POST /saved_searches.json` — Create Saved Search *(auth)*
- **Notes:** Users can have up to 250 saved searches, and track up to 50 of them. Saved search queries cannot contain wildcard tags or `search:` metatags.
- **Body (form):** `saved_search[query]*` (string), `saved_search[name]` (string), `saved_search[is_tracked]` (boolean)
- **Responses:** `200`:SavedSearch · `403`:AccessDeniedResponse · `422`:MessageErrorResponse

### `GET /saved_searches/{id}.json` — Get Saved Search *(auth)*
- **Notes:** You must be the owner of the saved search. `new_count` is read from cache and may be stale.
- **Params:** `id*` (integer)
- **Responses:** `200`:SavedSearch · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /saved_searches/{id}.json` — Update Saved Search *(auth)*
- **Notes:** You must be the owner of the saved search. The subscription search cannot be updated.
- **Params:** `id*` (integer)
- **Body (form):** `saved_search[query]` (string), `saved_search[name]` (string), `saved_search[is_tracked]` (boolean)
- **Responses:** `200`:SavedSearch · `403`:MessageErrorResponse · `404`:NotFoundResponse · `422`:MessageErrorResponse

### `DELETE /saved_searches/{id}.json` — Delete Saved Search *(auth)*
- **Notes:** You must be the owner of the saved search.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /saved_searches/mark_all_seen.json` — Mark All Saved Searches Seen *(auth)*
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse

### `GET /saved_searches/badge.json` — Get Saved Search Badge *(auth)*
- **Notes:** Total new post count across the current user's tracked saved searches. Read from cache only.
- **Responses:** `200`:{count,fresh} · `403`:AccessDeniedResponse

## User Feedbacks

### `GET /user_feedbacks.json` — User Feedbacks Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[deleted]` (string[included,excluded,only]), `search[body_matches]` (string), `search[user_id]` (integer), `search[user_name]` (string), `search[creator_id]` (integer), `search[creator_name]` (string), `search[category]` (string[negative,neutral,positive])
- **Responses:** `200`:[UserFeedback]

### `POST /user_feedbacks.json` — Create User Feedback *(auth)*
- **Notes:** You must be Moderator+.
- **Body (form):** `user_feedback[user_id]` (integer), `user_feedback[user_name]` (string), `user_feedback[body]*` (string), `user_feedback[category]*` (string[negative,neutral,positive])
- **Responses:** `201`:UserFeedback · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /user_feedbacks/{id}.json` — Get User Feedback
- **Notes:** You must be Staff+ if the feedback is deleted.
- **Params:** `id*` (integer)
- **Responses:** `200`:UserFeedback · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /user_feedbacks/{id}.json` — Update User Feedback *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Body (form):** `user_feedback[body]` (string), `user_feedback[category]` (string[negative,neutral,positive])
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /user_feedbacks/{id}.json` — Destroy User Feedback *(auth)*
- **Notes:** You must be Admin+, or the creator and Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /user_feedbacks/{id}/delete.json` — Delete User Feedback *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /user_feedbacks/{id}/undelete.json` — Undelete User Feedback *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## User Name Change Requests

### `GET /user_name_change_requests.json` — User Name Change Requests Index *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[current_id]` (integer), `search[current_name]` (string), `search[original_name]` (string), `search[desired_name]` (string)
- **Responses:** `200`:[UserNameChangeRequest]

### `POST /user_name_change_requests.json` — Create User Name Change Request *(auth)*
- **Notes:** Requires browser authentication (`POST /session.json`, username & password), as well as hourly password confirmations (reauthentication).
- **Body (form):** `authenticity_token*` (string), `user_name_change_request[desired_name]*` (string), `user_name_change_request[change_reason]` (string)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /user_name_change_requests/{id}.json` — Get User Name Change Request *(auth)*
- **Notes:** You must be the creator of the request or Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `200`:UserNameChangeRequest · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `DELETE /user_name_change_requests/{id}.json` — Delete User Name Change Request *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse

## User Alts

### `GET /staff/user_alts.json` — Get User Alts *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `user_id*` (integer)
- **Responses:** `200`:[UserAlt] · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## User Cleanups

### `POST /staff/user_cleanups/{id}/clear_avatar.json` — Clear User Avatar *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/user_cleanups/{id}/clear_profile.json` — Clear User Profile *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/user_cleanups/{id}/hide_comments.json` — Hide User Comments *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/user_cleanups/{id}/hide_forum_posts.json` — Hide User Forum Posts *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/user_cleanups/{id}/hide_blips.json` — Hide User Blips *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Comments

### `GET /comments.json` — Comments Index
- **Notes:** For searching comments, `group_by=comment` must be set.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc,status,status_desc,updated_at_desc]), `group_by` (string[comment,post]), `search[body_matches]` (string), `search[post_id]` (string), `search[post_tags_match]` (string), `search[post_note_updater_name]` (string), `search[post_note_updater_id]` (integer), `search[creator_name]` (string), `search[creator_id]` (integer), `search[is_sticky]` (boolean), `search[is_hidden]` (boolean), `search[do_not_bump_post]` (boolean)
- **Responses:** `200`:[Comment]

### `POST /comments.json` — Create Comment *(auth)*
- **Body (form):** `comment[body]*` (string), `comment[post_id]*` (integer), `comment[do_not_bump_post]` (boolean), `comment[is_sticky]` (boolean), `comment[is_hidden]` (boolean)
- **Responses:** `201`:Comment · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /comments/{id}.json` — Get Comment
- **Notes:** If the comment is hidden, you must be the creator or Staff+ to see it.
- **Params:** `id*` (integer)
- **Responses:** `200`:Comment · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /comments/{id}.json` — Update Comment *(auth)*
- **Notes:** You must be the creator of the comment, or Admin+ to edit. Marked comments cannot be edited.
- **Params:** `id*` (integer)
- **Body (form):** `comment[body]` (string), `comment[is_sticky]` (boolean), `comment[is_hidden]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /comments/{id}.json` — Delete Comment *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /comments/{id}/hide.json` — Hide Comment *(auth)*
- **Notes:** You must be the creator or Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `201`:Comment · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /comments/{id}/unhide.json` — Unhide Comment *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `201`:Comment · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /comments/{id}/warning.json` — Mark Comment *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Body (form):** `record_type*` (string[warning,record,ban,unmark])
- **Responses:** `200`:DTextResponse · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /posts/{id}/comments.json` — Comments For Post
- **Params:** `id*` (integer)
- **Responses:** `200`:DTextResponse · `404`:NotFoundResponse

## Comment Votes

### `POST /comments/{id}/votes.json` — Create Comment Vote *(auth)*
- **Params:** `id*` (integer), `score*` (integer[1,-1]), `no_unvote` (boolean)
- **Responses:** `200`:{score,our_score} · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /comments/{id}/votes.json` — Delete Comment Vote *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /comment_votes.json` — Comment Votes Index *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,ip_addr]), `search[comment_id]` (integer), `search[user_name]` (string), `search[user_id]` (integer), `search[comment_creator_name]` (string), `search[comment_creator_id]` (integer), `search[user_ip_addr]` (string), `search[score]` (integer[1,-1]), `search[timeframe]` (integer), `search[duplicates_only]` (boolean)
- **Responses:** `200`:[CommentVote]

### `POST /comment_votes/lock.json` — Lock Comment Votes *(auth)*
- **Notes:** You must be Moderator+. Errors if ids is not provided.
- **Params:** `ids*` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /comment_votes/delete.json` — Delete Comment Votes *(auth)*
- **Notes:** You must be Admin+. Errors if ids is not provided.
- **Params:** `ids*` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse

## Blips

### `GET /blips.json` — Blips Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc,updated_at,updated_at_desc]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[body_matches]` (string), `search[response_to]` (integer)
- **Responses:** `200`:[Blip]

### `POST /blips.json` — Create Blip *(auth)*
- **Body (form):** `blip[body]*` (string), `blip[response_to]` (integer)
- **Responses:** `201`:Blip · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /blips/{id}.json` — Get Blip
- **Params:** `id*` (integer)
- **Responses:** `200`:Blip · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /blips/{id}.json` — Update Blip *(auth)*
- **Notes:** Unless Admin+, blips cannot be edited after 5 minutes. Marked blips cannot be edited.
- **Params:** `id*` (integer)
- **Body (form):** `blip[body]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /blips/{id}.json` — Destroy Blip *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /blips/{id}/delete.json` — Delete Blip *(auth)*
- **Notes:** Soft deletion. You must be the creator or Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /blips/{id}/undelete.json` — Undelete Blip *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /blips/{id}/warning.json` — Mark Blip *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Body (form):** `record_type*` (string[warning,record,ban,unmark])
- **Responses:** `200`:DTextResponse · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## DMails

### `GET /dmails.json` — DMails Index *(auth)*
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[title_matches]` (string), `search[message_matches]` (string), `search[to_name]` (string), `search[to_id]` (integer), `search[from_name]` (string), `search[from_id]` (integer), `search[is_read]` (boolean), `search[is_deleted]` (boolean), `search[read]` (boolean)
- **Responses:** `200`:[DMail]

### `GET /dmails/{id}.json` — Get DMail *(auth)*
- **Notes:** Fetching a dmail will not mark it as read. Unless the dmail is owned: - The current user must be staff and the dmail must be to or from the automod - The current user must be Moderator+ and a ticket must exist for the dmail - The current user must be Admin+ and the dmail must be to or from Admin+ - The current user must be Staff and have a share key for the dmail
- **Params:** `id*` (integer), `key` (string)
- **Responses:** `200`:DMail · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `DELETE /dmails/{id}.json` — Delete DMail *(auth)*
- **Notes:** Deleting simply hides your copy of the dmail.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /dmails/{id}/mark_as_read.json` — Mark DMail As Read *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /dmails/{id}/mark_as_unread.json` — Mark DMail As Unread *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /dmails/mark_all_as_read.json` — Mark All DMails As Read *(auth)*
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /maintenance/user/dmail_filter.json` — Update User Dmail Filter *(auth)*
- **Params:** `dmail_id*` (integer)
- **Body (form):** `dmail_filter[words]*` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse

### `GET /staff/users/{user_id}/dmails.json` — Audit User DMails *(auth)*
- **Notes:** Must have the bd auditor user flag.
- **Params:** `limit` (integer), `page` (string), `user_id*` (integer)
- **Responses:** `200`:[DMail] · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /staff/users/{user_id}/dmails/{id}.json` — Audit User DMail *(auth)*
- **Notes:** Must have the bd auditor user flag.
- **Params:** `user_id*` (integer), `id*` (integer)
- **Responses:** `200`:DMail · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /staff/automod_dmails.json` — Get Automod DMails *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[title_matches]` (string), `search[message_matches]` (string), `search[to_name]` (string), `search[to_id]` (integer), `search[from_name]` (string), `search[from_id]` (integer), `search[is_read]` (boolean), `search[is_deleted]` (boolean), `search[read]` (boolean)
- **Responses:** `200`:[DMail]

### `GET /staff/automod_dmails/{id}.json` — Get Automod DMail *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `200`:DMail · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /staff/automod_dmails/{id}/mark_as_read.json` — Mark Automod DMail As Read *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /staff/automod_dmails/{id}/mark_as_unread.json` — Mark Automod DMail As Unread *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Forum Topics

### `GET /forum_topics.json` — Forum Topics Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,sticky,sticky_updated,created_at,created_at_desc,…]), `search[title]` (string), `search[title_matches]` (string), `search[category_id]` (integer), `search[is_sticky]` (boolean), `search[is_locked]` (boolean), `search[is_hidden]` (boolean)
- **Responses:** `200`:[ForumTopic]

### `POST /forum_topics.json` — Create Forum Topic *(auth)*
- **Responses:** `201`:ForumTopic · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /forum_topics/{id}.json` — Get Forum Topic
- **Notes:** If the forum topic is hidden, you must be the creator or Moderator+ to see it.
- **Params:** `id*` (integer)
- **Responses:** `200`:ForumTopic · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /forum_topics/{id}.json` — Update Forum Topic *(auth)*
- **Params:** `id*` (integer)
- **Body (form):** `forum_topic[title]` (string), `forum_topic[category_id]` (integer), `forum_topic[is_sticky]` (boolean), `forum_topic[do_not_bump]` (boolean), `forum_topic[is_locked]` (boolean), `forum_topic[original_post_attributes][id]` (integer), `forum_topic[original_post_attributes][body]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /forum_topics/{id}.json` — Delete Forum Topic *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_topics/{id}/hide.json` — Hide Forum Topic *(auth)*
- **Notes:** You must be the creator or Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `201`:ForumTopic · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_topics/{id}/unhide.json` — Unhide Forum Topic *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `201`:ForumTopic · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_topics/{id}/subscribe.json` — Subscribe To Forum Topic *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `201`:ForumTopic · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_topics/{id}/unsubscribe.json` — Unsubscribe From Forum Topic *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `201`:ForumTopic · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_topics/mark_all_as_read.json` — Mark All Forum Topics As Read *(auth)*
- **Body (form):** `category_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse

## Forum Posts

### `GET /forum_posts.json` — Forum Posts Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[topic_id]` (integer), `search[topic_title_matches]` (string), `search[body_matches]` (string), `search[topic_category_id]` (integer), `search[is_hidden]` (boolean)
- **Responses:** `200`:[ForumPost]

### `POST /forum_posts.json` — Create Forum Post *(auth)*
- **Body (form):** `forum_post[body]*` (string), `forum_post[topic_id]*` (integer), `forum_post[do_not_bump_topic]` (boolean)
- **Responses:** `201`:ForumPost · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /forum_posts/{id}.json` — Get Forum Post
- **Notes:** If the forum post is hidden, you must be the creator or Moderator+ to see it.
- **Params:** `id*` (integer)
- **Responses:** `200`:ForumPost · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /forum_posts/{id}.json` — Update Forum Post *(auth)*
- **Notes:** You must be the creator of the forum post, or Admin+ to edit. Marked forum posts cannot be edited.
- **Params:** `id*` (integer)
- **Body (form):** `forum_post[body]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /forum_posts/{id}.json` — Delete Forum Post *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_posts/{id}/hide.json` — Hide Forum Post *(auth)*
- **Notes:** You must be the creator or Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `201`:ForumPost · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_posts/{id}/unhide.json` — Unhide Forum Post *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Responses:** `201`:ForumPost · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /forum_posts/{id}/warning.json` — Mark Forum Post *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Body (form):** `record_type*` (string[warning,record,ban,unmark])
- **Responses:** `200`:DTextResponse · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Forum Post Votes

### `GET /forum_posts/{id}/votes.json` — Forum Post Votes Index *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `200`:[ForumPostVote] · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /forum_posts/{id}/votes.json` — Create Forum Post Vote *(auth)*
- **Params:** `id*` (integer)
- **Body (form):** `forum_post_vote[score]*` (integer[2,1,0,-1])
- **Responses:** `200`:ForumPostVote · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /forum_posts/{id}/votes.json` — Delete Forum Post Vote *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

## Tickets

### `GET /tickets.json` — Tickets Index
- **Notes:** You must be Staff+ to see tickets you did not create.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[creator_name]` (string), `search[creator_id]` (integer), `search[claimant_name]` (string), `search[claimant_id]` (integer), `search[accused_name]` (string), `search[accused_id]` (integer), `search[disp_id]` (integer), `search[qtype]` (string[blip,comment,dmail,forum,pool,post,…]), `search[reason]` (string), `search[status]` (string[pending,partial,approved,pending_claimed,pending_unclaimed])
- **Responses:** `200`:[Ticket] · `403`:AccessDeniedResponse

### `GET /tickets/{id}.json` — Get Ticket *(auth)*
- **Notes:** You must be Staff+ to see tickets you did not create.
- **Params:** `id*` (integer)
- **Responses:** `200`:Ticket · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /tickets/{id}.json` — Update Ticket *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer)
- **Body (form):** `ticket[status]` (string[partial,approved]), `ticket[response]*` (string), `ticket[record_type]` (string[warning,record,ban,unmark]), `ticket[send_update_dmail]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /tickets/{id}/claim.json` — Claim Ticket *(auth)*
- **Notes:** You must be Moderator+. Errors are quietly swallowed and shown as notices in html.
- **Params:** `id*` (integer)
- **Responses:** `201`:Ticket · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /tickets/{id}/unclaim.json` — Unclaim Ticket *(auth)*
- **Notes:** You must be Moderator+. Errors are quietly swallowed and shown as notices in html.
- **Params:** `id*` (integer)
- **Responses:** `201`:Ticket · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## News Updates

### `GET /news_updates.json` — News Updates Index
- **Params:** `limit` (integer), `page` (string)
- **Responses:** `200`:[NewsUpdate]

### `POST /news_updates.json` — Create News Update *(auth)*
- **Notes:** You must be Admin+.
- **Body (form):** `news_update[message]*` (string)
- **Responses:** `201`:NewsUpdate · `403`:AccessDeniedResponse · `422`:{errors}

### `PATCH /news_updates/{id}.json` — Update News Update *(auth)*
- **Notes:** You must be Admin+
- **Params:** `id*` (integer)
- **Body (form):** `news_update[message]*` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /news_updates/{id}.json` — Delete News Update *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Mascots

### `GET /mascots.json` — Mascots Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer)
- **Responses:** `200`:[Mascot]

### `POST /mascots.json` — Create Mascot *(auth)*
- **Notes:** You must be Admin+.
- **Body (multipart):** `mascot[mascot_file]*` (string), `mascot[display_name]*` (string), `mascot[background_color]*` (string), `mascot[foreground_color]` (string), `mascot[is_layered]` (boolean), `mascot[artist_url]*` (string), `mascot[artist_name]*` (string), `mascot[available_on_string]` (string), `mascot[active]` (boolean)
- **Responses:** `201`:Mascot · `403`:AccessDeniedResponse · `422`:{errors}

### `PATCH /mascots/{id}.json` — Update Mascot *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Body (multipart):** `mascot[mascot_file]` (string), `mascot[display_name]` (string), `mascot[background_color]` (string), `mascot[foreground_color]` (string), `mascot[is_layered]` (boolean), `mascot[artist_url]` (string), `mascot[artist_name]` (string), `mascot[available_on_string]` (string), `mascot[active]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /mascots/{id}.json` — Delete Mascot *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse
