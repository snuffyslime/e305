# e621 API Reference — Tags, Artists, Wiki & DText

> Source: `https://e621.wiki/openapi.yaml` (spec `81d8e3f`, `e621ng` commit `13366ed4d735ce5446c8d934fd00d0c5697591ec`) · Base URLs: `https://e621.net` / `https://e926.net`
> Shared conventions: `*` = required param/field · `limit` (`0..320`), `page` (`1..750`, `b<id>`, `a<id>`), `mode` (`basic`/`extended`/`thumbnail`), `v1` (deprecated). See [Schemas & Enums](schemas.md) and [API Guides](../guides.md).

**Groups:** [Tags](#tags) (7) · [Tag Aliases](#tag-aliases) (7) · [Tag Implications](#tag-implications) (7) · [Tag Subscriptions](#tag-subscriptions) (3) · [Tag Type Versions](#tag-type-versions) (1) · [Related Tags](#related-tags) (1) · [Bulk Update Requests](#bulk-update-requests) (6) · [Artists](#artists) (6) · [Artist URLs](#artist-urls) (1) · [Artist Versions](#artist-versions) (1) · [Avoid Postings](#avoid-postings) (7) · [Avoid Posting Versions](#avoid-posting-versions) (1) · [Wiki Pages](#wiki-pages) (6) · [Wiki Page Versions](#wiki-page-versions) (2) · [Help Pages](#help-pages) (6) · [DText](#dtext) (1)

## Tags

### `GET /tags.json` — Tags Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,name,date,count,similarity]), `search[fuzzy_name_matches]` (string), `search[name_matches]` (string), `search[name]` (string), `search[category]` (integer[0,1,2,3,4,5,…]), `search[hide_empty]` (boolean), `search[has_wiki]` (boolean), `search[has_artist]` (boolean)
- **Responses:** `200`:[Tag]

### `GET /tags/{id}.json` — Get Tag
- **Params:** `id*` (integer|string)
- **Responses:** `200`:Tag · `404`:NotFoundResponse

### `PATCH /tags/{id}.json` — Update Tag *(auth)*
- **Notes:** Must be Admin+ if the tag is locked or post count is >100.
- **Params:** `id*` (integer)
- **Body (form):** `tag[category]` (integer[0,1,2,3,4,5,…]), `tag[is_locked]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /tags/{id}.json` — Delete Tag *(auth)*
- **Notes:** You must have the bd staff user flag.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `302`(Failure) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `GET /tags/{id}/correction.json` — Get Tag Correction
- **Params:** `id*` (integer)
- **Responses:** `200`:TagCorrection · `404`:NotFoundResponse

### `POST /tags/{id}/correction.json` — Correct Tag *(auth)*
- **Notes:** You must be Staff+. `commit=Fix` must be set.
- **Params:** `id*` (integer)
- **Body (form):** `commit*` (string[Fix])
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /tags/preview.json` — Preview Tags *(auth)*
- **Body (form):** `tags*` (string)
- **Responses:** `200`:[TagPreview] · `403`:AccessDeniedResponse

## Tag Aliases

### `GET /tag_aliases.json` — Tag Aliases Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,created_at,updated_at,name,tag_count,…]), `search[name_matches]` (string), `search[antecedent_name]` (string), `search[consequent_name]` (string), `search[status]` (string[active,deleted,processing,queued,retired,pending]|string), `search[antecedent_tag_category]` (integer[0,1,2,3,4,5,…]), `search[consequent_tag_category]` (integer[0,1,2,3,4,5,…]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[approver_id]` (integer), `search[approver_name]` (string)
- **Responses:** `200`:[TagAlias]

### `GET /tag_aliases/{id}.json` — Get Tag Alias
- **Params:** `id*` (integer)
- **Responses:** `200`:TagAlias · `404`:NotFoundResponse

### `PATCH /tag_aliases/{id}.json` — Update Tag Alias *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `tag_alias[antecedent_name]` (string), `tag_alias[consequent_name]` (string), `tag_alias[forum_topic_id]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /tag_aliases/{id}.json` — Reject Tag Alias *(auth)*
- **Notes:** You must be the creator of the request (if pending), or Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /tag_aliases/{id}/approve.json` — Approve Tag Alias *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /tag_aliases/{id}/undo.json` — Undo Tag Alias *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /tag_alias_requests.json` — Create Tag Alias *(auth)*
- **Notes:** Errors will result in a 406 with no information.
- **Body (form):** `tag_alias_request[antecedent_name]*` (string), `tag_alias_request[consequent_name]*` (string), `tag_alias_request[reason]*` (string), `tag_alias_request[skip_forum]` (boolean)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `406`(Failure)

## Tag Implications

### `GET /tag_implications.json` — Tag Implications Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,created_at,updated_at,name,tag_count,…]), `search[name_matches]` (string), `search[antecedent_name]` (string), `search[consequent_name]` (string), `search[status]` (string[active,deleted,processing,queued,retired,pending]|string), `search[antecedent_tag_category]` (integer[0,1,2,3,4,5,…]), `search[consequent_tag_category]` (integer[0,1,2,3,4,5,…]), `search[creator_id]` (integer), `search[creator_name]` (string), `search[approver_id]` (integer), `search[approver_name]` (string)
- **Responses:** `200`:[TagImplication]

### `GET /tag_implications/{id}.json` — Get Tag Implication
- **Params:** `id*` (integer)
- **Responses:** `200`:TagImplication · `404`:NotFoundResponse

### `PATCH /tag_implications/{id}.json` — Update Tag Implication *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `tag_implication[antecedent_name]` (string), `tag_implication[consequent_name]` (string), `tag_implication[forum_topic_id]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /tag_implications/{id}.json` — Reject Tag Implication *(auth)*
- **Notes:** You must be the creator of the request (if pending), or Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /tag_implications/{id}/approve.json` — Approve Tag Implication *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /tag_implications/{id}/undo.json` — Undo Tag Implication *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `POST /tag_implication_requests.json` — Create Tag Implication *(auth)*
- **Notes:** Errors will result in a 406 with no information.
- **Body (form):** `tag_implication_request[antecedent_name]*` (string), `tag_implication_request[consequent_name]*` (string), `tag_implication_request[reason]*` (string), `tag_implication_request[skip_forum]` (boolean)
- **Responses:** `302`(Success) · `403`:AccessDeniedResponse · `406`(Failure)

## Tag Subscriptions

### `GET /tag_subscriptions.json` — List Tag Subscriptions *(auth)*
- **Notes:** Lists the current user's tag subscriptions, ordered by tag name.
- **Responses:** `200`:[TagSubscription] · `403`:AccessDeniedResponse

### `POST /tag_subscriptions.json` — Create Tag Subscriptions *(auth)*
- **Notes:** Subscribes to one or more tags, following aliases. Users can subscribe to up to 500 tags. Subscribed tags can be searched with the `search:subscriptions` metatag.
- **Body (form):** `tag_name` (string), `tag_names` (string)
- **Responses:** `200`:{added,skipped} · `403`:AccessDeniedResponse · `422`:MessageErrorResponse

### `DELETE /tag_subscriptions/{id}.json` — Delete Tag Subscription *(auth)*
- **Notes:** You must be the owner of the tag subscription.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Tag Type Versions

### `GET /tag_type_versions.json` — Tag Type Versions Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[tag]` (string), `search[user_id]` (string), `search[user_name]` (string)
- **Responses:** `200`:[TagTypeVersion]

## Related Tags

### `POST /related_tag/bulk.json` — List Bulk Related Tags *(auth)*
- **Body (form):** `query` (string), `category_id` (integer[0,1,2,3,4,5,…])
- **Responses:** `200`:TagWithCount · `403`:AccessDeniedResponse

## Bulk Update Requests

### `GET /bulk_update_requests.json` — Bulk Update Requests Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,status_desc,updated_at_desc,updated_at_asc,score_desc,…]), `search[user_id]` (integer), `search[user_name]` (string), `search[approver_id]` (integer), `search[approver_name]` (string), `search[forum_topic_id]` (integer), `search[forum_post_id]` (integer), `search[status]` (string[approved,rejected,pending]), `search[title_matches]` (string), `search[script_matches]` (string)
- **Responses:** `200`:[BulkUpdateRequest]

### `POST /bulk_update_requests.json` — Create Bulk Update Request *(auth)*
- **Body (form):** `bulk_update_request[script]*` (string), `bulk_update_request[title]*` (string), `bulk_update_request[reason]*` (string), `bulk_update_request[forum_topic_id]` (integer), `bulk_update_request[skip_forum]` (boolean)
- **Responses:** `201`:BulkUpdateRequest · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /bulk_update_requests/{id}.json` — Get Bulk Update Request
- **Params:** `id*` (integer)
- **Responses:** `200`:BulkUpdateRequest · `404`:NotFoundResponse

### `PATCH /bulk_update_requests/{id}.json` — Update Bulk Update Request *(auth)*
- **Notes:** You must be the creator of the BUR, or Admin+.
- **Params:** `id*` (integer)
- **Body (form):** `bulk_update_request[script]` (string), `bulk_update_request[forum_topic_id]` (string), `bulk_update_request[forum_post_id]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /bulk_update_requests/{id}.json` — Reject Bulk Update Request *(auth)*
- **Notes:** You must be the creator of the BUR, or Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `POST /bulk_update_requests/{id}/approve.json` — Approve Bulk Update Request
- **Notes:** Must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Artists

### `GET /artists.json` — Artists Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,updated_at,name,post_count]), `search[name]` (string), `search[group_name]` (string), `search[any_other_name_like]` (string), `search[any_name_matches]` (string), `search[any_name_or_url_matches]` (string), `search[url_matches]` (string), `search[creator_name]` (string), `search[creator_id]` (integer), `search[has_tag]` (boolean), `search[is_linked]` (string), `search[linked_user_id]` (integer), `search[linked_user_name]` (string)
- **Responses:** `200`:[Artist]

### `POST /artists.json` — Create Artist *(auth)*
- **Notes:** `other_names` & `urls` are silently truncated to 25 entries. `notes` is silently truncated to the wiki page limit (250,000). Individual `other_names` are silently truncated to 100 characters. Individual `urls` cannot be longer than 512 characters.
- **Body (form):** `artist[name]*` (string), `artist[other_names][]` (array<string>), `artist[other_names_string]` (string), `artist[url_string]` (string), `artist[notes]` (string), `artist[group_name]` (string), `artist[linked_user_id]` (integer), `artist[is_locked]` (boolean)
- **Responses:** `201`:Artist · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /artists/{idOrName}.json` — Get Artist
- **Params:** `idOrName*` (integer|string)
- **Responses:** `200`:Artist · `404`:NotFoundResponse

### `PATCH /artists/{idOrName}.json` — Update Artist *(auth)*
- **Notes:** If an artist is locked, you must be Staff+ to edit them. `other_names` & `urls` are silently truncated to 25 entries. `notes` is silently truncated to the wiki page limit (250,000). Individual `other_names` are silently truncated to 100 characters. Individual `urls` cannot be longer than 512 characters. If an artist is on the avoid posting list, you must have the bd staff user flag to edit name, other_names, or group_name.
- **Params:** `idOrName*` (integer|string)
- **Body (form):** `artist[name]` (string), `artist[other_names][]` (array<string>), `artist[other_names_string]` (string), `artist[url_string]` (string), `artist[notes]` (string), `artist[group_name]` (string), `artist[linked_user_id]` (integer), `artist[is_locked]` (boolean)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /artists/{idOrName}.json` — Delete Artist *(auth)*
- **Notes:** You must be an Admin+ to delete an artist.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /artists/{idOrName}/revert.json` — Revert Artist *(auth)*
- **Notes:** If an artist is locked, you must be Staff+ to revert them.
- **Params:** `idOrName*` (integer|string), `version_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:AccessDeniedResponse

## Artist URLs

### `GET /artist_urls.json` — Artist URLs Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id,id_asc,id_desc,artist_id,artist_id_asc,artist_id_desc,…]), `search[artist_name]` (string), `search[artist_id]` (string), `search[is_active]` (boolean), `search[url]` (string), `search[normalized_url]` (string), `search[artist]` (object), `search[url_matches]` (string), `search[normalized_url_matches]` (string)
- **Responses:** `200`:[ArtistURL]

## Artist Versions

### `GET /artist_versions.json` — Artist Versions Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc,name]), `search[name]` (string), `search[artist_id]` (string), `search[updater_name]` (string), `search[updater_id]` (string)
- **Responses:** `200`:[ArtistVersion]

## Avoid Postings

### `GET /avoid_postings.json` — Avoid Posting Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[creator_name]` (string), `search[creator_id]` (string), `search[any_name_matches]` (string), `search[artist_name]` (string), `search[artist_id]` (string), `search[any_other_name_matches]` (string), `search[details]` (string), `search[staff_notes]` (string), `search[is_active]` (boolean)
- **Responses:** `200`:[AvoidPosting]

### `POST /avoid_postings.json` — Create Avoid Posting *(auth)*
- **Notes:** Must have the bd staff user flag.
- **Body (form):** `avoid_posting[details]` (string), `avoid_posting[staff_notes]` (string), `avoid_posting[is_active]` (boolean), `avoid_posting[artist_attributes][name]*` (string), `avoid_posting[artist_attributes][other_names_string]` (string), `avoid_posting[artist_attributes][other_names][]` (array<string>), `avoid_posting[artist_attributes][group_name]` (string), `avoid_posting[artist_attributes][linked_user_id]` (integer)
- **Responses:** `201`:AvoidPosting · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /avoid_postings/{idOrName}.json` — Get Avoid Posting
- **Params:** `idOrName*` (integer|string)
- **Responses:** `200`:AvoidPosting · `404`:NotFoundResponse

### `PATCH /avoid_postings/{idOrName}.json` — Update Avoid Posting *(auth)*
- **Notes:** Must have the bd staff user flag.
- **Params:** `idOrName*` (integer|string)
- **Body (form):** `avoid_posting[details]` (string), `avoid_posting[staff_notes]` (string), `avoid_posting[is_active]` (boolean), `avoid_posting[artist_attributes][name]` (string), `avoid_posting[artist_attributes][other_names_string]` (string), `avoid_posting[artist_attributes][other_names][]` (array<string>), `avoid_posting[artist_attributes][group_name]` (string), `avoid_posting[artist_attributes][linked_user_id]` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /avoid_postings/{idOrName}.json` — Destroy Avoid Posting *(auth)*
- **Notes:** Must have the bd staff user flag.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /avoid_postings/{idOrName}/delete.json` — Delete Avoid Posting *(auth)*
- **Notes:** Soft deletion. Must have the bd staff user flag.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /avoid_postings/{idOrName}/undelete.json` — Undelete Avoid Posting *(auth)*
- **Notes:** Must have the bd staff user flag.
- **Params:** `idOrName*` (integer|string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## Avoid Posting Versions

### `GET /avoid_posting_versions.json` — Avoid Posting Versions Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[updater_name]` (string), `search[updater_id]` (string), `search[any_name_matches]` (string), `search[artist_name]` (string), `search[artist_id]` (string), `search[any_other_name_matches]` (string), `search[group_name]` (string), `search[is_active]` (boolean)
- **Responses:** `200`:[AvoidPostingVersion]

## Wiki Pages

### `GET /wiki_pages.json` — Wiki Pages Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[order]` (string[id_asc,id_desc,title,post_count]), `search[title]` (string), `search[title_matches]` (string), `search[body_matches]` (string), `search[other_names_match]` (string), `search[creator_id]` (integer), `search[creator_name]` (string), `search[parent]` (string), `search[other_names_present]` (boolean), `search[is_locked]` (boolean), `search[is_deleted]` (boolean)
- **Responses:** `200`:[WikiPage]

### `POST /wiki_pages.json` — Create Wiki Page *(auth)*
- **Body (form):** `wiki_page[title]*` (string), `wiki_page[body]*` (string), `wiki_page[edit_reason]` (string), `wiki_page[parent]` (string), `wiki_page[is_locked]` (boolean), `wiki_page[is_deleted]` (boolean), `wiki_page[skip_secondary_validations]` (boolean), `wiki_page[featured_posts_string]` (string)
- **Responses:** `201`:WikiPage · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /wiki_pages/{id}.json` — Get Wiki Page
- **Params:** `id*` (integer|string)
- **Responses:** `200`:WikiPage · `404`:NotFoundResponse

### `PATCH /wiki_pages/{id}.json` — Update Wiki Page *(auth)*
- **Notes:** You must be Staff+ if the wiki page is locked.
- **Params:** `id*` (integer)
- **Body (form):** `wiki_page[body]` (string), `wiki_page[edit_reason]` (string), `wiki_page[parent]` (string), `wiki_page[title]` (string), `wiki_page[is_locked]` (boolean), `wiki_page[is_deleted]` (boolean), `wiki_page[skip_secondary_validations]` (boolean), `wiki_page[featured_posts_string]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /wiki_pages/{id}.json` — Delete Wiki Page *(auth)*
- **Notes:** You must be Admin+
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PUT /wiki_pages/{id}/revert.json` — Revert Wiki Page *(auth)*
- **Params:** `id*` (integer), `version_id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

## Wiki Page Versions

### `GET /wiki_page_versions.json` — Wiki Page Versions Index
- **Params:** `limit` (integer), `page` (string), `search[id]` (string|integer), `search[ip_addr]` (string), `search[order]` (string[id_asc,id_desc]), `search[updater_id]` (integer), `search[updater_name]` (string), `search[wiki_page_id]` (integer), `search[title]` (string), `search[body]` (string), `search[is_locked]` (boolean), `search[is_deleted]` (boolean)
- **Responses:** `200`:[WikiPageVersion]

### `GET /wiki_page_versions/{id}.json` — Get Wiki Page Version
- **Params:** `id*` (integer)
- **Responses:** `200`:WikiPageVersion · `404`:NotFoundResponse

## Help Pages

### `GET /help.json` — Get Landing Help Page
- **Responses:** `200`:HelpPage · `404`:NotFoundResponse

### `POST /help.json` — Create Help Page *(auth)*
- **Notes:** You must be Admin+.
- **Body (form):** `help_page[name]*` (string), `help_page[wiki_page]*` (string), `help_page[related]` (string), `help_page[title]` (string)
- **Responses:** `201`:HelpPage · `403`:AccessDeniedResponse · `422`:{errors}

### `GET /help/list.json` — Help Pages Index
- **Responses:** `200`:[HelpPage]

### `GET /help/{id}.json` — Get Help Page
- **Params:** `id*` (integer|string)
- **Responses:** `200`:HelpPage · `403`:AccessDeniedResponse · `404`:NotFoundResponse

### `PATCH /help/{id}.json` — Update Help Page *(auth)*
- **Notes:** You must be Admin+
- **Params:** `id*` (integer)
- **Body (form):** `help_page[name]` (string), `help_page[wiki_page]` (string), `help_page[related]` (string), `help_page[title]` (string)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse · `422`:{errors}

### `DELETE /help/{id}.json` — Delete Help Page *(auth)*
- **Notes:** You must be Admin+.
- **Params:** `id*` (integer)
- **Responses:** `204`(Success) · `403`:AccessDeniedResponse · `404`:NotFoundResponse

## DText

### `POST /dtext_preview.json` — Preview DText *(auth)*
- **Notes:** Limited to 20 requests per minute.
- **Body (form):** `body*` (string), `allow_color` (boolean)
- **Responses:** `200`:DTextResponse · `403`:AccessDeniedResponse · `413`:MessageErrorResponse · `429`:MessageErrorResponse
