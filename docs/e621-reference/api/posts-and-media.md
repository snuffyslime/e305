# e621 API Reference — Posts, Media, Notes, Pools & Sets

> Source: `https://e621.wiki/openapi.yaml` (spec `81d8e3f`, `e621ng` commit `13366ed4d735ce5446c8d934fd00d0c5697591ec`) · Base URLs: `https://e621.net` / `https://e926.net`
> Shared conventions: `*` = required param/field · `limit` (`0..320`), `page` (`1..750`, `b<id>`, `a<id>`), `mode` (`basic`/`extended`/`thumbnail`), `v1` (deprecated). See [Schemas & Enums](schemas.md) and [API Guides](../guides.md).

**Groups:** [Posts](#posts) (27) · [Popular](#popular) (1) · [Favorites](#favorites) (3) · [Post Favorites](#post-favorites) (1) · [Post Votes](#post-votes) (5) · [Post Flags](#post-flags) (4) · [Appeals](#appeals) (5) · [Post Approvals](#post-approvals) (3) · [Post Disapprovals](#post-disapprovals) (2) · [Post Events](#post-events) (1) · [Post Replacements](#post-replacements) (8) · [Post Versions](#post-versions) (4) · [Uploads](#uploads) (3) · [Upload Karma Events](#upload-karma-events) (1) · [Upload Whitelists](#upload-whitelists) (5) · [IQDB](#iqdb) (2) · [Notes](#notes) (6) · [Note Versions](#note-versions) (1) · [Pools](#pools) (9) · [Pool Versions](#pool-versions) (1) · [Post Sets](#post-sets) (10)

## Posts

### `GET /posts.json` — Posts Index
- **Params:** `limit` (integer), `page` (string), `v1` (boolean), `mode` (string[basic,extended,thumbnail]), `tags` (string), `md5` (string), `random` (string)
- **Responses:** `200`:oneOf(`[BasicPost]` (default/`mode=basic`), `[ExtendedPost]` (`mode=extended`), `[ThumbnailPost]` (`mode=thumbnail`), single `BasicPost`/`ExtendedPost`/`ThumbnailPost` when searching by `md5`, or deprecated `v1=true` `{posts:[LegacyPost]}` / `{post:LegacyPost}`) · `422`:MessageErrorResponse

### `GET /posts/random.json` — Get Random Post
- **Params:** `v1` (boolean), `mode` (string[basic,extended,thumbnail]), `tags` (string)
- **Responses:** `200`:oneOf(BasicPost,ExtendedPost,ThumbnailPost,{post:LegacyPost}) · `404`:NotFoundResponse · `422`:MessageErrorResponse

### `GET /posts/count.json` — Count Posts
- **Params:** `tags*` (string)
- **Responses:** `200`:{count,capped} · `400`:MessageErrorResponse

### `GET /posts/{id}.json` — Get Post
- **Params:** `id*` (integer), `v1` (boolean), `mode` (string[basic,extended,thumbnail])
- **Responses:** `200`:oneOf(BasicPost,ExtendedPost,ThumbnailPost,{post:LegacyPost}) · `404`:NotFoundResponse

### `PATCH /posts/{id}.json` — Update Post *(auth)*
- **Notes:** Most errors are silently swallowed.
- **Params:** `id*` (integer), `v1` (boolean), `mode` (string[basic,extended,thumbnail])
- **Body (form):** `post[tag_string]` (string), `post[old_tag_string]` (string), `post[tag_string_diff]` (string), `post[source_diff]` (string), `post[source]` (string), `post[old_source]` (string), `post[parent_id]` (integer), `post[old_parent_id]` (integer), `post[description]` (string), `post[old_description]` (string), `post[rating]` (string[s,q,e]), `post[old_rating]` (string[s,q,e]), `post[edit_reason]` (string), `post[is_rating_locked]` (boolean), `post[is_note_locked]` (boolean), `post[bg_color]` (string), `post[is_comment_locked]` (boolean), `post[is_comment_disabled]` (boolean), `post[is_status_locked]` (boolean), `post[locked_tags]` (string), `post[hide_from_anonymous]` (boolean), `post[hide_from_search_engines]` (boolean), `post[hide_favorites_list]` (boolean)
- **Responses:** `200`:oneOf(BasicPost,ExtendedPost,ThumbnailPost,{post:LegacyPost}) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /posts/{id}/update_iqdb.json` — Update Post IQDB *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer), `v1` (boolean), `mode` (string[basic,extended,thumbnail])
- **Responses:** `200`:oneOf(BasicPost,ExtendedPost,ThumbnailPost,{post:LegacyPost}) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `PUT /posts/{id}/mark_as_translated.json` — Mark Post As Translated *(auth)*
- **Notes:** Will error if no body is provided.
- **Params:** `id*` (integer), `v1` (boolean), `mode` (string[basic,extended,thumbnail])
- **Body (form):** `post[translation_check]` (boolean), `post[partially_translated]` (boolean)
- **Responses:** `200`:oneOf(BasicPost,ExtendedPost,ThumbnailPost,{post:LegacyPost}) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `PUT /posts/{id}/copy_notes.json` — Copy Notes To Post *(auth)*
- **Params:** `id*` (integer)
- **Body (form):** `other_post_id*` (integer)
- **Responses:** `204`(Success) · `400`:MessageErrorResponse · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /posts/{id}/revert.json` — Revert Post *(auth)*
- **Params:** `id*` (integer), `version_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /posts/{id}/show_seq.json` — Get Post In Sequence
- **Params:** `id*` (integer), `v1` (boolean), `mode` (string[basic,extended,thumbnail]), `seq` (string[next,prev])
- **Responses:** `200`:oneOf(BasicPost,ExtendedPost,ThumbnailPost,{post:LegacyPost}) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /posts/{id}/flag.json` — Unflag Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `id*` (integer)
- **Body (form):** `approval` (string)
- **Responses:** `200`:RawPost · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /posts/{id}/similar/artist.json` — Get Recommended Posts For Artist
- **Params:** `id*` (integer), `limit` (integer), `page` (string)
- **Responses:** `200`:RecommendedPosts+PostData · `404`:NotFoundResponse

### `GET /posts/{id}/similar/tags.json` — Get Recommended Posts For Tags
- **Params:** `id*` (integer), `limit` (integer), `page` (string)
- **Responses:** `200`:RecommendedPosts+PostData · `404`:NotFoundResponse

### `POST /uploads.json` — Upload Post *(auth)*
- **Body (multipart):** `upload[file]` (string), `upload[direct_url]` (string), `upload[source]` (string), `upload[tag_string]*` (string), `upload[rating]*` (string[s,q,e]), `upload[parent_id]` (integer), `upload[description]` (string), `upload[as_pending]` (boolean), `upload[locked_rating]` (boolean), `upload[locked_tags]` (string)
- **Responses:** `200`:{success,location,post_id,upload_id} · `403`:AccessDeniedResponse · `412`:oneOf({success:false,reason:"invalid",message},{success:false,reason:"duplicate",location,post_id})

### `POST /staff/post/posts/{id}/delete.json` — Delete Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission. `commit=Delete` must be set.
- **Params:** `id*` (integer)
- **Body (form):** `reason` (string), `move_favorites` (boolean), `copy_sources` (boolean), `copy_tags` (boolean), `dmail` (string), `dmail_title` (string), `commit` (string[Delete])
- **Responses:** `201`:RawPost · `302`(No reason was given, redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `409`:{reason} · `422`:{errors}

### `POST /staff/post/posts/{id}/undelete.json` — Undelete Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `id*` (integer)
- **Responses:** `201`:RawPost · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /staff/post/posts/{id}/regenerate_thumbnails.json` — Regenerate Post Thumbnails *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `id*` (integer)
- **Responses:** `201`:{post} · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /staff/post/posts/{id}/regenerate_videos.json` — Regenerate Post Videos *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /staff/post/posts/{id}/expunge.json` — Expunge Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission and be Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `reason` (string)
- **Responses:** `201`:RawPost · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /staff/post/posts/{id}/move_favorites.json` — Move Post Favorites *(auth)*
- **Notes:** You must have the "Approve Posts" permission. `commit=Submit` must be set.
- **Params:** `id*` (integer)
- **Body (form):** `commit*` (string[Submit])
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /staff/post/posts/{id}/ai_check.json` — AI Check Post *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /staff/post/posts/{id}/previous_owners.json` — Get Post Previous Owners *(auth)*
- **Notes:** You must be an Approver
- **Params:** `id*` (integer)
- **Responses:** `200`:[{id:integer,name:string}] · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/post/posts/{id}/reowner` — Reown Post *(auth)*
- **Notes:** You must be Janitor+ and an Approver
- **Params:** `id*` (integer)
- **Body (form):** `reowner[new_owner]*` (string), `reowner[reowner_versions]` (boolean), `reowner[post_events]` (boolean)
- **Responses:** `201`:RawPost · `204`(No Change) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:MessageErrorResponse

### `POST /staff/post/approval.json` — Approve Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Body (form):** `post_id*` (integer)
- **Responses:** `201`:object · `204`(Failure) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `DELETE /staff/post/approval.json` — Unapprove Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission. The response does not differ for success or failure.
- **Body (form):** `post_id*` (integer)
- **Responses:** `204`(Success/Failure) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/reowner.json` — Reown Posts *(auth)*
- **Body (form):** `reowner[new_owner]*` (string), `reowner[reowner_versions]` (boolean), `reowner[post_events]` (boolean)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse

### `POST /staff/stuck_dnp.json` — Stuck DNP *(auth)*
- **Body (form):** `stuck_dnp[query]*` (string)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse

## Popular

### `GET /popular.json` — Popular Index
- **Params:** `v1` (boolean), `mode` (string[basic,extended,thumbnail]), `date` (string), `scale` (string[month,week,day])
- **Responses:** `200`:oneOf(array<BasicPost>,array<ExtendedPost>,array<ThumbnailPost>,{posts:[LegacyPost]}) · `422`:{errors}

## Favorites

### `GET /favorites.json` — Favorites Index
- **Params:** `limit` (integer), `page` (string), `v1` (boolean), `mode` (string[basic,extended,thumbnail])
- **Responses:** `200`:oneOf(array<BasicPost>,array<ExtendedPost>,array<ThumbnailPost>,{posts:[LegacyPost]}) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /favorites.json` — Create Favorite *(auth)*
- **Body (form):** `post_id*` (integer)
- **Responses:** `201`:{post_id,favorite_count} · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /favorites/{id}.json` — Delete Favorite *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `200`:{post_id,favorite_count} · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

## Post Favorites

### `GET /posts/{id}/favorites.json` — Post Favorites Index
- **Notes:** You must be the user or Moderator+ to see users that have their favorites hidden.
- **Params:** `id*` (integer), `limit` (integer), `page` (string)
- **Responses:** `200`:[MinimalUser] · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Post Votes

### `POST /posts/{id}/votes.json` — Create Post Vote *(auth)*
- **Params:** `id*` (integer), `score*` (integer[1,-1]), `no_unvote` (boolean)
- **Responses:** `200`:{score,up,down,our_score} · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /posts/{id}/votes.json` — Delete Post Vote *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /post_votes.json` — Post Votes Index *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,ip_addr]), `search[post_id]` (integer), `search[user_name]` (string), `search[user_id]` (integer), `search[post_creator_name]` (string), `search[post_creator_id]` (integer), `search[user_ip_addr]` (string), `search[score]` (integer[1,-1]), `search[timeframe]` (integer), `search[duplicates_only]` (boolean)
- **Responses:** `200`:[PostVote]

