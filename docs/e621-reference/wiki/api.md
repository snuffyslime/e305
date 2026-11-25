# Official e621 API Wiki (`e621:api`)

> **Source:** [e621:api](https://e621.net/wiki_pages/show_or_new?title=e621:api)  
> **Last Updated (e621):** `2026-07-27T18:00:44.298-04:00`

> **Note from e621:** The official wiki notes that its inline endpoint examples are not actively maintained and points developers to the community-maintained OpenAPI specification at `https://e621.wiki/openapi.yaml` (fully documented in [`../api/`](../README.md#complete-openapi-endpoint-reference-357-endpoints)).

## Source Code & Data Exports

- **e621ng source code** (Ruby on Rails fork of Danbooru, open-sourced March 5, 2020): https://github.com/e621ng/e621ng
- **Original Danbooru source code:** https://github.com/danbooru/danbooru
- **Site changelog:** https://e621.net/forum_topics/13631
- **Daily Database Exports** (use for bulk/tens-of-thousands lookups instead of crawling): https://e621.net/db_export/

## API Fundamentals

- **HTTP Methods:** `GET` (read), `POST` (create), `PATCH` / `PUT` (update), `DELETE` (delete).
- **Encoding:** `application/x-www-form-urlencoded` for standard requests; `multipart/form-data` when uploading files.
- **User-Agent (Required):** Non-empty descriptive header including project name, version, and e621 username, e.g. `MyProject/1.0 (by username on e621)`.
  - Never impersonate a browser User-Agent (will be blocked).
  - Default HTTP library user agents are usually blocked.
  - When custom headers cannot be set (userscripts/extensions), pass `_client=<user-agent>` as a query parameter.
- **Authorization:**
  - Generate an API key in **Account → My profile → Manage API Keys**.
  - Preferred: `Authorization: Basic base64(username:api_key)`.
  - Fallback: `login=<username>&api_key=<api_key>` in query/body.
- **Rate Limiting:**
  - Hard cap of **2 requests/second** across e621/e926 (returns `503` when exceeded).
  - **Best practice:** stay at or below **1 request/second** sustained.
- **CORS:** Allows simple cross-origin requests (`GET` and `POST`), not `PATCH`/`PUT`/`DELETE`.

## HTTP Status Codes

| Status Code | Meaning |
| --- | --- |
| `200 OK` | Request succeeded |
| `204 No Content` | Request succeeded with no body (common on `DELETE`) |
| `400 Bad Request` | Feature unavailable (e.g., IQDB disabled) or malformed request |
| `401 Unauthorized` | Invalid username/API key |
| `403 Forbidden` | Access denied, or missing `User-Agent` |
| `404 Not Found` | Resource not found |
| `405 Method Not Allowed` | Wrong HTTP verb (try switching `POST` / `PATCH` / `PUT`) |
| `406 Not Acceptable` | Unsupported format (most routes only support `.json` and HTML) |
| `410 Gone` | Invalid pagination (e.g., beyond page 750) |
| `412 Precondition Failed` | Upload invalid or duplicate (`{"success": false, "reason": "duplicate", "location": "/posts/<id>", "post_id": <id>}`) |
| `422 Unprocessable Content` | Validation error, missing/invalid parameter, or search too complex |
| `429 Ratelimited` | Too many requests; back off and slow down |
| `500 Internal Server Error` | Server error or database timeout |
| `502 Bad Gateway` | Cloudflare could not reach e621 |
| `503 Service Unavailable` | Rate limit exceeded or server unavailable |
| `520` / `522` / `524` / `525` | Cloudflare origin protocol / timeout / SSL errors |

## Quick Endpoint Summary (Wiki Reference)

| Function | Endpoint | Method | Key Parameters |
| --- | --- | --- | --- |
| Search posts | `/posts.json` | `GET` | `tags`, `limit` (max 320), `page` (`1..750`, `a<id>`, `b<id>`), `mode` (`basic`, `extended`, `thumbnail`) |
| Upload a post | `/uploads.json` | `POST` | `upload[tag_string]`, `upload[file]` or `upload[direct_url]`, `upload[rating]` (`s`/`q`/`e`), `upload[source]` (newline-separated, max 10 URLs), `upload[description]`, `upload[parent_id]`, `upload[as_pending]` |
| Update a post | `/posts/<id>.json` | `PATCH` | `post[tag_string_diff]`, `post[source_diff]`, `post[parent_id]`, `post[old_parent_id]`, `post[description]`, `post[old_description]`, `post[rating]`, `post[old_rating]`, `post[edit_reason]`, lock flags |
| List flags | `/post_flags.json` | `GET` | `search[post_id]`, `search[creator_id]`, `search[creator_name]` |
| Create flag | `/post_flags.json` | `POST` | `post_flag[post_id]`, `post_flag[reason_name]`, `post_flag[parent_id]` (when `inferior`) |
| Vote on post | `/posts/<id>/votes.json` | `POST` | `score` (`1` or `-1`), `no_unvote` (`true`/`false`); returns `{score, up, down, our_score}` |
| List favorites | `/favorites.json` | `GET` | `user_id` (optional, defaults to current user; `403` if hidden) |
| Add favorite | `/favorites.json` | `POST` | `post_id` |
| Remove favorite | `/favorites/<post_id>.json` | `DELETE` | — (returns `204`) |
| List tags | `/tags.json` | `GET` | `search[name_matches]`, `search[category]` (`0`–`8`), `search[order]` (`date`/`count`/`name`), `search[hide_empty]`, `search[has_wiki]`, `search[has_artist]` (empty returns `{"tags": []}`) |
| List aliases / implications | `/tag_aliases.json`, `/tag_implications.json` | `GET` | `search[name_matches]`, `search[antecedent_name]`, `search[consequent_name]`, `search[status]`, `search[order]` |
| Search notes | `/notes.json` | `GET` | `search[body_matches]`, `search[post_id]`, `search[post_tags_match]`, `search[creator_name]`, `search[creator_id]`, `search[is_active]` |
| Create note | `/notes.json` | `POST` | `note[post_id]`, `note[x]`, `note[y]`, `note[width]`, `note[height]`, `note[body]` |
| Update note | `/notes/<id>.json` | `PUT` | `note[x]`, `note[y]`, `note[width]`, `note[height]`, `note[body]` |
| Delete note | `/notes/<id>.json` | `DELETE` | — |
| Revert note | `/notes/<id>/revert.json` | `PUT` | `version_id` |
| List pools | `/pools.json` | `GET` | `search[name_matches]`, `search[id]`, `search[description_matches]`, `search[creator_name]`, `search[is_active]`, `search[category]` (`series`/`collection`), `search[order]` |
| Create pool | `/pools.json` | `POST` | `pool[name]`, `pool[description]`, `pool[category]` |
| Update pool | `/pools/<id>.json` | `PUT` | `pool[name]`, `pool[description]`, `pool[post_ids]`, `pool[is_active]`, `pool[category]` |
| Revert pool | `/pools/<id>/revert.json` | `PUT` | `version_id` |

### `change_seq` Note
`change_seq` increments on every post change affecting `tag_string`, `source`, `description`, `rating`, `md5`, `parent_id`, `approver_id`, `is_deleted`, `is_pending`, `is_flagged`, or `is_rating_locked`.

For all 357 up-to-date endpoints and full schemas, see [`../api/`](../README.md#complete-openapi-endpoint-reference-357-endpoints).
