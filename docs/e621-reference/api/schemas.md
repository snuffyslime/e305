# e621 API Reference — Schemas, Enums, Security & Shared Components

> Source: `https://e621.wiki/openapi.yaml` (spec `81d8e3f`, e621ng commit `13366ed4d735ce5446c8d934fd00d0c5697591ec`, behind master by 6) · Status: `https://status.e621.church` · MCP: `https://mcp.e621.wiki`
> Conventions: `*` = required property · `?` = nullable · `array<T>` = JSON array · See [README](../README.md) and [API Guides](../guides.md).

**Sections:** [Security Schemes](#security-schemes) (4) · [Shared Parameters](#shared-parameters) (9) · [Shared Responses](#shared-responses) (9) · [Enums](#enums) (37) · [Posts, Media, Notes, Pools & Sets](#posts-media-notes-pools--sets) (40) · [Tags, Artists, Wiki & DText](#tags-artists-wiki--dtext) (18) · [Users, Auth, Comments, Forums & Social](#users-auth-comments-forums--social) (29) · [Moderation, Trends, System & Staff](#moderation-trends-system--staff) (25) · [Common Error & Status Responses](#common-error--status-responses) (5)

## Security Schemes

| Scheme | Type | Details |
| --- | --- | --- |
| `basicAuth` | `http` | scheme: `basic` — Your username and API key. See [Authentication](https://e621.wiki/authentication/). |
| `browserAuth` | `apiKey` | in: `cookie` — name: `_danbooru_session` |
| `csrfToken` | `apiKey` | in: `query` — name: `authenticity_token` — Retrieved via scraping html for the `csrf-token` meta tag. |
| `openId` | `openIdConnect` | `https://e621.net/.well-known/openid-configuration` |

## Shared Parameters

| Component | Location | Param Name | Type | Notes |
| --- | --- | --- | --- | --- |
| `idQuery` | `query` | `search[id]` | string \| integer | Search for a specific id. Multiple can be separated by commas, up to 320. |
| `limitQuery` | `query` | `limit` | integer(0..320) | The maximum number of results to return. Between 0 and 320. See [Pagination](https://e621.wiki/pagination/). |
| `pageQuery` | `query` | `page` | string(/^([1-9]\d*\|[ab]\d+)$/) | A page number between 1 and 750, or `b<id>`/`a<id>` for the results before or after an id. See [Pagination](https://e621.wiki/pagination/). |
| `ipAddrQuery` | `query` | `search[ip_addr]` | string | Must be Admin+ to use. See [the PostgreSQL documentation](https://www.postgresql.org/docs/9.3/functions-net.html) for information on how this is parsed. Specifically, "is contained within or equals" (`<<=`). |
| `orderQuery` | `query` | `search[order]` | string(`id_asc`, `id_desc`) | The order of the results. |
| `v1Query` | `query` | `v1` | boolean | Use the legacy format. This format is deprecated and will be removed. See the `v1=true` responses, and [Post Files](https://e621.wiki/post-files/#formats). |
| `modeQuery` | `query` | `mode` | string(`basic`, `extended`, `thumbnail`) | Set which fields are returned. Ignored if `v1=true`. See [Post Files](https://e621.wiki/post-files/#formats). |
| `idPath` | `path` | `id*` | integer | The ID of the item. |
| `idOrNamePath` | `path` | `idOrName*` | integer \| string | An ID that can be either an integer or a name. |

## Shared Responses

| Response | Schema | Notes |
| --- | --- | --- |
| `NotFound` | `NotFoundResponse` | Not Found |
| `AccessDenied` | `AccessDeniedResponse` | Access Denied |
| `OAuthUnauthorized` | `OAuthError` | The access token is missing, expired, or revoked. |
| `ExpectedError` | { errors*: array<string> } | Invalid Input Data |
| `MessageSuccess` | `MessageSuccessResponse` | Success |
| `MessageError` | `MessageErrorResponse` | Error |
| `UserResponse` | `FullUser` \| `FullCurrentUser` | Success |
| `PostResponse` | `BasicPost` \| `ExtendedPost` \| `ThumbnailPost` \| { post*: `LegacyPost` } | Success Open the schema and find the schema for the mode being used. |
| `PostsResponse` | array<`BasicPost`> \| array<`ExtendedPost`> \| array<`ThumbnailPost`> \| { posts*: array<`LegacyPost`> } | Success Open the schema and find the schema for the mode being used. |

## Enums

| Enum | Type | Values |
| --- | --- | --- |
| `AppealStatus` | `string` | `pending`, `partial`, `approved`, `rejected` |
| `AppealType` | `string` | `flag` |
| `DBExportName` | `string` | `artists`, `bulk_update_requests`, `pools`, `post_replacements`, `posts`, `post_versions`, `tag_aliases`, `tag_implications`, `tags`, `wiki_pages` |
| `EditHistoryVersionableType` | `string` | `Blip`, `Comment`, `ForumPost` |
| `JWKSAlgorithm` | `string` | `RS256` |
| `ModActionAction` | `string` | `admin_user_delete`, `artist_delete`, `artist_page_rename`, `artist_page_lock`, `artist_page_unlock`, `artist_user_linked`, `artist_user_unlinked`, `avoid_posting_create`, `avoid_posting_update`, `avoid_posting_delete`, `avoid_posting_undelete`, `avoid_posting_destroy`, `staff_note_create`, `staff_note_update`, `staff_note_delete`, `staff_note_undelete`, `blip_destroy`, `blip_delete`, `blip_undelete`, `blip_update`, `comment_delete`, `comment_hide`, `comment_unhide`, `comment_update`, `forum_category_create`, `forum_category_delete`, `forum_category_update`, `forum_post_delete`, `forum_post_hide`, `forum_post_unhide`, `forum_post_update`, `forum_topic_delete`, `forum_topic_hide`, `forum_topic_unhide`, `forum_topic_lock`, `forum_topic_unlock`, `forum_topic_stick`, `forum_topic_unstick`, `forum_topic_update`, `help_create`, `help_delete`, `help_update`, `ip_ban_create`, `ip_ban_delete`, `search_trend_blacklist_create`, `search_trend_blacklist_update`, `search_trend_blacklist_delete`, `search_trend_blacklist_purge`, `mascot_create`, `mascot_update`, `mascot_delete`, `staff_file_create`, `staff_file_update`, `staff_file_delete`, `pool_delete`, `flag_reason_create`, `flag_reason_update`, `flag_reason_delete`, `report_reason_create`, `report_reason_delete`, `report_reason_update`, `set_update`, `set_delete`, `set_change_visibility`, `tag_destroy`, `tag_alias_create`, `tag_alias_update`, `tag_alias_undo`, `tag_implication_create`, `tag_implication_update`, `tag_implication_undo`, `ticket_claim`, `ticket_unclaim`, `ticket_update`, `appeal_claim`, `appeal_unclaim`, `appeal_update`, `upload_whitelist_create`, `upload_whitelist_update`, `upload_whitelist_delete`, `user_avatar_clear`, `user_profile_clear`, `user_comments_hide`, `user_forum_posts_hide`, `user_blips_delete`, `user_blacklist_changed`, `totp_reset`, `password_reset`, `user_text_change`, `user_custom_title_change`, `user_upload_limit_change`, `user_karma_change`, `user_karma_free_toggle`, `user_uploads_toggle`, `user_flags_change`, `user_level_change`, `user_name_change`, `user_delete`, `user_ban`, `user_ban_update`, `user_unban`, `user_feedback_create`, `user_feedback_update`, `user_feedback_delete`, `user_feedback_undelete`, `user_feedback_destroy`, `user_flush_favorites`, `wiki_page_rename`, `wiki_page_delete`, `wiki_page_lock`, `wiki_page_unlock`, `mass_update`, `nuke_tag`, `takedown_delete`, `takedown_process`, `post_version_hide`, `post_version_unhide`, `created_positive_record`, `created_neutral_record`, `created_negative_record`, `created_flag_reason`, `edited_flag_reason`, `deleted_flag_reason`, `post_move_favorites`, `post_delete`, `post_undelete`, `post_destroy`, `post_rating_lock`, `post_unapprove`, `post_replacement_accept`, `post_replacement_reject`, `post_replacement_delete` |
| `OAuthClaim` | `string` | `iss`, `sub`, `aud`, `exp`, `iat`, `preferred_username`, `name`, `picture`, `updated_at`, `e621_level`, `e621_level_string`, `e621_avatar_id`, `e621_permissions`, `email`, `email_verified` |
| `OAuthClaimType` | `string` | `normal` |
| `OAuthCodeChallengeMethod` | `string` | `S256` |
| `OAuthGrantType` | `string` | `authorization_code`, `refresh_token` |
| `OAuthIDTokenSigningAlgValue` | `string` | `RS256` |
| `OAuthPermission` | `string` | `can_approve_posts`, `can_upload_free`, `is_bd_staff`, `is_bd_auditor`, `can_view_staff_notes`, `can_handle_takedowns`, `can_edit_avoid_posting_entries`, `is_blocked`, `is_member`, `is_privileged`, `is_former_staff`, `is_staff`, `is_janitor`, `is_moderator`, `is_admin` |
| `OAuthResponseMode` | `string` | `query`, `fragment`, `form_post` |
| `OAuthResponseType` | `string` | `code` |
| `OAuthScope` | `string` | `openid`, `profile`, `email`, `full` |
| `OAuthSubjectType` | `string` | `public` |
| `OAuthTokenEndpointAuthMethod` | `string` | `client_secret_basic`, `client_secret_post` |
| `PoolCategory` | `string` | `collection`, `series` |
| `PostEventAction` | `string` | `deleted`, `undeleted`, `approved`, `unapproved`, `flag_created`, `flag_removed`, `favorites_moved`, `favorites_received`, `rating_locked`, `rating_unlocked`, `status_locked`, `status_unlocked`, `note_locked`, `note_unlocked`, `comment_locked`, `comment_unlocked`, `replacement_accepted`, `replacement_rejected`, `replacement_promoted`, `replacement_deleted`, `expunged`, `changed_bg_color`, `replacement_penalty_changed`, `owner_changed`, `replacement_moved` |
| `PostReplacementStatus` | `string` | `promoted`, `approved`, `rejected`, `pending`, `original` |
| `Rating` | `string` | `s`, `q`, `e` |
| `StaffWikiRefRelatedType` | `string` | `User`, `Artist`, `StaffWiki` |
| `TagCategory` | `integer` | `0`, `1`, `2`, `3`, `4`, `5`, `6`, `7`, `8` |
| `TagCategoryNames` | `string` | `general`, `artist`, `contributor`, `copyright`, `character`, `species`, `invalid`, `meta`, `lore` |
| `TagRequestStatus` | `string` | `active`, `deleted`, `processing`, `queued`, `retired`, `pending` \| `/^error: .*$/` |
| `TicketStatus` | `string` | `pending`, `partial`, `approved` |
| `TicketType` | `string` | `blip`, `comment`, `dmail`, `forum`, `pool`, `post`, `set`, `user`, `wiki`, `replacement` |
| `UpDownMehFlipVote` | `integer` | `2`, `1`, `0`, `-1` |
| `UpDownMehVote` | `integer` | `1`, `0`, `-1` |
| `UpDownVote` | `integer` | `1`, `-1` |
| `UploadKarmaEventReason` | `string` | `approved`, `unapproved`, `deleted`, `undeleted`, `replacement_penalty`, `replacement_penalty_reversed`, `replacement_transfer`, `owner_change`, `staff_override`, `queue_bypass` |
| `UploadStatus` | `string` | `completed`, `failed`, `processing`, `queued`, `pending` \| `/^duplicate: \d+$/` |
| `UserFeedbackCategory` | `string` | `negative`, `neutral`, `positive` |
| `UserLevel` | `integer` | `0`, `10`, `20`, `30`, `40`, `50`, `60`, `70`, `80` |
| `UserLevelName` | `string` | `Anonymous`, `Blocked`, `Member`, `Privileged`, `Former Staff`, `Staff`, `Janitor`, `Moderator`, `Admin` |
| `WarningRecordType` | `string` | `warning`, `record`, `ban`, `unmark` |
| `WarningType` | `string` | `warning`, `record`, `ban` |

## Posts, Media, Notes, Pools & Sets

### `Post`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `change_seq*` | integer |  |
| `files*` | `PostFiles` |  |
| `uploader_id*` | integer |  |
| `uploader_name*` | string |  |
| `approver_id*` | integer? |  |
| `stats*` | `PostStats` |  |
| `flags*` | `PostFlags` |  |
| `has*` | `PostHas` |  |
| `relationships*` | `PostRelationships` |  |
| `pools*` | array<integer> |  |
| `rating*` | `Rating` |  |
| `locked_tags*` | array<string> |  |
| `sources*` | array<string> |  |
| `description*` | string |  |

### `BasicPost`
- **Extends:** `Post`

| Field | Type | Notes |
| --- | --- | --- |
| `tags*` | array<string> |  |

### `ExtendedPost`
- **Extends:** `Post`

| Field | Type | Notes |
| --- | --- | --- |
| `tags*` | { general*: array<string>; artist*: array<string>; contributor*: array<string>; copyright*: array<string>; character*: array<string>; species*: array<string>; invalid*: array<string>; meta*: array<string>; lore*: array<string> } |  |

### `ThumbnailPost`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `md5*` | string |  |
| `file_ext*` | string |  |
| `width*` | integer |  |
| `height*` | integer |  |
| `size*` | integer(int64) |  |
| `duration*` | number? |  |
| `preview_url*` | string(uri)? |  |
| `preview_webp*` | string(uri)? |  |
| `sample_url*` | string(uri)? |  |
| `file_url*` | string(uri)? |  |
| `preview_width*` | integer |  |
| `preview_height*` | integer |  |
| `uploader_id*` | integer |  |
| `uploader*` | string |  |
| `score*` | integer |  |
| `fav_count*` | integer |  |
| `is_favorited*` | boolean |  |
| `vote*` | `UpDownMehVote` |  |
| `comment_count*` | integer |  |
| `flags*` | string | space separated list of flags: - pending - flagged - deleted |
| `pools*` | string | space separated list of ids |
| `rating*` | `Rating` |  |
| `tags*` | string |  |

### `LegacyPost`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `file*` | { width*: integer; height*: integer; ext*: string; size*: integer(int64); md5*: string; url*: string? } |  |
| `preview*` | { width*: integer; height*: integer; url*: string?; alt: string? } |  |
| `sample*` | { has*: boolean; height*: integer?; width*: integer?; url*: string?; alt: string?; alternates*: {has, original, variants, samples} } |  |
| `score*` | { up*: integer; down*: integer; total*: integer } |  |
| `tags*` | { general*: array<string>; artist*: array<string>; copyright*: array<string>; character*: array<string>; species*: array<string>; invalid*: array<string>; meta*: array<string>; lore*: array<string>; contributor*: array<string> } |  |
| `locked_tags*` | array<string>? |  |
| `change_seq*` | integer |  |
| `flags*` | { pending*: boolean; flagged*: boolean; note_locked*: boolean; status_locked*: boolean; rating_locked*: boolean; deleted*: boolean } |  |
| `rating*` | `Rating` |  |
| `fav_count*` | integer |  |
| `sources*` | array<string> |  |
| `pools*` | array<integer> |  |
| `relationships*` | { parent_id*: integer?; has_children*: boolean; has_active_children*: boolean; children*: array<integer> } |  |
| `approver_id*` | integer? |  |
| `uploader_id*` | integer |  |
| `description*` | string |  |
| `comment_count*` | integer |  |
| `is_favorited*` | boolean |  |
| `has_notes*` | boolean |  |
| `duration*` | number(float)? |  |
| `uploader_name*` | string |  |
| `vote*` | `UpDownMehVote` |  |

### `RawPost`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `up_score*` | integer |  |
| `down_score*` | integer |  |
| `score*` | integer |  |
| `source*` | string |  |
| `md5*` | string |  |
| `rating*` | `Rating` |  |
| `is_note_locked*` | boolean |  |
| `is_rating_locked*` | boolean |  |
| `is_status_locked*` | boolean |  |
| `is_pending*` | boolean |  |
| `is_flagged*` | boolean |  |
| `is_deleted*` | boolean |  |
| `uploader_id*` | integer |  |
| `approver_id*` | integer |  |
| `last_noted_at*` | string(date-time)? |  |
| `last_comment_bumped_at*` | string(date-time)? |  |
| `fav_count*` | integer |  |
| `tag_string*` | string |  |
| `tag_count*` | integer |  |
| `tag_count_general*` | integer |  |
| `tag_count_artist*` | integer |  |
| `tag_count_character*` | integer |  |
| `tag_count_copyright*` | integer |  |
| `file_ext*` | string |  |
| `file_size*` | integer(int64) |  |
| `image_width*` | integer |  |
| `image_height*` | integer |  |
| `parent_id*` | integer? |  |
| `has_children*` | boolean |  |
| `last_commented_at*` | string(date-time)? |  |
| `has_active_children*` | boolean |  |
| `bit_flags*` | integer |  |
| `tag_count_meta*` | integer |  |
| `locked_tags*` | string? |  |
| `tag_count_species*` | integer |  |
| `tag_count_invalid*` | integer |  |
| `description*` | string |  |
| `comment_count*` | integer |  |
| `change_seq*` | integer |  |
| `tag_count_lore*` | integer |  |
| `bg_color*` | string? |  |
| `generated_samples*` | array<string(`720p`, `480p`, `original`)>? |  |
| `duration*` | string? |  |
| `is_comment_disabled*` | boolean |  |
| `is_comment_locked*` | boolean |  |
| `has_large*` | boolean |  |
| `has_visible_children*` | boolean |  |
| `children_ids*` | string? |  |
| `pool_ids*` | array<integer> |  |
| `is_favorited*` | boolean |  |
| `file_url` | string |  |
| `large_file_url` | string |  |
| `preview_file_url` | string |  |

### `DeferredPost`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `flags*` | string |  |
| `tags*` | string |  |
| `rating*` | `Rating` |  |
| `file_ext*` | string |  |
| `width*` | integer |  |
| `height*` | integer |  |
| `size*` | integer(int64) |  |
| `created_at*` | string(date-time) |  |
| `uploader*` | string |  |
| `uploader_id*` | integer |  |
| `score*` | integer |  |
| `fav_count*` | integer |  |
| `is_favorited*` | boolean |  |
| `pools*` | array<integer> |  |
| `md5*` | string |  |
| `preview_url*` | string? |  |
| `large_url*` | string? |  |
| `file_url*` | string? |  |
| `preview_width*` | integer |  |
| `preview_height*` | integer |  |

### `PostFiles`

| Field | Type | Notes |
| --- | --- | --- |
| `meta*` | `PostFilesMeta` |  |
| `original*` | `PostFilesOriginal` |  |
| `preview*` | `PostFilesPreview` |  |
| `sample*` | `PostFilesSample` |  |
| `video` | { has*: boolean; original*: `PostSampleAlternate`; variants*: {webm, mp4}; samples*: {480p, 720p} } |  |

### `PostFilesMeta`

| Field | Type | Notes |
| --- | --- | --- |
| `md5*` | string |  |
| `ext*` | string |  |
| `size*` | integer(int64) |  |
| `duration*` | number(float)? |  |
| `has_sample*` | boolean |  |

### `PostFilesOriginal`

| Field | Type | Notes |
| --- | --- | --- |
| `width*` | integer |  |
| `height*` | integer |  |
| `url*` | string(uri)? |  |

### `PostFilesPreview`

| Field | Type | Notes |
| --- | --- | --- |
| `width*` | integer |  |
| `height*` | integer |  |
| `jpg*` | string(uri)? |  |
| `webp*` | string(uri)? |  |

### `PostFilesSample`

| Field | Type | Notes |
| --- | --- | --- |
| `width*` | integer |  |
| `height*` | integer |  |
| `jpg*` | string(uri)? |  |
| `webp*` | string(uri)? |  |

### `PostSampleAlternate`

| Field | Type | Notes |
| --- | --- | --- |
| `fps*` | number(float) |  |
| `codec*` | string? |  |
| `size*` | integer(int64) |  |
| `width*` | integer |  |
| `height*` | integer |  |
| `url*` | string(uri)? |  |

### `PostStats`

| Field | Type | Notes |
| --- | --- | --- |
| `score*` | `PostStatsScore` |  |
| `fav_count*` | integer |  |
| `is_favorited*` | boolean |  |
| `vote*` | `UpDownMehVote` |  |
| `comment_count*` | integer |  |
| `hotness*` | number(float) |  |

### `PostStatsScore`

| Field | Type | Notes |
| --- | --- | --- |
| `up*` | integer |  |
| `down*` | integer |  |
| `total*` | integer |  |

### `PostFlags`

| Field | Type | Notes |
| --- | --- | --- |
| `pending*` | boolean |  |
| `flagged*` | boolean |  |
| `note_locked*` | boolean |  |
| `status_locked*` | boolean |  |
| `rating_locked*` | boolean |  |
| `deleted*` | boolean |  |

### `PostHas`

| Field | Type | Notes |
| --- | --- | --- |
| `parent*` | boolean |  |
| `children*` | boolean |  |
| `active_children*` | boolean |  |
| `notes*` | boolean |  |
| `sample*` | boolean |  |

### `PostRelationships`

| Field | Type | Notes |
| --- | --- | --- |
| `parent_id*` | integer? |  |
| `children*` | array<integer> |  |

### `PostApproval`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `user_id*` | integer |  |
| `post_id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `PostDisapproval`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `user_id*` | integer |  |
| `post_id*` | integer |  |
| `reason*` | string(`borderline_quality`, `borderline_relevancy`, `other`) |  |
| `message*` | string? |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `PostEvent`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer? |  |
| `post_id*` | integer |  |
| `action*` | `PostEventAction` |  |
| `created_at*` | string(date-time) |  |

### `PostFlag`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `post_id*` | integer |  |
| `reason*` | string |  |
| `creator_id` | integer? | Only visible to creator and Janitor+ |
| `is_resolved*` | boolean |  |
| `updated_at*` | string(date-time) |  |
| `is_deletion*` | boolean |  |
| `type*` | string(`flag`, `deletion`) |  |
| `note` | string? | Only visible to creator and Janitor+ |

### `PostReplacement`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `post_id*` | integer |  |
| `creator_id*` | integer |  |
| `approver_id*` | integer? |  |
| `file_ext*` | string |  |
| `file_size*` | integer(int64) |  |
| `image_height*` | integer |  |
| `image_width*` | integer |  |
| `md5*` | string |  |
| `source*` | string |  |
| `file_name*` | string |  |
| `status*` | `PostReplacementStatus` |  |
| `reason*` | string |  |
| `sequence_number*` | integer |  |

### `PostVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `post_id*` | integer |  |
| `tags*` | string |  |
| `updater_id*` | integer |  |
| `updated_at*` | string(date-time) |  |
| `rating*` | `Rating` |  |
| `parent_id*` | integer? |  |
| `source*` | string |  |
| `description*` | string |  |
| `reason*` | string? |  |
| `locked_tags*` | string? |  |
| `added_tags*` | array<string> |  |
| `removed_tags*` | array<string> |  |
| `original_tags*` | array<string> | The tag changes as the user submitted them, before aliases, implications, and automatic tags. Removed tags are prefixed with `-`. May include metatags such as `rating:`, `pool:`, `parent:`, and `source:`. |
| `added_locked_tags*` | array<string> |  |
| `removed_locked_tags*` | array<string> |  |
| `rating_changed*` | boolean |  |
| `parent_changed*` | boolean |  |
| `source_changed*` | boolean |  |
| `description_changed*` | boolean |  |
| `version*` | integer |  |
| `obsolete_added_tags*` | string |  |
| `obsolete_removed_tags*` | string |  |
| `unchanged_tags*` | string |  |
| `updater_name*` | string |  |
| `is_hidden*` | boolean |  |

### `PostVote`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `post_id*` | integer |  |
| `user_id*` | integer |  |
| `score*` | `UpDownVote` |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `Appeal`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id` | integer |  |
| `disp_id*` | string |  |
| `qtype*` | `AppealType` |  |
| `status*` | `AppealStatus` |  |
| `reason` | string |  |
| `response` | string |  |
| `claimant_id` | integer? |  |
| `handler_id*` | integer? |  |
| `accused_id` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `RecommendedPosts`

| Field | Type | Notes |
| --- | --- | --- |
| `post_id*` | integer |  |
| `model_version*` | string |  |
| `results*` | array<`PostRecommendation`> |  |

### `PostRecommendation`

| Field | Type | Notes |
| --- | --- | --- |
| `post_id*` | integer |  |
| `score*` | number(float) |  |
| `explanation*` | string? |  |

### `PostData`

| Field | Type | Notes |
| --- | --- | --- |
| `post_data*` | array<`ThumbnailPost`> |  |

### `Upload`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `source*` | string |  |
| `rating*` | `Rating` |  |
| `uploader_id*` | integer |  |
| `tag_string*` | string |  |
| `status*` | `UploadStatus` |  |
| `backtrace` | string? | Only visible to Staff+. |
| `post_id*` | integer? |  |
| `md5_confirmation` | string? | Only visible to Staff+. *(deprecated)* |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `parent_id*` | integer? |  |
| `md5*` | string? |  |
| `file_ext*` | string? |  |
| `file_size*` | integer? |  |
| `image_width*` | integer? |  |
| `image_height*` | integer? |  |
| `description*` | string |  |
| `processing_step*` | string(`integrity`, `thumbnail`, `sound`, `post`, `None`)? | The step currently being processed. |
| `error_message*` | string? |  |
| `warning_messages*` | array<string> |  |
| `is_animated*` | boolean |  |
| `duration*` | string? |  |
| `has_sound*` | boolean |  |
| `locked_tags*` | string? |  |
| `locked_rating*` | boolean |  |
| `as_pending*` | boolean |  |
| `submitted_tag_string*` | string? |  |
| `processing_started_at*` | string(date-time)? |  |
| `processed_at*` | string(date-time)? |  |
| `requeued_at*` | string(date-time)? |  |
| `uploader_name*` | string |  |
| `duplicate_post_id*` | integer? |  |

### `UploadKarmaEvent`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `user_id*` | integer |  |
| `creator_id*` | integer |  |
| `post_id*` | integer? |  |
| `reason*` | `UploadKarmaEventReason` |  |
| `delta*` | integer |  |
| `balance*` | integer |  |
| `extra_data*` | map<string, any> |  |
| `created_at*` | string(date-time) |  |

### `UploadWhitelist`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `pattern*` | string |  |
| `note*` | string |  |
| `hidden*` | boolean |  |
| `allowed*` | boolean |  |
| `reason*` | string |  |
| `domain*` | string |  |
| `path*` | string |  |

### `IQDBResponseV2`

| Field | Type | Notes |
| --- | --- | --- |
| `hash*` | string |  |
| `post_id*` | integer |  |
| `score*` | number(float, 0..100) |  |
| `post*` | `BasicPost` |  |

### `IQDBResponse`

| Field | Type | Notes |
| --- | --- | --- |
| `hash*` | string |  |
| `post_id*` | integer |  |
| `score*` | number(float, 0..100) |  |
| `post*` | { posts*: `IQDBPost` } |  |

### `IQDBPost`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `up_score*` | integer |  |
| `down_score*` | integer |  |
| `score*` | integer |  |
| `source*` | string |  |
| `md5*` | string |  |
| `rating*` | `Rating` |  |
| `is_note_locked*` | boolean |  |
| `is_rating_locked*` | boolean |  |
| `is_status_locked*` | boolean |  |
| `is_pending*` | boolean |  |
| `is_flagged*` | boolean |  |
| `is_deleted*` | boolean |  |
| `uploader_id*` | integer |  |
| `approver_id*` | integer |  |
| `last_noted_at*` | string(date-time)? |  |
| `last_comment_bumped_at*` | string(date-time)? |  |
| `fav_count*` | integer |  |
| `tag_string*` | string |  |
| `tag_count*` | integer |  |
| `tag_count_general*` | integer |  |
| `tag_count_artist*` | integer |  |
| `tag_count_character*` | integer |  |
| `tag_count_copyright*` | integer |  |
| `file_ext*` | string |  |
| `file_size*` | integer(int64) |  |
| `image_width*` | integer |  |
| `image_height*` | integer |  |
| `parent_id*` | integer? |  |
| `has_children*` | boolean |  |
| `last_commented_at*` | string(date-time)? |  |
| `has_active_children*` | boolean |  |
| `bit_flags*` | integer |  |
| `tag_count_meta*` | integer |  |
| `locked_tags*` | string? |  |
| `tag_count_species*` | integer |  |
| `tag_count_invalid*` | integer |  |
| `description*` | string |  |
| `comment_count*` | integer |  |
| `change_seq*` | integer |  |
| `tag_count_lore*` | integer |  |
| `bg_color*` | string? |  |
| `generated_samples*` | array<string(`720p`, `480p`, `original`)>? |  |
| `duration*` | string? |  |
| `is_comment_disabled*` | boolean |  |
| `is_comment_locked*` | boolean |  |
| `has_large*` | boolean |  |
| `has_visible_children*` | boolean |  |
| `children_ids*` | string? |  |
| `pool_ids*` | array<integer> |  |
| `is_favorited*` | boolean |  |
| `file_url` | string |  |
| `large_file_url` | string |  |
| `preview_file_url` | string |  |

### `Note`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `creator_id*` | integer |  |
| `x*` | integer |  |
| `y*` | integer |  |
| `width*` | integer |  |
| `height*` | integer |  |
| `version*` | integer |  |
| `is_active*` | boolean |  |
| `post_id*` | integer |  |
| `body*` | string |  |
| `creator_name*` | string |  |

### `NoteVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `x*` | integer |  |
| `y*` | integer |  |
| `width*` | integer |  |
| `height*` | integer |  |
| `body*` | string |  |
| `version*` | integer |  |
| `is_active*` | boolean |  |
| `note_id*` | integer |  |
| `post_id*` | integer |  |
| `updater_id*` | integer |  |

### `Pool`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `name*` | string |  |
| `updated_at*` | string(date-time) |  |
| `creator_id*` | integer |  |
| `description*` | string |  |
| `is_active*` | boolean |  |
| `category*` | `PoolCategory` |  |
| `post_ids*` | array<integer> |  |
| `created_at*` | string(date-time) |  |
| `creator_name*` | string |  |
| `post_count*` | integer |  |

### `PoolVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `pool_id*` | integer |  |
| `post_ids*` | array<integer> |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `updater_id*` | integer |  |
| `name*` | string |  |
| `name_changed*` | boolean |  |
| `description*` | string |  |
| `description_changed*` | boolean |  |
| `is_active*` | boolean |  |
| `is_locked*` | boolean |  |
| `category*` | `PoolCategory` |  |
| `version*` | integer |  |
| `added_post_ids*` | array<integer> |  |
| `removed_post_ids*` | array<integer> |  |

### `PostSet`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `creator_id*` | integer |  |
| `is_public*` | boolean |  |
| `name*` | string |  |
| `shortname*` | string |  |
| `description*` | string |  |
| `post_count*` | integer |  |
| `transfer_on_delete*` | boolean |  |
| `post_ids*` | array<integer> |  |

## Tags, Artists, Wiki & DText

### `Tag`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `name*` | string |  |
| `post_count*` | integer |  |
| `related_tags*` | string |  |
| `related_tags_updated_at*` | string(date-time)? |  |
| `category*` | `TagCategory` |  |
| `is_locked*` | boolean |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `TagPreview`

| Field | Type | Notes |
| --- | --- | --- |
| `id` | integer |  |
| `name*` | string |  |
| `resolved` | string |  |
| `category` | `TagCategory` |  |
| `post_count` | integer |  |
| `alias` | string |  |
| `implies` | array<string> |  |

### `TagCorrection`

| Field | Type | Notes |
| --- | --- | --- |
| `post_count*` | integer |  |
| `real_post_count*` | integer |  |
| `category*` | `TagCategory` |  |
| `category_cache*` | `TagCategory` |  |
| `tag*` | `Tag` |  |

### `TagAlias`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `antecedent_name*` | string |  |
| `reason*` | string |  |
| `creator_id*` | integer |  |
| `created_at*` | string(date-time)? |  |
| `forum_post_id*` | integer? |  |
| `updated_at*` | string(date-time)? |  |
| `forum_topic_id*` | integer? |  |
| `consequent_name*` | string |  |
| `status*` | `TagRequestStatus` |  |
| `post_count*` | integer |  |
| `approver_id*` | integer? |  |

### `TagImplication`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `reason*` | string |  |
| `creator_id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `forum_post_id*` | integer? |  |
| `antecedent_name*` | string |  |
| `consequent_name*` | string |  |
| `status*` | `TagRequestStatus` |  |
| `forum_topic_id*` | integer? |  |
| `updated_at*` | string(date-time) |  |
| `descendant_names*` | array<string> |  |
| `approver_id*` | integer? |  |

### `TagSubscription`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `tag_id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `tag_name*` | string |  |
| `category*` | `TagCategory` |  |

### `TagTypeVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `old_type*` | `TagCategory` |  |
| `new_type*` | `TagCategory` |  |
| `is_locked*` | boolean |  |
| `tag_id*` | integer |  |
| `creator_id*` | integer |  |

### `TagWithCount`

| Field | Type | Notes |
| --- | --- | --- |
| `name*` | string |  |
| `category_id*` | `TagCategory` |  |
| `count*` | integer |  |

### `BulkUpdateRequest`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `forum_topic_id*` | integer? |  |
| `script*` | string |  |
| `status*` | string(`approved`, `rejected`, `pending`) |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `approver_id*` | integer? |  |
| `forum_post_id*` | integer? |  |
| `title*` | string |  |

### `Artist`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `name*` | string |  |
| `updated_at*` | string(date-time) |  |
| `is_active*` | boolean |  |
| `other_names*` | array<string> |  |
| `group_name*` | string |  |
| `linked_user_id*` | integer? |  |
| `created_at*` | string(date-time) |  |
| `creator_id*` | integer |  |
| `is_locked*` | boolean |  |
| `notes*` | string? |  |
| `urls*` | array<`ArtistURL`> |  |

### `ArtistURL`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `artist_id*` | integer |  |
| `url*` | string(uri) |  |
| `normalized_url*` | string(uri) |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `is_active*` | boolean |  |

### `ArtistVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `artist_id*` | integer |  |
| `name*` | string |  |
| `updater_id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `is_active*` | boolean |  |
| `other_names*` | array<string> |  |
| `notes_changed*` | boolean |  |
| `urls*` | array<string(uri)> |  |

### `AvoidPosting`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `updater_id*` | integer |  |
| `artist_id*` | integer |  |
| `staff_notes` | string | Only visible to Staff+ |
| `details*` | string |  |
| `is_active*` | boolean |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `AvoidPostingVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `updater_id*` | integer |  |
| `avoid_posting_id*` | integer |  |
| `details*` | string |  |
| `staff_notes` | string | Only visible to Staff+ |
| `is_active*` | boolean |  |
| `updated_at*` | string(date-time) |  |

### `WikiPage`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `title*` | string |  |
| `body*` | string |  |
| `creator_id*` | integer |  |
| `is_locked*` | boolean |  |
| `updater_id*` | integer |  |
| `is_deleted*` | boolean |  |
| `other_names*` | array<string> |  |
| `parent*` | string? |  |
| `creator_name*` | string |  |
| `category_id*` | `TagCategory` |  |
| `featured_posts` | array<integer> |  |

### `WikiPageVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `title*` | string |  |
| `body*` | string |  |
| `updater_id*` | integer |  |
| `wiki_page_id*` | integer |  |
| `is_locked*` | boolean |  |
| `other_names*` | array<string> |  |
| `is_deleted*` | boolean |  |
| `reason*` | string? |  |
| `parent*` | string? |  |
| `featured_posts` | array<integer> |  |

### `HelpPage`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `name*` | string |  |
| `title*` | string |  |
| `wiki_page*` | string |  |
| `related*` | string |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `DTextResponse`

| Field | Type | Notes |
| --- | --- | --- |
| `html*` | string |  |
| `posts*` | `DeferredPost` |  |

## Users, Auth, Comments, Forums & Social

### `User`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `name*` | string |  |
| `level*` | `UserLevel` |  |
| `base_upload_limit*` | integer |  |
| `upload_karma*` | integer |  |
| `upload_karma_free*` | boolean |  |
| `post_upload_count*` | integer |  |
| `post_update_count*` | integer |  |
| `note_update_count*` | integer |  |
| `is_banned*` | boolean |  |
| `can_approve_posts*` | boolean |  |
| `can_upload_free*` | boolean |  |
| `level_string*` | `UserLevelName` |  |
| `avatar_id*` | integer? |  |
| `is_verified` | boolean |  |
| `has_cropped_avatar*` | boolean |  |
| `last_logged_in_at` | string(date-time) | Only visible to Admin+. |

### `MinimalUser`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `name*` | string |  |
| `level_string*` | `UserLevelName` |  |
| `favorite_count*` | integer |  |

### `FullUser`
- **Extends:** `User`

| Field | Type | Notes |
| --- | --- | --- |
| `wiki_page_version_count*` | integer |  |
| `artist_version_count*` | integer |  |
| `pool_version_count*` | integer |  |
| `forum_post_count*` | integer |  |
| `comment_count*` | integer |  |
| `flag_count*` | integer |  |
| `favorite_count*` | integer |  |
| `positive_feedback_count*` | integer |  |
| `neutral_feedback_count*` | integer |  |
| `negative_feedback_count*` | integer |  |
| `upload_slots*` | integer |  |
| `profile_about*` | string |  |
| `profile_artinfo*` | string |  |

### `CurrentUser`
- **Extends:** `User`

| Field | Type | Notes |
| --- | --- | --- |
| `blacklist_users*` | boolean |  |
| `description_collapsed_initially*` | boolean |  |
| `hide_comments*` | boolean |  |
| `show_hidden_comments*` | boolean |  |
| `show_post_statistics*` | boolean |  |
| `receive_email_notifications*` | boolean |  |
| `enable_keyboard_navigation*` | boolean |  |
| `enable_privacy_mode*` | boolean |  |
| `enable_auto_complete*` | boolean |  |
| `can_approve_posts` | boolean |  |
| `disable_cropped_thumbnails*` | boolean |  |
| `enable_safe_mode*` | boolean |  |
| `disable_responsive_mode*` | boolean |  |
| `no_flagging*` | boolean |  |
| `disable_user_dmails*` | boolean |  |
| `enable_compact_uploader*` | boolean |  |
| `replacements_beta*` | boolean |  |
| `updated_at*` | string(date-time) |  |
| `email*` | string |  |
| `last_logged_in_at*` | string(date-time) |  |
| `last_forum_read_at*` | string(date-time) |  |
| `recent_tags*` | string |  |
| `comment_threshold*` | integer |  |
| `default_image_size*` | string(`large`, `fit`, `fitv`, `original`) |  |
| `favorite_tags*` | string |  |
| `blacklisted_tags*` | string |  |
| `time_zone*` | string |  |
| `per_page*` | integer |  |
| `custom_style*` | string |  |
| `favorite_count*` | integer |  |
| `api_regen_multiplier*` | integer |  |
| `api_burst_limit*` | integer |  |
| `remaining_api_limit*` | integer |  |
| `statement_timeout*` | integer |  |
| `favorite_limit*` | integer |  |
| `tag_query_limit*` | integer |  |
| `has_mail*` | boolean |  |
| `forum_notification_dot*` | boolean |  |
| `oauth_applications_beta*` | boolean | Lets the user create OAuth applications. |

### `FullCurrentUser`
- **Extends:** `CurrentUser` + `FullUser`

### `UserAvatarMenu`

| Field | Type | Notes |
| --- | --- | --- |
| `has_uploads*` | boolean |  |
| `has_favorites*` | boolean |  |
| `has_sets*` | boolean |  |
| `has_comments*` | boolean |  |
| `has_forums*` | boolean |  |

### `APIKey`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `updated_at*` | string(date-time) |  |
| `created_at*` | string(date-time) |  |
| `user_id*` | integer |  |
| `key*` | string |  |
| `name*` | string |  |
| `last_used_at*` | string(date-time)? |  |
| `last_used_ip_address*` | string(ipv4)? \| string(ipv6)? |  |
| `last_user_agent*` | string? |  |
| `expires_at*` | string(date-time)? |  |
| `notified_at*` | string(date-time)? |  |

### `OpenIDConfiguration`

| Field | Type | Notes |
| --- | --- | --- |
| `issuer*` | string(uri) |  |
| `authorization_endpoint*` | string(uri) |  |
| `token_endpoint*` | string(uri) |  |
| `revocation_endpoint*` | string(uri) |  |
| `introspection_endpoint*` | string(uri) |  |
| `userinfo_endpoint*` | string(uri) |  |
| `jwks_uri*` | string(uri) |  |
| `scopes_supported*` | array<`OAuthScope`> |  |
| `response_types_supported*` | array<`OAuthResponseType`> |  |
| `response_modes_supported*` | array<`OAuthResponseMode`> |  |
| `grant_types_supported*` | array<`OAuthGrantType`> |  |
| `token_endpoint_auth_methods_supported*` | array<`OAuthTokenEndpointAuthMethod`> |  |
| `subject_types_supported*` | array<`OAuthSubjectType`> |  |
| `id_token_signing_alg_values_supported*` | array<`OAuthIDTokenSigningAlgValue`> |  |
| `claim_types_supported*` | array<`OAuthClaimType`> |  |
| `claims_supported*` | array<`OAuthClaim`> |  |
| `code_challenge_methods_supported*` | array<`OAuthCodeChallengeMethod`> |  |

### `JWKS`

| Field | Type | Notes |
| --- | --- | --- |
| `keys*` | array<`JWKSKey`> |  |

### `JWKSKey`

| Field | Type | Notes |
| --- | --- | --- |
| `kty*` | string(`RSA`) |  |
| `use*` | string(`sig`) |  |
| `alg*` | `JWKSAlgorithm` |  |
| `kid*` | string | Key ID, matched against the `kid` header of a signed JWT to select the key that verifies it. |
| `n*` | string | RSA modulus, base64url-encoded. |
| `e*` | string | RSA public exponent, base64url-encoded. |

### `OAuthToken`

| Field | Type | Notes |
| --- | --- | --- |
| `access_token*` | string |  |
| `token_type*` | string(`Bearer`) |  |
| `expires_in*` | integer | Seconds until `access_token` expires. |
| `refresh_token*` | string |  |
| `scope*` | string | Space-separated list of granted scopes. |
| `created_at*` | integer | Unix timestamp of when the token was issued. |
| `id_token` | string | A signed JWT containing the user's ID token claims. Present only when the `openid` scope was granted. |

### `OAuthTokenInfo`

| Field | Type | Notes |
| --- | --- | --- |
| `resource_owner_id*` | integer |  |
| `scope*` | array<`OAuthScope`> |  |
| `expires_in*` | integer |  |
| `application*` | { uid*: string } |  |
| `created_at*` | integer |  |

### `OAuthUserInfo`
- **Notes:** null properties are entriely absent

| Field | Type | Notes |
| --- | --- | --- |
| `preferred_username*` | string |  |
| `name*` | string |  |
| `picture` | string |  |
| `updated_at*` | integer |  |
| `e621_level*` | `UserLevel` |  |
| `e621_level_string*` | `UserLevelName` |  |
| `e621_avatar_id` | integer |  |
| `e621_permissions*` | `OAuthPermission` |  |
| `email` | string | Requires `email` scope. |
| `email_verified` | boolean | Requires `email` scope. |
| `sub*` | string |  |

### `OAuthIntrospection`
- **Notes:** Only `active` is present when the token is inactive/unknown - the other fields are omitted entirely.

| Field | Type | Notes |
| --- | --- | --- |
| `active*` | boolean |  |
| `scope` | string | Space-separated list of the token's granted scopes. |
| `client_id` | string | The `uid` of the OAuth application the token was issued to. |
| `token_type` | string(`Bearer`) |  |
| `iat` | integer | Unix timestamp of when the token was issued. |
| `exp` | integer | Unix timestamp of when the token expires. Omitted for tokens that don't expire. |

### `SavedSearch`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `query*` | string | Empty for the subscription search, its tags are managed through tag subscriptions. |
| `name*` | string? |  |
| `is_tracked*` | boolean |  |
| `is_subscription*` | boolean | True for the search that holds the user's tag subscriptions. |
| `last_seen_post_id*` | integer? | The newest post seen for this search on the site serving the request. Sites like e926.net track this separately, but seeing posts on e621.net counts for them too. |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `tag_count` | integer | Only present on the subscription search. |
| `new_count*` | integer? | New posts since the search was last seen, capped at 100. Null for untracked searches, when no counts are cached, or when the search could not be evaluated. |

### `UserFeedback`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `user_id*` | integer |  |
| `creator_id*` | integer |  |
| `category*` | `UserFeedbackCategory` |  |
| `body*` | string |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `updater_id*` | integer |  |
| `is_deleted*` | boolean |  |

### `UserNameChangeRequest`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `approver_id*` | integer |  |
| `user_id*` | integer |  |
| `original_name*` | string |  |
| `desired_name*` | string |  |
| `change_reason` | string |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `status*` | string(`approved`) |  |

### `UserAlt`

| Field | Type | Notes |
| --- | --- | --- |
| `user_id*` | integer |  |
| `score*` | integer(float) |  |
| `handoff*` | boolean |  |
| `handoff_users*` | integer? |  |
| `shared_exact*` | integer |  |
| `shared_subnet*` | integer |  |
| `total_ips*` | integer |  |
| `ratio*` | integer(float) |  |
| `rarest_users*` | integer |  |
| `overlap_first*` | string(date-time) |  |
| `overlap_last*` | string(date-time) |  |
| `last_co_seen*` | string(date-time) |  |
| `concurrent*` | boolean |  |
| `deleted*` | boolean |  |
| `user*` | `UserAltUser`? |  |

### `UserAltUser`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `name*` | string |  |
| `level_string*` | string |  |
| `created_at*` | string(date-time) |  |

### `Comment`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `post_id*` | integer |  |
| `creator_id*` | integer |  |
| `body*` | string |  |
| `score*` | integer |  |
| `updated_at*` | string(date-time) |  |
| `updater_id*` | integer |  |
| `do_not_bump_post*` | boolean | *(deprecated)* |
| `is_hidden*` | boolean |  |
| `is_sticky*` | boolean |  |
| `warning_type*` | `WarningType` |  |
| `warning_user_id*` | integer? |  |
| `creator_name*` | string |  |
| `updater_name*` | string |  |
| `vote*` | `UpDownMehVote` |  |

### `CommentVote`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `comment_id*` | integer |  |
| `user_id*` | integer |  |
| `score*` | `UpDownVote` |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `Blip`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `body*` | string |  |
| `response_to*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string |  |
| `is_deleted*` | boolean |  |
| `warning_type*` | `WarningType` |  |
| `warning_user_id*` | integer |  |
| `updater_id*` | integer |  |
| `creator_name*` | string |  |

### `DMail`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `owner_id*` | integer |  |
| `from_id*` | integer |  |
| `to_id*` | integer |  |
| `title*` | string |  |
| `body*` | string |  |
| `is_read*` | boolean |  |
| `is_deleted*` | boolean |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `to_name*` | string |  |
| `from_name*` | string |  |

### `ForumTopic`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `updater_id*` | integer |  |
| `title*` | string |  |
| `response_count*` | integer |  |
| `is_sticky*` | boolean |  |
| `is_locked*` | boolean |  |
| `is_hidden*` | boolean |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `category_id*` | integer |  |
| `last_bumped_at*` | string(date-time) |  |
| `creator_name*` | string |  |
| `updater_name*` | string |  |

### `ForumPost`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `topic_id*` | integer |  |
| `creator_id*` | integer |  |
| `updater_id*` | integer |  |
| `body*` | string |  |
| `is_hidden*` | boolean |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `warning_type*` | `WarningType` |  |
| `warning_user_id*` | integer? |  |
| `vote_score*` | string? | Net votes divided by total votes, from -1 to 1. Null if the post has never been voted on. |
| `creator_name*` | string |  |
| `updater_name*` | string |  |

### `ForumPostVote`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `forum_post_id*` | integer |  |
| `creator_id*` | integer |  |
| `score*` | `UpDownMehFlipVote` |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `creator_name*` | string |  |

### `Ticket`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `reason*` | string |  |
| `disp_id*` | integer |  |
| `qtype*` | `TicketType` |  |
| `status*` | `TicketStatus` |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `response*` | string |  |
| `handler_id*` | integer? |  |
| `claimant_id` | integer? | Only visible to Moderator+. |
| `report_reason*` | string? |  |
| `accused_id*` | integer? |  |

### `NewsUpdate`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `message*` | string |  |
| `creator_id*` | integer |  |
| `updater_id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `Mascot`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `display_name*` | string |  |
| `md5*` | string |  |
| `file_ext*` | string |  |
| `background_color*` | string |  |
| `artist_url*` | string(uri) |  |
| `artist_name*` | string |  |
| `active*` | boolean |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `available_on*` | array<string> |  |
| `url_path*` | string(uri) |  |

## Moderation, Trends, System & Staff

### `Ban`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `user_id*` | integer |  |
| `reason*` | string |  |
| `banner_id*` | integer |  |
| `expires_at*` | string(date-time)? |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `IPBan`
- **Notes:** Due to a global filter, the ip_addr is not present no matter your user level.

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `reason*` | string |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `EmailBlacklist`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string |  |
| `updated_at*` | string |  |
| `domain*` | string |  |
| `creator_id*` | string |  |
| `reason*` | string |  |

### `ModAction`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `action*` | `ModActionAction` |  |
| `values*` | object | The values logged with the action. The keys depend on `action`.<br> Non-admins only see the keys listed for the action. Older entries may be missing keys. |

### `Takedown`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `status*` | string(`approved`, `denied`, `partial`, `pending`) |  |
| `approver_id*` | integer? |  |
| `reason_hidden*` | boolean |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `post_count*` | integer |  |

### `EditHistory`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `body*` | string |  |
| `subject*` | string? |  |
| `versionable_type*` | `EditHistoryVersionableType` |  |
| `versionable_id*` | integer |  |
| `version*` | integer |  |
| `user_id*` | integer |  |

### `DBExport`

| Field | Type | Notes |
| --- | --- | --- |
| `name*` | `DBExportName` |  |
| `file_name*` | string |  |
| `file_size*` | integer |  |
| `updated_at*` | string(date-time) |  |
| `url*` | string(uri) |  |
| `checksum*` | string | SHA-256 |

### `Stats`

| Field | Type | Notes |
| --- | --- | --- |
| `started*` | string(date-time) | When the first post was created. |
| `total_posts*` | integer |  |
| `active_posts*` | integer |  |
| `deleted_posts*` | integer |  |
| `existing_posts*` | integer | `active_posts + deleted_posts` |
| `destroyed_posts*` | integer |  |
| `total_votes*` | integer |  |
| `total_notes*` | integer |  |
| `total_favorites*` | integer |  |
| `total_pools*` | integer |  |
| `public_sets*` | integer |  |
| `private_sets*` | integer |  |
| `total_sets*` | integer |  |
| `average_posts_per_pool*` | number(float) |  |
| `average_posts_per_set*` | number(float) |  |
| `safe_posts*` | integer |  |
| `questionable_posts*` | integer |  |
| `explicit_posts*` | integer |  |
| `jpg_posts*` | integer |  |
| `png_posts*` | integer |  |
| `webp_posts*` | integer |  |
| `gif_posts*` | integer |  |
| `swf_posts*` | integer |  |
| `webm_posts*` | integer |  |
| `mp4_posts*` | integer |  |
| `average_file_size*` | number(float) |  |
| `total_file_size*` | integer(int64) |  |
| `average_posts_per_day*` | integer |  |
| `total_users*` | integer |  |
| `anonymous_users*` | integer |  |
| `blocked_users*` | integer |  |
| `member_users*` | integer |  |
| `privileged_users*` | integer |  |
| `former_staff_users*` | integer |  |
| `staff_users*` | integer |  |
| `janitor_users*` | integer |  |
| `moderator_users*` | integer |  |
| `admin_users*` | integer |  |
| `unactivated_users*` | integer |  |
| `total_dmails*` | integer |  |
| `average_registrations_per_day*` | integer |  |
| `active_users*` | integer | Users who have logged in within the last 3 months. |
| `total_comments*` | integer |  |
| `active_comments*` | integer |  |
| `hidden_comments*` | integer |  |
| `deleted_comments*` | integer |  |
| `average_comments_per_day*` | integer |  |
| `total_forum_threads*` | integer |  |
| `total_forum_posts*` | integer |  |
| `average_posts_per_thread*` | integer |  |
| `average_forum_posts_per_day*` | integer |  |
| `total_blips*` | integer |  |
| `active_blips*` | integer |  |
| `deleted_blips*` | integer |  |
| `destroyed_blips*` | integer |  |
| `average_blips_per_day*` | integer |  |
| `total_tags*` | integer |  |
| `general_tags*` | integer |  |
| `species_tags*` | integer |  |
| `character_tags*` | integer |  |
| `copyright_tags*` | integer |  |
| `artist_tags*` | integer |  |
| `contributor_tags*` | integer |  |
| `invalid_tags*` | integer |  |
| `lore_tags*` | integer |  |
| `meta_tags*` | integer |  |
| `updated_at*` | string(date-time) |  |

### `SearchTrend`

| Field | Type | Notes |
| --- | --- | --- |
| `tag*` | string |  |
| `count*` | integer |  |
| `day*` | string(date) |  |

### `RisingSearchTrend`

| Field | Type | Notes |
| --- | --- | --- |
| `name*` | string |  |
| `pretty_name*` | string |  |
| `post_count*` | integer |  |
| `category*` | `TagCategory` |  |

### `TrackedSearchTrend`

| Field | Type | Notes |
| --- | --- | --- |
| `count*` | integer |  |
| `day*` | string(date-time) |  |

### `SearchTrendBlacklist`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `tag*` | string |  |
| `reason*` | string |  |
| `creator_id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `SearchTrendHourly`

| Field | Type | Notes |
| --- | --- | --- |
| `tag*` | string |  |
| `count*` | integer |  |
| `hour*` | string(date-time) |  |
| `processed*` | boolean |  |

### `VoteTrend`

### `VoteTrendMetatag`

| Field | Type | Notes |
| --- | --- | --- |
| `name*` | string |  |
| `post_count*` | integer |  |
| `uploader_id*` | integer(`None`)? |  |
| `uploader*` | object(`None`)? |  |

### `VoteTrendUploader`

| Field | Type | Notes |
| --- | --- | --- |
| `name*` | string |  |
| `post_count*` | integer |  |
| `uploader_id*` | integer |  |
| `uploader*` | `User` |  |

### `ExceptionLog`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `class_name*` | string |  |
| `version*` | string |  |
| `extra_params*` | object | Emails and IP addresses are scrubbed for non-admins. The user agent only has emails scrubbed. |
| `message*` | string | Emails and IP addresses are scrubbed for non-admins. |
| `trace*` | string |  |
| `code*` | string(uuid) |  |
| `user_id*` | integer |  |

### `StaffFile`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `storage_id*` | string |  |
| `md5*` | string |  |
| `file_ext*` | string |  |
| `file_size*` | integer |  |
| `original_filename*` | string |  |
| `title*` | string |  |
| `description*` | string? |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `StaffIPAddrIPListing`
- **Extends:** `StaffIPAddrSums`

| Field | Type | Notes |
| --- | --- | --- |
| `last_login*` | any |  |

### `StaffIPAddrUserListing`

| Field | Type | Notes |
| --- | --- | --- |
| `sums*` | `StaffIPAddrSums` |  |
| `ip_addrs*` | array<string> |  |

### `StaffIPAddrSum`
- **Notes:** Dictionary of ip address to count.
- **Type:** map<string, integer>

### `StaffIPAddrSums`

| Field | Type | Notes |
| --- | --- | --- |
| `comment*` | `StaffIPAddrSum` |  |
| `blip*` | `StaffIPAddrSum` |  |
| `dmail*` | `StaffIPAddrSum` |  |
| `post_flag*` | `StaffIPAddrSum` |  |
| `posts*` | `StaffIPAddrSum` |  |
| `users*` | `StaffIPAddrSum` |  |
| `artist_version` | `StaffIPAddrSum` | If `search[with_history]=true` |
| `note_version` | `StaffIPAddrSum` | If `search[with_history]=true` |
| `pool_version` | `StaffIPAddrSum` | If `search[with_history]=true` |
| `post_version` | `StaffIPAddrSum` | If `search[with_history]=true` |
| `wiki_page_version` | `StaffIPAddrSum` | If `search[with_history]=true` |

### `StaffNote`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |
| `user_id*` | integer |  |
| `creator_id*` | integer |  |
| `body*` | string |  |
| `is_deleted*` | boolean |  |
| `updater_id*` | integer |  |

### `StaffWiki`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `creator_id*` | integer |  |
| `updater_id*` | integer |  |
| `claimant_id*` | integer? |  |
| `title*` | string |  |
| `body*` | string |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

### `StaffWikiVersion`

| Field | Type | Notes |
| --- | --- | --- |
| `id*` | integer |  |
| `staff_wiki_id*` | integer |  |
| `updater_id*` | integer |  |
| `claimant_id*` | integer? |  |
| `title*` | string |  |
| `body*` | string |  |
| `created_at*` | string(date-time) |  |
| `updated_at*` | string(date-time) |  |

## Common Error & Status Responses

### `AccessDeniedResponse`

| Field | Type | Notes |
| --- | --- | --- |
| `success*` | boolean |  |
| `reason*` | string | Usually `Access Denied`, but may include more detail, ex: `Access Denied: Must be logged in`. |

### `NotFoundResponse`

| Field | Type | Notes |
| --- | --- | --- |
| `success*` | boolean |  |
| `reason*` | string(`not found`) |  |

### `MessageErrorResponse`

| Field | Type | Notes |
| --- | --- | --- |
| `success*` | boolean |  |
| `message*` | string |  |
| `code` | string? |  |

### `MessageSuccessResponse`

| Field | Type | Notes |
| --- | --- | --- |
| `success*` | boolean(`True`) |  |
| `message*` | string |  |

### `OAuthError`

| Field | Type | Notes |
| --- | --- | --- |
| `error*` | string | OAuth 2.0 error code (RFC 6749 §5.2 / RFC 6750 §3), e.g. `invalid_token`. |
| `error_description` | string |  |
| `state` | string |  |