### `POST /post_votes/lock.json` — Lock Post Votes *(auth)*
- **Notes:** You must be Moderator+. Errors if ids is not provided.
- **Params:** `ids*` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /post_votes/delete.json` — Delete Post Votes *(auth)*
- **Notes:** You must be Admin+. Errors if ids is not provided.
- **Params:** `ids*` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse

## Post Flags

### `GET /post_flags.json` — Post Flags Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[reason_matches]` (string), `search[creator_id]` (integer), `search[creator_name]` (string), `search[post_id]` (integer), `search[post_tags_match]` (string), `search[type]` (string), `search[is_resolved]` (boolean)
- **Responses:** `200`:[PostFlag]

### `POST /post_flags.json` — Create Post Flag *(auth)*
- **Notes:** Will error if post_id is not provided.
- **Body (form):** `post_flag[post_id]*` (integer), `post_flag[reason_name]*` (string[uploading_guidelines,young_human,dnp_artist,pay_content,trace,previously_deleted,…]), `post_flag[parent_id]` (integer), `post_flag[note]` (string)
- **Responses:** `201`:PostFlag · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /post_flags/{id}.json` — Get Post Flag
- **Params:** `id*` (integer)
- **Responses:** `200`:PostFlag · `404`:NotFoundResponse

### `POST /post_flags/{id}/clear_note.json` — Clear Post Flag Note *(auth)*
- **Notes:** You must be Janitor+
- **Params:** `id*` (integer)
- **Responses:** `200`:PostFlag · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Appeals

### `GET /appeals.json` — Appeals Index *(auth)*
- **Notes:** Requires Janitor+ to see appeals not created by you. *(Upstream OpenAPI spec quirk: `200` schema references `[APIKey]` instead of `[Appeal]`; `GET /appeals/{id}.json` returns `Appeal`.)*
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[claimant_id]` (integer), `search[claimant_name]` (string), `search[accused_id]` (integer), `search[accused_name]` (string), `search[qtype]` (string[flag]), `search[status]` (AppealStatus)
- **Responses:** `200`:[APIKey] *(spec)* · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /appeals/{id}.json` — Get Appeal *(auth)*
- **Notes:** Requires Janitor+ to see appeals not created by you.
- **Params:** `id*` (integer)
- **Responses:** `200`:Appeal · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /appeals/{id}.json` — Update Appeal *(auth)*
- **Notes:** You must be Janitor+.
- **Params:** `id*` (integer)
- **Body (form):** `appeal[status]` (string[partial,approved]), `appeal[response]` (string), `appeal[send_update_dmail]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /appeals/{id}/claim.json` — Claim Appeal *(auth)*
- **Notes:** You must be Janitor+
- **Params:** `id*` (integer)
- **Responses:** `201`:Appeal · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /appeals/{id}/unclaim.json` — Unclaim Appeal *(auth)*
- **Notes:** You must be Janitor+
- **Params:** `id*` (integer)
- **Responses:** `201`:Appeal · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Post Approvals

### `GET /post_approvals.json` — Post Approvals Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[post_tags_match]` (string), `search[user_id]` (integer), `search[user_name]` (string), `search[post_id]` (integer)
- **Responses:** `200`:[PostApproval]

