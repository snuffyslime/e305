# Search Cheatsheet (`e621:cheatsheet`)

> **Source:** [e621:cheatsheet](https://e621.net/wiki_pages/show_or_new?title=e621:cheatsheet)  
> **Last Updated (e621):** `2026-08-01T15:13:16.294-04:00`

Complete reference for e621 post search syntax and metatags.

> **Important:** Do not assume all search metatags work identically in blacklists — see [Blacklist (`e621:blacklist`)](blacklist.md#supported-metatags).

## Basics

- **`cat dog`** — Posts tagged with both `cat` AND `dog`. Max **40 tags** per search (metatags count toward this limit).
- **`red_panda african_wild_dog`** — Words within a tag use underscores `_`.
- **`~cat ~dog`** — Posts tagged with `cat` OR `dog` (or both).
- **`-chicken`** — Posts NOT tagged with `chicken`.
- **`fox -chicken`** — Posts with `fox` and NOT `chicken`.
- **`african_*`** — Wildcard matching up to 40 most popular matching tags (limit 1 positive wildcard per search; does not combine reliably with `~`).
- **`-african_*`** — Exclude all tags starting with `african_` (no limit on negated wildcards).
- **`( ~cat ~tiger ~leopard ) ( ~dog ~wolf )`** — Boolean groups.
  - **Spaces around `(` and `)` are mandatory** so parentheses aren't confused with tag disambiguations like `character_(series)`.
  - Groups support `-` and `~` prefixes (e.g., `~( felid -leopard ) ~( leopard tiger )`) and nest up to **10 levels deep**.
- **Implications:** Searching an implied tag (e.g., `felid`) matches all implying species automatically. Exclude higher-chain tags with `-` (e.g., `breasts -huge_breasts` excludes both `huge_breasts` and `hyper_breasts`).
- **Quoted values:** Any metatag value may be wrapped in double quotes (useful for spaces, e.g., `description:"hello there"`).
- **Deleted posts:** Filtered out by default unless `status:deleted|active|any|all`, `-status:...`, `deletedby:`, `delreason:`, `flagger:`, `flagreason:`, `flagnote:`, or `order:deleted` is used.

## Sorting (`order:` and `limit:`)

Default sort is newest first (`order:id_desc`). `limit:<n>` sets posts per page (max 320).

| Order | Description | Reversed |
| --- | --- | --- |
| `order:id` / `order:id_asc` | Oldest to newest | `order:id_desc` / `-order:id` |
| `order:score` | Highest score first | `order:score_asc` / `-order:score` |
| `order:favcount` | Most favorites first | `order:favcount_asc` |
| `order:comment_count` (`comm_count`) | Most comments first | `order:comment_count_asc` |
| `order:comment` (`comm`) | Most recently commented | `order:comment_asc` |
| `order:comment_bumped` (`comm_bumped`) | Most recently bumped comment | `order:comment_bumped_asc` |
| `order:note` | Most recent note first | `order:note_asc` |
| `order:created` (`created_at`) | Newest post date first | `order:created_asc` |
| `order:updated` (`updated_at`) | Most recently updated first | `order:updated_asc` |
| `order:change` | Highest change sequence first | `order:change_asc` |
| `order:mpixels` | Largest resolution first | `order:mpixels_asc` |
| `order:filesize` (`size`) | Largest file size first | `order:filesize_asc` |
| `order:duration` | Longest video duration first | `order:duration_asc` |
| `order:landscape` (`ratio`, `aspect_ratio`) | Wide/short to tall/thin | `order:portrait` / `order:ratio_asc` |
| `order:tagcount` | Most total tags first | `order:tagcount_asc` |
| `order:<category>_tags` | Most tags in category (`general`, `artist`, `contributor`, `copyright`, `character`, `species`, `invalid`, `meta`, `lore`; shorthands `gentags`, `arttags`, `conttags`, `copytags`, `chartags`, `spectags`, `invtags`, `metatags`, `lortags`) | `_asc` |
| `order:md5` | Highest MD5 checksum first | `order:md5_asc` |
| `order:random` | Random order (not reversible) | — |
| `randseed:<number>` | Deterministic seeded random order across pages (numbers only; implies `order:random`) | — |
| `order:hot` (`rank`) | Hot feed ranking (not reversible) | — |

Almost all orders can be reversed by prepending `-` (e.g. `-order:score` = `order:score_asc`).

## User-Based Metatags

Accepts `username`, `!user_id` (e.g. `user:!17633`), or `me` (current user) — except `user_id:` which only takes a raw numeric ID.

| Metatag | Meaning |
| --- | --- |
| `user:Bob` / `user_id:17633` | Posts uploaded by user |
| `fav:Bob` / `favoritedby:Bob` | Posts favorited by user (fails if favorites hidden) |
| `voted:me` | Posts you voted on (logged in; staff can search others) |
| `votedup:me` / `upvote:me` | Posts you upvoted |
| `voteddown:me` / `downvote:me` | Posts you downvoted |
| `approver:Bob` | Posts approved by user (`any`/`none` also supported) |
| `deletedby:Bob` | Posts deleted by user (disables implicit deleted filtering) |
| `commenter:Bob` / `comm:Bob` | Posts commented on by user |
| `noter:Bob` / `noteupdater:Bob` | Posts with notes created/updated by user |

## Post-Based Metatags

### Counts (all support Range Syntax)
`id:100`, `score:100`, `favcount:100`, `comment_count:100`, `tagcount:2`, `gentags:2`, `arttags:2`, `conttags:2`, `copytags:2`, `chartags:2`, `spectags:2`, `invtags:2`, `metatags:2`, `lortags:2`.

### Rating
- `rating:safe` (`rating:s`)
- `rating:questionable` (`rating:q`)
- `rating:explicit` (`rating:e`)

### File Types (`type:` / `filetype:`)
`jpg`, `png`, `gif`, `webp`, `mp4`, `webm`, `swf`.

### Image Size & Video Duration (all support Range Syntax)
- `width:100`, `height:100`, `mpixels:1` (1000×1000 = 1 MP)
- `ratio:4:3` or `ratio:1.33` (rounded to 2 decimal places)
- `filesize:200KB` / `filesize:2MB` (±5% tolerance for exact values)
- `duration:>120` (seconds)

### Post Status
`status:pending`, `status:active`, `status:deleted`, `status:flagged`, `status:modqueue` (pending or flagged), `status:any` / `status:all`.
- Does **not** support `~`.
- Max **1 `status:` metatag per group** (root query counts as a group; each nested `( ... )` group may have 1).

### Dates (supports Range Syntax)
- Exact day: `date:2012-04-27`, `date:april/27/2012`, `date:today`, `date:yesterday`
- Relative periods: `date:day`, `date:week` (7d), `date:month` (30d), `date:year` (365d), `date:decade` (only `x..decade` in ranges, e.g. `date:decade..year`)
- Ago syntax: `date:5_days_ago`, `date:5_weeks_ago`, `date:5_months_ago`, `date:5_years_ago`
- Yester syntax: `date:yesterweek`, `date:yestermonth`, `date:yesteryear`, `date:5_yesteryears_ago`
- Age syntax (from API): `age:<2d`, `age:1w..1mo`

### Text Searching
- `source:*example.com` (prefix-matched; use wildcards), `source:none`
- `description:whatever` / `description:"hello there"`
- `note:whatever`
- `delreason:*whatever` (prefix-matched; disables implicit deleted filtering)

### Parents & Children
- `ischild:true` / `hasparent:true` (opposite: `false`)
- `isparent:true` / `haschild:true` / `haschildren:true` (opposite: `false`)
- `parent:1234`, `parent:none`, `parent:any`
- `child:none`, `child:any`

### Locks
- `ratinglocked:true` / `locked:rating` (`false` / `-locked:rating` / `~locked:rating`)
- `notelocked:true` / `locked:note` / `locked:notes`
- `statuslocked:true` / `locked:status`

### Other
- `hassource:true|false`, `hasdescription:true|false`, `inpool:true|false`, `pending_replacements:true|false`, `artverified:true|false`
- `pool:4` / `pool:fox_and_the_grapes`
- `set:17` / `set:cute_rabbits`
- `md5:02dd017837ba30c343cbfc38e159daf0`

## Range Syntax

| Syntax | Equivalent | Meaning |
| --- | --- | --- |
| `id:100` | — | Exactly 100 |
| `id:100,121,144` | — | Any listed value (max **320** values) |
| `date:year..month` | — | Between 1 year ago and 30 days ago |
| `filesize:200KB..300KB` | — | Between 200 KB and 300 KB |
| `score:25..50` | — | Between 25 and 50 inclusive |
| `score:>=100` | `score:100..` | 100 or more |
| `score:>100` | `-score:<=100` | Greater than 100 |
| `favcount:<=100` | `favcount:..100` | 100 or fewer |
| `favcount:<100` | `-favcount:>=100` | Fewer than 100 |
