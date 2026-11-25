# e621 API Guides & Fundamentals

> Compiled from `https://e621.wiki/` (Authentication, Errors & Rate Limits, Pagination, Post Files, Search Syntax, Tag Categories, DText, User Levels, DB Exports).
> Base URLs: `https://e621.net` (production) · `https://e926.net` (safe mode / SFW only).

## Contents

- [1. Authentication](#1-authentication)
- [2. Errors & Rate Limits](#2-errors--rate-limits)
- [3. Pagination](#3-pagination)
- [4. Post Files & Response Formats](#4-post-files--response-formats)
- [5. Search Syntax](#5-search-syntax)
- [6. Tag Categories](#6-tag-categories)
- [7. DText](#7-dtext)
- [8. User Levels & Permissions](#8-user-levels--permissions)
- [9. Daily DB Exports](#9-daily-db-exports)

---

## 1. Authentication

Most read (`GET`) endpoints work without logging in. Anything that writes data or reads account-specific data requires authentication.

### User-Agent (Required on EVERY request)
- Every request MUST send a descriptive, non-empty `User-Agent` header including your app name, version, and e621 username, e.g.:
  ```
  User-Agent: e305/1.0 (by snuffyslime on e621)
  ```
- Do **not** impersonate browser user agents (will be blocked).
- Default HTTP library user agents (curl, Dart/http, Python-urllib, etc.) are usually blocked.
- If headers cannot be set (e.g., restricted browser context), pass `_client` as a query parameter instead.

### API Keys (Recommended for native clients)
- Created from **Account → My profile → Manage API Keys**.
- Key limits: **8** for Member, **15** for Privileged / Former Staff, **30** for Staff+.
- Preferred method — HTTP Basic Auth header:
  ```
  Authorization: Basic base64(username:api_key)
  ```
- Fallback (if headers cannot be set): pass `login` and `api_key` as query or body parameters.
- API keys are **only** accepted on `.json`, `.xml`, or `.atom` API requests. Browser-like page/image/embed requests with API keys are refused with `401`.

### OAuth 2.0 / OpenID Connect
- Discovery document: `https://e621.net/.well-known/openid-configuration`
- Only Authorization Code flow with PKCE (`S256`) and refresh tokens is supported.
- Send tokens via `Authorization: Bearer <token>`.
- API requests require the `full` scope (`openid`, `profile`, `email` only cover OIDC endpoints like `/oauth/userinfo`).
- Registering OAuth apps requires Staff+ or OAuth beta access.

### CSRF Tokens
- Only needed for browser cookie sessions (`_danbooru_session`) on non-`GET` requests.
- Not required when using `Authorization` header (Basic/Bearer) or `login`/`api_key` without a cross-site `Origin` header.

### Authentication Failure Codes
| Status | Meaning |
| --- | --- |
| `401` | Invalid credentials, banned account, API key used on non-API request, or OAuth token missing `full` scope / below app minimum level. Invalid credentials always fail and never fall back to anonymous. |
| `403` | Logged in without permission for that action, or missing `User-Agent`. |

---

## 2. Errors & Rate Limits

### Rate Limits
- **Global hard limit:** **2 requests/second** across all requests (aim for **≤ 1 req/s** in clients). Exceeding returns `503`.
- **Write requests (non-`GET` while logged in):**
  - Member: **60 / min**
  - Privileged+: **90 / min**
  - Former Staff+: **120 / min**
  - Responses include `X-Api-Limit` header showing remaining quota. Exceeding returns `429`.
- **Endpoint-specific lower limits:** e.g., IQDB queries and DText previews return `429`.
- Always back off and retry later on `429` or `503`.

### Error Response Formats
Standard JSON error:
```json
{
  "success": false,
  "message": "You cannot go beyond page 750. Please narrow your search terms.",
  "code": null
}
```
(`code` is an error ID for unexpected server errors.)

Special shapes:
| Status | Response Body |
| --- | --- |
| `403` | `{"success": false, "reason": "Access Denied"}` (may include detail like `Access Denied: Must be logged in`) |
| `404` | `{"success": false, "reason": "not found"}` |
| `412` | Upload-specific duplicate/validation error (see `POST /uploads.json`) |
| `422` | `{"errors": {"field": ["is invalid"]}}` |
| `503` / `52x` | Cloudflare errors and some 503s may return HTML rather than JSON |

### HTTP Status Codes
| Status | Meaning |
| --- | --- |
| `200` | Success |
| `201` | Created |
| `204` | Success with empty body (common for updates/deletes) |
| `400` | Bad request or feature unavailable |
| `401` | Authentication failed |
| `403` | Access denied or missing `User-Agent` |
| `404` | Not found |
| `405` | HTTP method not allowed (check `POST` vs `PATCH` vs `PUT`) |
| `406` | Unsupported format (most endpoints only support `.json` and HTML) |
| `410` | Invalid pagination (e.g. beyond page 750) |
| `412` | Invalid or duplicate upload |
| `413` | Request payload too large |
| `422` | Validation failure, overly complex/too many tags in search, search timeout, or GET query > 16 KB |
| `429` | Rate limited |
| `500` | Server error or database timeout |
| `502` | Cloudflare could not reach e621 |
| `503` | Rate limited or e621 unavailable |
| `520`, `522`, `524`, `525` | Cloudflare connection errors to e621 |

---

## 3. Pagination

Index endpoints accept `page` and `limit`:

- **`limit`**: `0`–`320` (default `75`, except posts which use the logged-in user's per-page setting; `limit:` metatag also works for post searches).
- **Numeric `page=<number>`** (1-indexed):
  - Hard cap at **page 750** (higher returns `410`).
  - Some endpoints have tighter caps (e.g. post versions cap at first 10,000 results).
  - Shifting items can cause missed/duplicate entries between numeric pages.
- **Keyset `page=b<id>` / `page=a<id>`** (recommended for ID-ordered browsing):
  | Value | Meaning |
  | --- | --- |
  | `page=b1000` | Results immediately before ID `1000` (`999, 998, ...`) |
  | `page=a1000` | Results immediately after ID `1000` (`1001, 1002, ...`) |
  - Always returns results highest ID first and **ignores custom `order:` metatags**.
  - **Not subject to the 750-page limit** and much cheaper on the server.
  - Note: When using custom sort orders (`order:favcount`, `order:score`, `order:hot`, etc.), you **must** use numeric pagination (`page=1`, `2`, ...).

---

## 4. Post Files & Response Formats

### File URLs
Files are keyed by MD5 under `https://static1.e621.net/data/...` (or `static1.e926.net`). **Always use the URLs returned by the API** rather than constructing them manually.

| File | Example URL |
| --- | --- |
| Original | `https://static1.e621.net/data/f3/59/f3590a911a687c67c74fb4665a9635d3.webm` |
| Preview (≤ 256px, `.jpg`/`.webp`; none for SWF) | `https://static1.e621.net/data/preview/f3/59/f3590a911a687c67c74fb4665a9635d3.jpg` |
| Sample (850px wide, `.jpg`/`.webp`; video poster) | `https://static1.e621.net/data/sample/f3/59/f3590a911a687c67c74fb4665a9635d3.jpg` |
| Video sample | `https://static1.e621.net/data/sample/f3/59/f3590a911a687c67c74fb4665a9635d3_480p.mp4` |
| MP4 variant | `https://static1.e621.net/data/sample/f3/59/f3590a911a687c67c74fb4665a9635d3_alt.mp4` |

Check `files.meta.has_sample` (or `sample.has` in legacy `v1=true`) before assuming a sample exists.

### Modern (`mode=basic | extended | thumbnail`) vs Legacy (`v1=true`)
- **Modern default (`mode=basic` or `mode=extended`)** groups all media under `files`:
  ```json
  {
    "files": {
      "meta": { "md5": "...", "ext": "webm", "size": 216387, "duration": 3.953, "has_sample": true },
      "original": { "width": 640, "height": 640, "url": "..." },
      "preview": { "width": 256, "height": 256, "jpg": "...", "webp": "..." },
      "sample": { "width": 850, "height": 850, "jpg": "...", "webp": "..." },
      "video": { "has": true, "original": {}, "variants": {}, "samples": {} }
    }
  }
  ```
  - `mode=thumbnail`: compact flat object (`file_url`, `preview_url`, `preview_webp`, `sample_url`, `duration`, `score`, `fav_count`, etc.) — ideal for post grids.
  - `mode=extended`: includes categorized `tags` (`artist`, `contributor`, `copyright`, `character`, `species`, `general`, `meta`, `lore`, `invalid`), `stats` (`score.{up,down,total}`, `fav_count`, `is_favorited`, `vote`, `comment_count`), `relationships`, `description`, `sources`, `files.video`, etc.
- **Legacy (`v1=true`)**: deprecated, ignores `mode`, returns `file` / `preview` / `sample` / `sample.alternates`. Will eventually be removed.

### Video Alternates (`files.video`)
| Key | Description |
| --- | --- |
| `original` | Original uploaded video file |
| `variants.mp4` / `variants.webm` | Full-resolution transcoded variant in the alternate container |
| `samples.720p` / `samples.480p` | Downscaled MP4 streams (only generated when smaller than original) |

Each stream includes `url`, `width`, `height`, `size`, `fps`, and `codec`. For widest compatibility play `variants.mp4` or a sample (`720p`/`480p`).

### Hidden Files (`null` URLs)
File URLs are `null` when the caller cannot access the file:
- Deleted posts (unless staff)
- Login-required posts (when anonymous)
- Non-Safe posts on `e926.net` or when safe mode is enabled

Always null-check every file URL before displaying or downloading.

---

## 5. Search Syntax

Used by `tags` on `GET /posts.json` and `search[post_tags_match]`.

### Core Operators
| Search | Meaning |
| --- | --- |
| `cat dog` | Both `cat` AND `dog` (space-separated) |
| `red_panda` | Multi-word tags use underscores |
| `~cat ~dog` | `cat` OR `dog` (or both) |
| `-chicken` | Exclude `chicken` |
| `fox -chicken` | `fox` AND NOT `chicken` |
| `african_*` | Wildcard prefix match (checks top 40 most-used matching tags) |
| `-african_*` | Exclude wildcard match |
| `( ~cat ~tiger ) ( ~dog ~wolf )` | Boolean groups — spaces around `(` and `)` are **mandatory**! |

- Maximum **40 tags** per search (including metatags).
- Groups support `-` and `~` prefixes and nest up to **10 levels deep**.
- Wildcards do **not** combine with `~` (`~african_*` searches literally).
- Metatag values with spaces can be quoted: `description:"hello there"`.

### Sort Orders (`order:`)
Default is `order:id_desc`. Most orders reverse with `_asc` or `-order:<name>` (except `order:hot` and `order:random`).

| Order | Description |
| --- | --- |
| `order:id` / `order:id_desc` | Oldest first / Newest first |
| `order:score` | Highest score first |
| `order:favcount` | Most favorites first |
| `order:comment_count` | Most comments first |
| `order:comment` | Most recently commented |
| `order:comment_bumped` | Most recently bumped by comment |
| `order:note` | Most recently noted |
| `order:created` / `order:updated` / `order:change` | Created date / Updated date / Change seq |
| `order:mpixels` / `order:filesize` / `order:duration` | Resolution / File size / Video duration |
| `order:landscape` / `order:portrait` | Aspect ratio (wide first / tall first) |
| `order:tagcount` / `order:<category>_tags` | Total tag count / Category tag count (e.g. `order:species_tags`) |
| `order:md5` | Highest MD5 |
| `order:deleted` | Most recently deleted (includes deleted posts) |
| `order:flagged` | Most recently flagged |
| `order:hot` | Hot feed ranking (cannot be reversed) |
| `order:random` / `randseed:<number>` | Random order (optionally seeded across pages) |

Shorthands: `created_at`, `updated_at`, `comm`, `comm_bumped`, `comm_count`, `size`, `ratio`/`aspect_ratio`, `rank` (`hot`), `<short>tags` (e.g. `spectags`). `limit:<n>` also works as a metatag (max 320).

### User Metatags
Users can be referenced by username, `!id` (e.g. `user:!17633`), or `me` (current user).

| Metatag | Meaning |
| --- | --- |
| `user:Bob` / `user_id:17633` | Posts uploaded by user (`user_id:` doesn't accept `!` or `me`) |
| `fav:Bob` / `favoritedby:Bob` | Posts favorited by user (fails if favorites hidden) |
| `approver:Bob` (`any`, `none`) | Posts approved by user |
| `deletedby:Bob` / `deleter:Bob` | Posts deleted by user |
| `commenter:Bob` / `comm:Bob` (`any`, `none`) | Posts commented on by user |
| `noter:Bob` (`any`, `none`) / `noteupdater:Bob` | Posts noted / note-updated by user |
| `voted:me` / `vote:me` | Posts you voted on (mods can search others) |
| `upvote:me` / `votedup:me` / `upvoted:me` / `voteup:me` | Posts you upvoted |
| `downvote:me` / `voteddown:me` / `downvoted:me` / `votedown:me` | Posts you downvoted |
| `flagger:Bob` / `flaggedby:Bob` | Posts flagged by user (Staff only) |

### Post Metatags
- **Counts (range-capable):** `id:`, `score:`, `favcount:`, `comment_count:`, `tagcount:`, `change:`, `<short>tags:` (`gentags`, `arttags`, `conttags`, `copytags`, `chartags`, `spectags`, `invtags`, `metatags`, `lortags`).
- **Rating:** `rating:safe` (`s`), `rating:questionable` (`q`), `rating:explicit` (`e`).
- **File type:** `type:` / `filetype:` (`jpg`, `png`, `gif`, `webp`, `mp4`, `webm`, `swf`).
- **Dimensions & size (range-capable):** `width:`, `height:`, `mpixels:`, `ratio:` (`4:3` or `1.33`), `filesize:` (`200KB`, `MB`, bytes; ±5% tolerance), `duration:` (seconds).
- **Status (max 1 per group, no `~`):** `status:pending`, `status:active`, `status:deleted`, `status:flagged`, `status:modqueue`, `status:any` / `status:all`.
- **Dates & age (range-capable):**
  - `date:2012-04-27`, `date:today`, `date:yesterday`, `date:day`, `date:week`, `date:month`, `date:year`, `date:decade`, `date:5_days_ago`, `date:yesterweek`, `date:yestermonth`, `date:yesteryear`, `date:5_yesteryears_ago`
  - `age:<2d`, `age:1w..1mo` (units: `s`, `mi`, `h`, `d`, `w`, `mo`, `y`; defaults to days)
- **Text:** `source:*example.com` (`none`/`any`), `description:text`, `note:text`, `delreason:*text`, `flagreason:*text`, `flagnote:*text` (staff).
- **Relationships:** `parent:1234` (`none`/`any`), `child:none`/`any`, `ischild:true`/`hasparent:true`, `isparent:true`/`haschild:true`/`haschildren:true`.
- **Locks:** `locked:rating`/`ratinglocked:true`, `locked:note`/`notelocked:true`, `locked:status`/`statuslocked:true` (negate with `-locked:<type>` or `false`).
- **Other:** `hassource:true`, `hasdescription:true`, `inpool:true`, `pending_replacements:true`, `artverified:true`, `pool:<id|name|any|none>`, `set:<id|shortname>`, `md5:<comma-separated>`, `search:<saved_search_name|id|subscriptions>`.

### Range Syntax
| Example | Equivalent | Meaning |
| --- | --- | --- |
| `score:100` | — | Exactly 100 |
| `score:25..50` | — | Between 25 and 50 inclusive |
| `score:>=100` | `score:100..` | 100 or more |
| `score:>100` | `-score:<=100` | Greater than 100 |
| `score:<=100` | `score:..100` | 100 or less |
| `score:<100` | `-score:>=100` | Less than 100 |
| `id:100,121,144` | — | Any listed value (up to 320) |

### Deleted Posts Visibility
Deleted posts are omitted unless the query explicitly includes `status:deleted|active|any|all`, `-status:...`, `deletedby:`, `delreason:`, `flagger:`, `flagreason:`, `flagnote:`, or `order:deleted`.

---

## 6. Tag Categories

| ID | Name | Short | Purpose |
| ---: | --- | --- | --- |
| `0` | General | `gen` | General descriptive tags |
| `1` | Artist | `art` | Creator(s) of the post |
| `2` | Contributor | `cont` | Non-artist contributors (voice actors, commissioners, etc.) |
| `3` | Copyright | `copy` | Franchise / series |
| `4` | Character | `char` | Named characters |
| `5` | Species | `spec` | Character species |
| `6` | Invalid | `inv` | Tags that should not be used (Admin only) |
| `7` | Meta | `meta` | Technical / format / post metadata (Admin only) |
| `8` | Lore | `lor` | Non-visible character lore, ending in `_(lore)` (Admin only) |

- Prefixing new tags on upload/edit (`species:wolf`, `char:foo`) sets their category.
- Members can edit categories via `PATCH /tags/{id}.json` for unlocked tags with `< 100` posts; larger/locked tags and `Invalid`/`Meta`/`Lore` require Admin.

---

## 7. DText

- Text fields (`body`, `description`, etc.) are returned as **raw DText**, not HTML.
- Server-side rendering: `POST /dtext_preview.json` returns HTML plus metadata for `thumb #123` post thumbnails.

### Maximum Lengths
| Field | Max Characters |
| --- | ---: |
| Wiki pages, artist notes | 250,000 |
| Forum posts, DMails, post descriptions, user profiles | 50,000 |
| User feedback | 20,000 |
| Comments, pool descriptions | 10,000 |
| Tickets | 5,000 |
| Blips, notes | 1,000 |

See [wiki/dtext.md](wiki/dtext.md) for the full DText syntax guide.

---

## 8. User Levels & Permissions

### Levels (`level` / `level_string`)
| Level | Name | Notes |
| ---: | --- | --- |
| `0` | Anonymous | Not logged in |
| `10` | Blocked | Banned |
| `20` | Member | Default new account |
| `30` | Privileged | DText colors, higher API limits |
| `40` | Former Staff | Privileged abilities + 120 writes/min |
| `50` | Staff | "Staff+" in API docs means level ≥ 50 (excludes Former Staff) |
| `60` | Janitor | Post/tag moderation |
| `70` | Moderator | Moderation tools |
| `80` | Admin | Full administrative access |

### Separate Permission Flags
- `can_approve_posts` — Approver (approve/disapprove pending posts)
- `can_upload_free` — Unrestricted Uploads (bypass approval queue; also earnable via upload karma)
- `is_bd_staff` — Takedowns & Avoid Posting list
- `is_bd_auditor` — Audit other users' DMails
- `replacements_beta` — Submit post replacements without Staff rank
- Restriction flags: `no_flagging`, `no_uploading`

### Rate & Key Tiers
| Limit | Member | Privileged+ | Former Staff+ | Staff+ |
| --- | ---: | ---: | ---: | ---: |
| Write requests / min | 60 | 90 | 120 | 120 |
| Max API keys | 8 | 15 | 15 | 30 |

---

## 9. Daily DB Exports

Published daily at **04:00 UTC** as gzipped CSVs, listed via `GET /db_exports.json` (with `url`, `file_size`, SHA-256 `checksum`, `updated_at`):

- `posts` (~2 GB, includes deleted posts; no file URLs, reconstruct via MD5/API)
- `post_versions` (~10 GB)
- `post_replacements`
- `tags` (`id, name, category, post_count, created_at, updated_at, is_locked`)
- `tag_aliases`
- `tag_implications`
- `bulk_update_requests`
- `artists`
- `pools` (`post_ids` uses PostgreSQL `{1,2,3}` array format)
- `wiki_pages`

Use `page=a<highest_id>` after importing a snapshot to stay synced incrementally.