### `POST /staff/post/approval.json` — Approve Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Body (form):** `post_id*` (integer)
- **Responses:** `201`:object · `204`(Failure) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `DELETE /staff/post/approval.json` — Unapprove Post *(auth)*
- **Notes:** You must have the "Approve Posts" permission. The response does not differ for success or failure.
- **Body (form):** `post_id*` (integer)
- **Responses:** `204`(Success/Failure) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Post Disapprovals

### `GET /staff/post/disapprovals.json` — Post Disapprovals Index *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,post_id,post_id_desc]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[post_id]` (integer), `search[message]` (string), `search[post_tags_match]` (string), `search[reason]` (string), `search[has_message]` (boolean)
- **Responses:** `200`:[PostDisapproval]

### `POST /staff/post/disapprovals.json` — Create Post Disapproval *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Body (form):** `post_disapproval[post_id]*` (integer), `post_disapproval[reason]*` (string[borderline_quality,borderline_relevancy,other]), `post_disapproval[message]` (string)
- **Responses:** `201`:PostDisapproval · `403`:AccessDeniedResponse · `422`:{errors}

## Post Events

### `GET /post_events.json` — Post Events Index *(auth)*
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `v1` (boolean), `search[post_id]` (integer), `search[creator_id]` (integer), `search[creator_name]` (string), `search[action]` (string[deleted,undeleted,approved,unapproved,flag_created,flag_removed,…])
- **Responses:** `200`:oneOf(`[PostEvent]` (default), `{post_events:[PostEvent]}` (deprecated `v1=true`))

