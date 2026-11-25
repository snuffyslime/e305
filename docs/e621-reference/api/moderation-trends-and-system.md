# e621 API Reference — Moderation, Trends, System & Staff Tools

> Source: `https://e621.wiki/openapi.yaml` (spec `81d8e3f`, `e621ng` commit `13366ed4d735ce5446c8d934fd00d0c5697591ec`) · Base URLs: `https://e621.net` / `https://e926.net`
> Shared conventions: `*` = required param/field · `limit` (`0..320`), `page` (`1..750`, `b<id>`, `a<id>`), `mode` (`basic`/`extended`/`thumbnail`), `v1` (deprecated). See [Schemas & Enums](schemas.md) and [API Guides](../guides.md).

**Groups:** [Bans](#bans) (2) · [IP Bans](#ip-bans) (3) · [Email Blacklists](#email-blacklists) (3) · [Mod Actions](#mod-actions) (2) · [Takedowns](#takedowns) (10) · [Edit Histories](#edit-histories) (2) · [Search Trends](#search-trends) (6) · [Search Trend Blacklists](#search-trend-blacklists) (4) · [Search Trend Hourlies](#search-trend-hourlies) (1) · [Vote Trends](#vote-trends) (1) · [Stats](#stats) (1) · [System](#system) (3) · [Exception Logs](#exception-logs) (2) · [Staff Files](#staff-files) (5) · [Staff IP Addrs](#staff-ip-addrs) (2) · [Staff Notes](#staff-notes) (6) · [Staff Users](#staff-users) (5) · [Staff Wikis](#staff-wikis) (8) · [Staff Wiki Refs](#staff-wiki-refs) (3) · [Staff Wiki Versions](#staff-wiki-versions) (2)

## Bans

### `GET /bans.json` — Bans Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,expires_at_desc]), `search[banner_id]` (string), `search[banner_name]` (string), `search[user_id]` (string), `search[user_name]` (string), `search[reason_matches]` (string), `search[expired]` (string)
- **Responses:** `200`:[Ban]

### `GET /bans/{id}.json` — Get Ban
- **Params:** `id*` (integer)
- **Responses:** `200`:Ban · `404`:NotFoundResponse

## IP Bans

### `GET /ip_bans.json` — IP Bans Index *(auth)*
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[banner_id]` (integer), `search[banner_name]` (string), `search[reason]` (string)
- **Responses:** `200`:[IPBan]

### `POST /ip_bans.json` — Create IP Ban *(auth)*
- **Notes:** You must be Admin+.
- **Body (form):** `ip_ban[ip_addr]*` (string), `ip_ban[reason]*` (string)
- **Responses:** `201`:IPBan · `403`:AccessDeniedResponse · `422`:{errors}

### `DELETE /ip_bans/{id}.json` — Delete IP Ban *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Email Blacklists

### `GET /email_blacklists.json` — Email Blacklists Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,reason,domain]), `search[domain]` (string), `search[reason]` (string)
- **Responses:** `200`:[EmailBlacklist]

### `POST /email_blacklists.json` — Create Email Blacklist *(auth)*
- **Notes:** You must be Admin+.
- **Body (form):** `email_blacklist[domain]*` (string), `email_blacklist[reason]*` (string)
- **Responses:** `201`:EmailBlacklist · `422`:{errors}

### `DELETE /email_blacklists/{id}.json` — Delete Email Blacklist *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Mod Actions

### `GET /mod_actions.json` — Mod Actions Index
- **Notes:** Some historical legacy actions remain for archival purposes (`created_positive_record`, `post_move_favorites`, `post_delete`, `post_replacement_accept`, etc.).
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[action]` (string[admin_user_delete,artist_delete,artist_page_rename,artist_page_lock,artist_page_unlock,artist_user_linked,…])
- **Responses:** `200`:[ModAction]

### `GET /mod_actions/{id}.json` — Get Mod Action
- **Params:** `id*` (integer)
- **Responses:** `200`:ModAction · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Takedowns

### `GET /takedowns.json` — Takedowns Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc,status,post_count]), `search[status]` (string), `search[source]` (string), `search[reason]` (string), `search[creator_id]` (integer), `search[creator_name]` (string), `search[reason_hidden]` (boolean), `search[instructions]` (string), `search[post_id]` (integer), `search[notes]` (string), `search[creator_logged_in]` (boolean), `search[email]` (string), `search[vericode]` (string)
- **Responses:** `200`:[Takedown]

### `POST /takedowns.json` — Create Takedown *(auth)*
- **Body (form):** `takedown[email]*` (string), `takedown[source]` (string), `takedown[instructions]` (string), `takedown[reason]*` (string), `takedown[post_ids][]` (array<integer>), `takedown[reason_hidden]` (boolean), `takedown[notes]` (string), `takedown[del_post_ids][]` (array<integer>), `takedown[status]` (string)
- **Responses:** `201`:Takedown · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /takedowns/{id}.json` — Get Takedown
- **Params:** `id*` (integer)
- **Responses:** `200`:Takedown · `404`:NotFoundResponse

### `PATCH /takedowns/{id}.json` — Update Takedown *(auth)*
- **Notes:** You must have the bd staff user flag.
- **Params:** `id*` (integer)
- **Body (form):** `takedown[notes]` (string), `takedown[reason_hidden]` (boolean), `takedown_posts` (string), `process_takedown` (boolean), `delete_reason` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /takedowns/{id}.json` — Delete Takedown *(auth)*
- **Notes:** You must have the bd staff user flag.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /takedowns/{id}/add_by_ids.json` — Add Posts To Takedown By IDs *(auth)*
- **Notes:** You must have the bd staff user flag.
- **Params:** `id*` (integer)
- **Body (form):** `post_ids*` (string)
- **Responses:** `200`:{added_count,added_post_ids} · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /takedowns/{id}/add_by_tags.json` — Add Posts To Takedown By Tags *(auth)*
- **Notes:** You must have the bd staff user flag.
- **Params:** `id*` (integer)
- **Body (form):** `post_tags*` (string)
- **Responses:** `200`:{added_count,added_post_ids} · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /takedowns/{id}/count_matching_posts.json` — Count Matching Posts *(auth)*
- **Notes:** You must have the bd staff user flag. Deleted posts are not counted.
- **Params:** `id*` (integer)
- **Body (form):** `post_tags*` (string)
- **Responses:** `200`:{matched_post_count} · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /takedowns/{id}/remove_by_ids.json` — Remove Posts From Takedown By IDs *(auth)*
- **Notes:** You must have the bd staff user flag.
- **Params:** `id*` (integer)
- **Body (form):** `post_ids*` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /takedowns/{id}/clear_posts.json` — Clear Posts *(auth)*
- **Notes:** You must have the bd staff user flag. Removes all posts from the takedown.
- **Params:** `id*` (integer)
- **Responses:** `200`:{removed_count} · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Edit Histories

### `GET /edit_histories.json` — Edit Histories Index *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[body_matches]` (string), `search[subject_matches]` (string), `search[versionable_type]` (string[Blip,Comment,ForumPost]), `search[versionable_id]` (integer), `search[editor_id]` (integer), `search[editor_name]` (string)
- **Responses:** `200`:[EditHistory] · `403`:AccessDeniedResponse

### `GET /edit_histories/{id}.json` — Get Edit History *(auth)*
- **Notes:** You must be Moderator+.
- **Params:** `id*` (integer), `type*` (string[Blip,Comment,ForumPost])
- **Responses:** `200`:[EditHistory] · `403`:AccessDeniedResponse

## Search Trends

### `GET /search_trends.json` — Search Trends Index
- **Params:** `day` (string), `limit` (integer), `page` (string)
- **Responses:** `200`:[SearchTrend]

### `GET /search_trends/rising.json` — List Rising Search Trends
- **Responses:** `200`:[RisingSearchTrend]

### `GET /search_trends/track.json` — Search Trends Track
- **Params:** `tag` (string)
- **Responses:** `200`:object

### `POST /search_trends/clear_cache.json` — Clear Search Trends Cache *(auth)*
- **Notes:** You must be Admin+.
- **Responses:** `200`:MessageSuccessResponse · `403`:AccessDeniedResponse

### `POST /search_trends/update_settings.json` — Update Search Trends Settings *(auth)*
- **Notes:** You must be Admin+.
- **Body (form):** `search_trend_settings[trends_enabled]` (boolean), `search_trend_settings[trends_displayed]` (boolean), `search_trend_settings[trends_min_today]` (integer), `search_trend_settings[trends_min_delta]` (integer), `search_trend_settings[trends_min_ratio]` (number), `search_trend_settings[trends_ip_limit]` (integer), `search_trend_settings[trends_ip_window]` (integer), `search_trend_settings[trends_tag_limit]` (integer), `search_trend_settings[trends_tag_window]` (integer)
- **Responses:** `200`:MessageSuccessResponse · `403`:AccessDeniedResponse

### `DELETE /search_trends/{id}/purge.json` — Purge Search Trends *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `200`:{deleted_count} · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Search Trend Blacklists

### `GET /search_trend_blacklists.json` — Search Trend Blacklists Index *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `limit` (integer), `page` (string), `search[order]` (string[id_asc,id_desc]), `tag` (string), `reason` (string)
- **Responses:** `200`:[SearchTrendBlacklist] · `403`:AccessDeniedResponse

### `POST /search_trend_blacklists.json` — Create Search Trend Blacklist *(auth)*
- **Notes:** You must be Admin+.
- **Body (form):** `search_trend_blacklist[tag]*` (string), `search_trend_blacklist[reason]*` (string)
- **Responses:** `201`:SearchTrendBlacklist · `403`:AccessDeniedResponse · `422`:{errors}

### `PATCH /search_trend_blacklists/{id}.json` — Update Search Trend Blacklist *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `search_trend_blacklist[tag]` (string), `search_trend_blacklist[reason]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `422`:{errors}

### `DELETE /search_trend_blacklists/{id}.json` — Delete Search Trend Blacklist *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Search Trend Hourlies

### `GET /search_trend_hourlies.json` — Search Trend Hourlies Index *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `limit` (integer), `page` (string), `search[name_matches]` (string), `hour` (string)
- **Responses:** `200`:[SearchTrendHourly] · `403`:AccessDeniedResponse

## Vote Trends

### `GET /staff/vote_trends.json` — Get Vote Trends *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `limit` (integer), `user*` (string|integer), `disable_vote_normality` (integer), `threshold` (integer), `duration` (integer)
- **Responses:** `200`:[Tag|VoteTrendMetatag|VoteTrendUploader|array<integer>]

## Stats

### `GET /stats.json` — Get Site Stats
- **Responses:** `200`:Stats

## System

### `GET /db_exports.json` — Get DB Exports
- **Responses:** `200`:[DBExport]

### `GET /health` — Get health
- **Responses:** `200`:text/plain

### `GET /status.json` — Get status
- **Responses:** `200`:{status,timestamp}

## Exception Logs

### `GET /staff/exceptions.json` — Get Exception Logs *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `limit` (integer), `page` (string), `search[order]` (string[id_asc,id_desc]), `search[id]` (string|integer), `search[user_name]` (string), `search[code]` (string), `search[commit]` (string), `search[class_name]` (string), `search[without_class_name]` (string)
- **Responses:** `200`:[ExceptionLog]

### `GET /staff/exceptions/{id}.json` — Get Exception Log *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `200`:ExceptionLog

## Staff Files

### `GET /staff/files.json` — Staff Files Index *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,original_filename,time]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[original_filename]` (string), `search[file_ext]` (string)
- **Responses:** `200`:[StaffFile] · `403`:AccessDeniedResponse

### `POST /staff/files.json` — Create Staff File *(auth)*
- **Notes:** You must be Staff+
- **Body (multipart):** `staff_file[file]*` (string), `staff_file[title]` (string), `staff_file[description]` (string)
- **Responses:** `201`:StaffFile · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /staff/files/{id}.json` — Get Staff File *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `200`:StaffFile · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /staff/files/{id}.json` — Update Staff File *(auth)*
- **Notes:** You must be Admin+ if you did not create the file, else Staff+
- **Params:** `id*` (integer)
- **Body (form):** `staff_file[title]` (string), `staff_file[description]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /staff/files/{id}.json` — Delete Staff File *(auth)*
- **Notes:** You must be Admin+ if you did not create the file, else Staff+
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Staff IP Addrs

### `GET /staff/ip_addrs.json` — Staff IP Addrs Index *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `search[with_history]` (boolean), `search[user_id]` (string), `search[user_name]` (string), `search[ip_addr]` (string), `search[add_ip_mask]` (boolean)
- **Responses:** `200`:[StaffIPAddrUserListing|StaffIPAddrIPListing] · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /staff/ip_addrs/export.json` — Staff IP Addrs Export *(auth)*
- **Notes:** You must be Admin+. Nothing will be returned if one of the `user_id`/`user_name` search options is not specified.
- **Params:** `search[with_history]` (boolean), `search[user_id]` (string), `search[user_name]` (string), `search[ip_addr]` (string), `search[add_ip_mask]` (boolean)
- **Responses:** `200`:[string] · `403`:AccessDeniedResponse · `422`:{errors}

## Staff Notes

### `GET /staff_notes.json` — Staff Notes Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[updater_id]` (integer), `search[updater_name]` (string), `search[user_id]` (integer), `search[user_name]` (string), `search[body_matches]` (string), `search[without_system_user]` (boolean), `search[include_deleted]` (boolean)
- **Responses:** `200`:[StaffNote]

### `POST /staff_notes.json` — Create Staff Note *(auth)*
- **Body (form):** `staff_note[body]*` (string)
- **Responses:** `201`:StaffNote · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `GET /staff_notes/{id}.json` — Get Staff Note
- **Params:** `id*` (integer)
- **Responses:** `200`:StaffNote · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /staff_notes/{id}.json` — Update Staff Note *(auth)*
- **Notes:** You must be the creator or Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `staff_note[body]` (string)
- **Responses:** `200`:StaffNote · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `PUT /staff_notes/{id}/delete.json` — Delete Staff Note *(auth)*
- **Notes:** You must be the creator or Admin+.
- **Params:** `id*` (integer)
- **Responses:** `201`:StaffNote · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /staff_notes/{id}/undelete.json` — Undelete Staff Note *(auth)*
- **Notes:** You must be the creator or Admin+.
- **Params:** `id*` (integer)
- **Responses:** `201`:StaffNote · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Staff Users

### `GET /staff/users/alt_list.json` — Get Alt List *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `page` (integer)
- **Responses:** `200`:[integer|array<integer>]

### `PATCH /staff/users/{id}.json` — Admin Edit User *(auth)*
- **Notes:** You must be Admin+. If editing an Admin+, you must be Owner+.
- **Params:** `id*` (integer)
- **Body (form):** `user[verified]` (boolean), `user[level]` (integer[0,10,20,30,40,50,…]), `user[name]` (string), `user[profile_about]` (string), `user[profile_artinfo]` (string), `user[base_upload_limit]` (integer), `user[enable_privacy_mode]` (boolean), `user[email]` (string), `user[can_approve_posts]` (boolean), `user[can_upload_free]` (boolean), `user[no_flagging]` (boolean), `user[replacements_beta]` (boolean), `user[oauth_applications_beta]` (boolean), `user[custom_title]` (string), `user[tag_warden]` (boolean), `user[raised_favorite_limit]` (boolean)
- **Responses:** `302`(Success, redirects to user) · `400`:MessageErrorResponse · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /staff/users/{id}/anonymize_confirm` — Anonymize User *(auth)*
- **Notes:** You must have the bd staff user flag. Cannot be used on staff. Requires browser authentication and hourly reauthentication.
- **Params:** `id*` (integer)
- **Responses:** `302`(Redirect) · `404`:NotFoundResponse

### `POST /staff/users/{id}/totp_reset` — Reset User TOTP *(auth)*
- **Notes:** You must be Admin+. Must have bd staff flag if target is Staff+. Requires browser authentication and hourly reauthentication.
- **Params:** `id*` (integer)
- **Responses:** `302`(Redirect) · `404`:NotFoundResponse

### `POST /staff/users/{id}/update_blacklist` — Staff Update User Blacklist *(auth)*
- **Params:** `id*` (integer)
- **Body (form):** `user[blacklisted_tags]*` (string)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Staff Wikis

### `GET /staff/wikis.json` — Staff Wikis Index *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,title]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[title]` (string), `search[body_matches]` (string), `search[editor_id]` (integer)
- **Responses:** `200`:[StaffWiki] · `403`:AccessDeniedResponse

### `POST /staff/wikis.json` — Create Staff Wiki *(auth)*
- **Notes:** You must be Staff+
- **Body (form):** `staff_wiki[title]*` (string), `staff_wiki[body]` (string), `staff_wiki[related_type]` (string[User,Artist,StaffWiki]), `staff_wiki[related_id]` (integer)
- **Responses:** `201`:StaffWiki · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /staff/wikis/{id}.json` — Get Staff Wiki *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `200`:StaffWiki · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /staff/wikis/{id}.json` — Update Staff Wiki *(auth)*
- **Notes:** You must be Staff+
- **Params:** `id*` (integer)
- **Body (form):** `staff_wiki[title]` (string), `staff_wiki[body]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /staff/wikis/{id}.json` — Delete Staff Wiki *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/wikis/{id}/claim.json` — Claim Staff Wiki *(auth)*
- **Notes:** You must be Staff+
- **Params:** `id*` (integer)
- **Responses:** `201`:StaffWiki · `403`:AccessDeniedResponse · `422`:{errors}

### `POST /staff/wikis/{id}/unclaim.json` — Unclaim Staff Wiki *(auth)*
- **Notes:** You must be Staff+
- **Params:** `id*` (integer)
- **Responses:** `201`:StaffWiki · `403`:AccessDeniedResponse · `422`:{errors}

### `PUT /staff/wikis/{id}/revert.json` — Revert Staff Wiki *(auth)*
- **Params:** `id*` (integer), `version_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

## Staff Wiki Refs

### `POST /staff/wikis/{id}/references` — Create Staff Wiki Ref *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Body (form):** `staff_wiki_ref[related_type]*` (string[User,Artist,StaffWiki]), `staff_wiki_ref[related_id]*` (integer)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `DELETE /staff/wikis/{wiki_id}/references/{id}` — Delete Staff Wiki Ref *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer), `wiki_id*` (integer)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /staff/wikis/{id}/references/bulk_create` — Bulk Create Staff Wiki Ref *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Body (form):** `urls*` (string)
- **Responses:** `302`(Redirect) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Staff Wiki Versions

### `GET /staff/wiki_versions.json` — Staff Wiki Versions Index *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,title]), `search[updater_id]` (integer), `search[updater_name]` (string), `search[staff_wiki_id]` (integer), `search[title]` (string), `search[body]` (string)
- **Responses:** `200`:[StaffWikiVersion] · `403`:AccessDeniedResponse

### `GET /staff/wiki_versions/{id}.json` — Get Staff Wiki Version *(auth)*
- **Notes:** You must be Staff+.
- **Params:** `id*` (integer)
- **Responses:** `200`:StaffWikiVersion · `403`:AccessDeniedResponse · `404`:NotFoundResponse
