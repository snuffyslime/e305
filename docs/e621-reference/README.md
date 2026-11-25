# e621 API & Wiki Reference (`e305`)

Comprehensive offline reference documentation for building features in `e305`, compiled from:
- **e621 OpenAPI Documentation** (`https://e621.wiki/` and `https://e621.wiki/openapi.yaml`, spec version `81d8e3f`, `e621ng` commit `13366ed4d735ce5446c8d934fd00d0c5697591ec` [6 behind master] — all **357 API endpoints** across **76 resource groups** and **154 component schemas**)
- **Official e621 Wiki Guidelines & Tool Pages** (`https://e621.net/wiki_pages/...`)
- **Upstream Helpers:** Unofficial Status Page (`https://status.e621.church`) · OpenAPI MCP Server (`https://mcp.e621.wiki`)

---

## API Guides & Fundamentals

- [**API Guides (`guides.md`)**](guides.md)
  - Authentication (User-Agent, API Keys, OAuth 2.0 / OIDC, CSRF)
  - Errors & Rate Limits (2 req/s hard cap, per-minute write limits, `X-Api-Limit`, HTTP status codes)
  - Pagination (Limits, Numeric pages up to 750, `b<id>` / `a<id>` keyset pagination)
  - Post Files (`basic` / `extended` / `thumbnail` vs deprecated `v1=true`, video variants/samples, hidden files)
  - Search Syntax (operators, sorting, user/post metatags, ranges, saved searches, deleted posts)
  - Tag Categories (numeric IDs `0`–`8`, shorthands, permissions)
  - DText API rendering & max field lengths
  - User Levels, Permissions & Rate-Limit Tiers
  - Daily DB Exports (`GET /db_exports.json`)

---

## Complete OpenAPI Endpoint Reference (357 Endpoints)

| Document | Endpoint Groups Covered | Operations |
| --- | --- | ---: |
| [**Schemas, Enums, Security & Shared Components**](api/schemas.md) | All 4 Security Schemes, 9 Shared Parameters, 9 Shared Responses, 37 Enums, and 117 JSON Object / Error Schemas | 154 schemas |
| [**Posts, Media, Notes, Pools & Sets**](api/posts-and-media.md) | Posts, Popular, Favorites, Post Favorites, Post Votes, Post Flags, Appeals, Post Approvals, Post Disapprovals, Post Events, Post Replacements, Post Versions, Uploads, Upload Karma Events, Upload Whitelists, IQDB, Notes, Note Versions, Pools, Pool Versions, Post Sets | 102 |
| [**Tags, Artists, Wiki & DText**](api/tags-artists-and-wiki.md) | Tags, Tag Aliases, Tag Implications, Tag Subscriptions, Tag Type Versions, Related Tags, Bulk Update Requests, Artists, Artist URLs, Artist Versions, Avoid Postings, Avoid Posting Versions, Wiki Pages, Wiki Page Versions, Help Pages, DText | 63 |
| [**Users, Auth, Comments, Forums & Social**](api/users-and-social.md) | Users, Sessions, API Keys, OpenID Connect, Saved Searches, User Feedbacks, User Name Change Requests, User Alts, User Cleanups, Comments, Comment Votes, Blips, DMails, Forum Topics, Forum Posts, Forum Post Votes, Tickets, News Updates, Mascots | 124 |
| [**Moderation, Trends, System & Staff Tools**](api/moderation-trends-and-system.md) | Bans, IP Bans, Email Blacklists, Mod Actions, Takedowns, Edit Histories, Search Trends, Search Trend Blacklists, Search Trend Hourlies, Vote Trends, Stats, System, Exception Logs, Staff Files, Staff IP Addrs, Staff Notes, Staff Users, Staff Wikis, Staff Wiki Refs, Staff Wiki Versions | 71 |

> Note: A small number of endpoints carry multiple OpenAPI tags, so section counts sum to 360 across 357 unique HTTP method+path operations.

---

## Official e621 Wiki Pages (Guidelines & Tools)

| Document | Official Wiki Page | Use Case in `e305` |
| --- | --- | --- |
| [**Uploading Guidelines**](wiki/uploading_guidelines.md) | [`uploading_guidelines`](https://e621.net/wiki_pages/show_or_new?title=uploading_guidelines) | Upload validation, acceptable content, quality & source rules |
| [**Flag for Deletion**](wiki/flag_for_deletion.md) | [`e621:flag_for_deletion`](https://e621.net/wiki_pages/show_or_new?title=e621%3Aflag_for_deletion) | Post flagging UI, valid flag reasons & parenting rules |
| [**Report Post**](wiki/report_post.md) | [`e621:report_post`](https://e621.net/wiki_pages/show_or_new?title=e621%3Areport_post) | Post reporting / ticket submission UI & report categories |
| [**Tagging Guidelines**](wiki/tags.md) | [`e621:tags`](https://e621.net/wiki_pages/show_or_new?title=e621%3Atags) | Tag editing, category colors, prefixes & TWYS principles |
| [**Official API Wiki**](wiki/api.md) | [`e621:api`](https://e621.net/wiki_pages/show_or_new?title=e621%3Aapi) | Official API rules, conventions, ethics & client requirements |
| [**Search Cheatsheet**](wiki/cheatsheet.md) | [`e621:cheatsheet`](https://e621.net/wiki_pages/show_or_new?title=e621%3Acheatsheet) | Full search filters, metatags, wildcards & sort orders |
| [**Blacklist**](wiki/blacklist.md) | [`e621:blacklist`](https://e621.net/wiki_pages/show_or_new?title=e621%3Ablacklist) | Client-side & account-synced blacklist rule syntax & matching |
| [**DText Formatting**](wiki/dtext.md) | [`e621:dtext`](https://e621.net/wiki_pages/show_or_new?title=e621%3Adtext) | DText parser/renderer for descriptions, comments, wikis & notes |
| [**Translation & Notes**](wiki/translation.md) | [`e621:translation`](https://e621.net/wiki_pages/show_or_new?title=e621%3Atranslation) | Interactive image note overlays & translation conventions |