## Post Replacements

### `GET /post_replacements.json` — Post Replacements Index
- **Notes:** Rejected replacements can only be seen by staff.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[file_ext]` (string), `search[md5]` (string), `search[status]` (string), `search[creator_id]` (integer), `search[creator_name]` (string), `search[approver_id]` (integer), `search[approver_name]` (string), `search[uploader_name_on_approve]` (string), `search[uploader_id_on_approve]` (integer), `search[post_id]` (string), `search[reason]` (string), `search[penalized]` (boolean), `search[source]` (string), `search[file_name]` (string)
- **Responses:** `200`:[PostReplacement]

### `POST /post_replacements.json` — Create Post Replacement *(auth)*
- **Body (multipart):** `post_replacement[replacement_file]` (string), `post_replacement[replacement_url]` (string), `post_replacement[reason]*` (string), `post_replacement[source]` (string), `post_replacement[as_pending]` (boolean)
- **Responses:** `200`:{success,location} · `403`:AccessDeniedResponse · `412`:MessageErrorResponse · `422`:{errors}

### `DELETE /post_replacements/{id}.json` — Delete Post Replacement *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /post_replacements/{id}/approve.json` — Approve Post Replacement *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `PUT /post_replacements/{id}/reject.json` — Reject Post Replacement *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /post_replacements/{id}/promote.json` — Promote Post Replacement *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `id*` (integer)
- **Responses:** `201`:{post} · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `PUT /post_replacements/{id}/toggle_penalize.json` — Toggle Post Replacement Penalty *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `PUT /post_replacements/{id}/transfer.json` — Transfer Post Replacement *(auth)*
- **Notes:** You must have the "Approve Posts" permission.
- **Params:** `id*` (integer)
- **Body (form):** `new_post_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `412`:MessageErrorResponse

## Post Versions

### `GET /post_versions.json` — Post Versions Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[updater_name]` (string), `search[updater_id]` (integer), `search[post_id]` (integer), `search[start_id]` (integer), `search[rating]` (string[s,q,e]), `search[rating_changed]` (string[e,q,s,any]), `search[parent_id]` (integer), `search[parent_id_changed]` (boolean), `search[tags]` (string), `search[tags_removed]` (string), `search[tags_added]` (string), `search[locked_tags]` (string), `search[locked_tags_removed]` (string), `search[locked_tags_added]` (string), `search[reason]` (string), `search[description]` (string), `search[description_changed]` (boolean), `search[source_changed]` (boolean), `search[uploads]` (string[included,excluded,only])
- **Responses:** `200`:[PostVersion]

### `PUT /post_versions/{id}/hide.json` — Hide Post Version *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /post_versions/{id}/unhide.json` — Unhide Post Version *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /post_versions/{id}/undo.json` — Undo Post Version *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Uploads

### `GET /uploads.json` — Uploads Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[uploader_id]` (integer), `search[uploader_name]` (string), `search[source]` (string), `search[source_matches]` (string), `search[rating]` (string[s,q,e]), `search[parent_id]` (integer), `search[post_id]` (integer), `search[has_post]` (boolean), `search[post_tags_match]` (string), `search[status]` (string[completed,failed,processing,queued,pending]), `search[error_message]` (string), `search[backtrace]` (string), `search[tag_string]` (string)
- **Responses:** `200`:[Upload]

### `POST /uploads.json` — Upload Post *(auth)*
- **Body (multipart):** `upload[file]` (string), `upload[direct_url]` (string), `upload[source]` (string), `upload[tag_string]*` (string), `upload[rating]*` (string[s,q,e]), `upload[parent_id]` (integer), `upload[description]` (string), `upload[as_pending]` (boolean), `upload[locked_rating]` (boolean), `upload[locked_tags]` (string)
- **Responses:** `200`:{success,location,post_id,upload_id} · `403`:AccessDeniedResponse · `412`:oneOf({success:false,reason:"invalid",message},{success:false,reason:"duplicate",location,post_id})

### `GET /uploads/{id}.json` — Get Upload
- **Notes:** You must be the uploader, or Staff+. Can be polled while an upload is processing.
- **Params:** `id*` (integer)
- **Responses:** `200`:Upload · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Upload Karma Events

### `GET /upload_karma_events.json` — Upload Karma Events Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[user_id]` (integer), `search[user_name]` (string), `search[creator_id]` (integer), `search[creator_name]` (string), `search[post_id]` (integer), `search[reason]` (string[approved,unapproved,deleted,undeleted,replacement_penalty,replacement_penalty_reversed,…])
- **Responses:** `200`:[UploadKarmaEvent]

## Upload Whitelists

### `GET /upload_whitelists.json` — Upload Whitelists Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,domain,path,updated_at,created_at]), `search[domain]` (string), `search[path]` (string), `search[note]` (string), `search[reason]` (string)
- **Responses:** `200`:[UploadWhitelist]

### `POST /upload_whitelists.json` — Create Upload Whitelist *(auth)*
- **Notes:** You must be Admin+.
- **Body (form):** `upload_whitelist[allowed]*` (string), `upload_whitelist[domain]*` (string), `upload_whitelist[path]*` (string), `upload_whitelist[reason]` (string), `upload_whitelist[note]` (string), `upload_whitelist[hidden]` (boolean)
- **Responses:** `201`:UploadWhitelist · `403`:AccessDeniedResponse · `422`:{errors}

### `PATCH /upload_whitelists/{id}.json` — Update Upload Whitelist *(auth)*
- **Params:** `id*` (integer)
- **Body (form):** `upload_whitelist[allowed]` (string), `upload_whitelist[pattern]` (string), `upload_whitelist[reason]` (string), `upload_whitelist[note]` (string), `upload_whitelist[hidden]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /upload_whitelists/{id}.json` — Delete Upload Whitelist *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /upload_whitelists/is_allowed.json` — Check If URL Is Allowed *(auth)*
- **Params:** `url` (string)
- **Responses:** `200`:{url,domain,is_allowed,reason} · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

## IQDB

### `GET /iqdb_queries.json` — Query IQDB
- **Params:** `v1` (boolean), `search[score_cutoff]` (integer), `search[url]` (string), `search[post_id]` (integer), `search[hash]` (string)
- **Responses:** `200`:oneOf(`[IQDBResponseV2]` (default), `[IQDBResponse]` (deprecated `v1=true`)) · `400`:MessageErrorResponse · `403`:AccessDeniedResponse · `422`:MessageErrorResponse · `429`:MessageErrorResponse · `503`:MessageErrorResponse

### `POST /iqdb_queries.json` — Query IQDB
- **Params:** `v1` (boolean)
- **Body (multipart):** `search[file]` (string), `search[score_cutoff]` (integer), `search[url]` (string), `search[post_id]` (string), `search[hash]` (string)
- **Responses:** `200`:oneOf(`[IQDBResponseV2]` (default), `[IQDBResponse]` (deprecated `v1=true`)) · `400`:MessageErrorResponse · `403`:AccessDeniedResponse · `422`:MessageErrorResponse · `429`:MessageErrorResponse · `503`:MessageErrorResponse

## Notes

### `GET /notes.json` — Notes Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[body_matches]` (string), `search[is_active]` (boolean), `search[post_id]` (integer), `search[post_tags_match]` (string), `search[post_note_updater_id]` (integer), `search[post_note_updater_name]` (string), `search[creator_id]` (integer), `search[creator_name]` (string)
- **Responses:** `200`:[Note]

### `POST /notes.json` — Create Note *(auth)*
- **Body (form):** `note[post_id]*` (integer), `note[x]*` (integer), `note[y]*` (integer), `note[width]*` (integer), `note[height]*` (integer), `note[body]*` (string), `note[html_id]` (string)
- **Responses:** `201`:Note · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /notes/{id}.json` — Get Note
- **Params:** `id*` (integer)
- **Responses:** `200`:Note · `404`:NotFoundResponse

### `PATCH /notes/{id}.json` — Update Note *(auth)*
- **Params:** `id*` (integer)
- **Body (form):** `note[x]` (integer), `note[y]` (integer), `note[width]` (integer), `note[height]` (integer), `note[body]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /notes/{id}.json` — Delete Note *(auth)*
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /notes/{id}/revert.json` — Revert Note *(auth)*
- **Params:** `id*` (integer), `version_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

## Note Versions

### `GET /note_versions.json` — Note Versions Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[updater_id]` (integer), `search[updater_name]` (string), `search[post_id]` (integer), `search[note_id]` (integer), `search[is_active]` (boolean), `search[body_matches]` (string)
- **Responses:** `200`:[NoteVersion]

## Pools

### `GET /pools.json` — Pools Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,name,created_at,post_count]), `search[name_matches]` (string), `search[description_matches]` (string), `search[creator_id]` (integer), `search[creator_name]` (string), `search[category]` (string[collection,series]), `search[is_active]` (boolean)
- **Responses:** `200`:[Pool]

### `POST /pools.json` — Create Pool *(auth)*
- **Body (form):** `pool[name]*` (string), `pool[description]` (string), `pool[category]` (string[collection,series]), `pool[is_active]` (boolean), `pool[post_ids_string]` (string), `pool[post_ids][]` (array<integer>)
- **Responses:** `201`:Pool · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /pools/{id}.json` — Get Pool
- **Params:** `id*` (integer)
- **Responses:** `200`:Pool · `404`:NotFoundResponse

### `PATCH /pools/{id}.json` — Update Pool *(auth)*
- **Params:** `id*` (integer)
- **Body (form):** `pool[name]` (string), `pool[description]` (string), `pool[is_active]` (boolean), `pool[category]` (string[collection,series]), `pool[post_ids_string]` (string), `pool[post_ids][]` (array<integer>)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /pools/{id}.json` — Delete Pool *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /pools/{id}/revert.json` — Revert Pool *(auth)*
- **Params:** `id*` (integer), `version_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /pool_element.json` — Add Post To Pool *(auth)*
- **Body (form):** `pool_id` (integer), `pool_name` (string), `post_id*` (integer)
- **Responses:** `201`:Pool · `404`:NotFoundResponse

### `DELETE /pool_element.json` — Remove Post From Pool *(auth)*
- **Body (form):** `pool_id` (integer), `pool_name` (string), `post_id*` (integer)
- **Responses:** `204`(Success) · `404`:NotFoundResponse

### `GET /pool_element/recent.json` — Get Recent Pools *(auth)*
- **Body (form):** `pool_id` (integer), `pool_name` (string), `post_id*` (integer)
- **Responses:** `200`:[{id:string,name:string}]

## Pool Versions

### `GET /pool_versions.json` — Pool Versions Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[updater_id]` (integer), `search[updater_name]` (string), `search[pool_id]` (integer)
- **Responses:** `200`:[PoolVersion]

## Post Sets

### `GET /post_sets.json` — Post Sets Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,name,shortname,post_count,postcount,…]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[name]` (string), `search[shortname]` (string), `search[is_public]` (boolean), `search[post_id]` (integer), `search[maintainer_id]` (integer)
- **Responses:** `200`:[PostSet]

### `POST /post_sets.json` — Create Post Set *(auth)*
- **Body (form):** `post_set[name]*` (string), `post_set[shortname]*` (string), `post_set[description]` (string), `post_set[is_public]` (boolean), `post_set[transfer_on_delete]` (boolean)
- **Responses:** `201`:PostSet · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /post_sets/{id}.json` — Get Post Set
- **Notes:** You must be Moderator+ if the set is not public.
- **Params:** `id*` (integer)
- **Responses:** `200`:PostSet · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /post_sets/{id}.json` — Update Post Set *(auth)*
- **Notes:** You must be the owner of the set, or Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `post_set[name]` (string), `post_set[shortname]` (string), `post_set[description]` (string), `post_set[is_public]` (boolean), `post_set[transfer_on_delete]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /post_sets/{id}.json` — Delete Post Set *(auth)*
- **Notes:** You must be the owner of the set, or Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /post_sets/{id}/post_list.json` — Post Set Post List
- **Notes:** You must be Moderator+ if the set is not public.
- **Params:** `id*` (integer)
- **Responses:** `200`:PostSet · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /post_sets/{id}/update_posts.json` — Update Post Set Posts *(auth)*
- **Notes:** You must be the owner of the set, a maintainer (if public), or Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `post_set[post_ids_string]*` (string)
- **Responses:** `200`:PostSet · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /post_sets/{id}/add_posts.json` — Add Posts To Post Set *(auth)*
- **Notes:** You must be the owner of the set, a maintainer (if public), or Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `post_ids[]*` (array<integer>)
- **Responses:** `201`:PostSet · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /post_sets/{id}/remove_posts.json` — Remove Posts From Post Set *(auth)*
- **Notes:** You must be the owner of the set, a maintainer (if public), or Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `post_ids[]*` (array<integer>)
- **Responses:** `201`:PostSet · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /post_sets/for_select.json` — List Post Sets For Select *(auth)*
- **Notes:** You must be the owner of the set, a maintainer (if public), or Admin+.
- **Responses:** `200`:{Owned,Maintained} · `403`:AccessDeniedResponse · `422`:{errors}
