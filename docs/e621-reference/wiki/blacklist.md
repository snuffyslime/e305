# Blacklist (`e621:blacklist`)

> **Source:** [e621:blacklist](https://e621.net/wiki_pages/show_or_new?title=e621:blacklist)  
> **Last Updated (e621):** `2026-06-15T10:51:08.117-04:00`

The blacklist lets users hide posts they dislike by listing tag rules (one rule per line). Each line acts like an independent search: if a post matches **any** line, that post is hidden.

Multi-word tags use underscores (`western_dragon`, not `western dragon`). Account blacklists are stored in the user's `blacklisted_tags` field (editable via `PATCH /users/{id}.json`).

## Default & Global Blacklist (Logged Out)

Default anonymous blacklist:
```text
# Violence
gore
snuff
rape

# ABDL
young -rating:s
diaper -rating:s

# Fetish
feces
urine
fart_fetish
realistic_feral rating:e

# Controversial
politics
```

> **Global Anonymous Rule:** When not logged in, posts tagged `young` with a rating other than Safe (`rating:q` or `rating:e`) are always hidden regardless of blacklist edits.

## Rule Syntax

### One Tag per Line (OR across lines)
```text
male
anus
intersex
```
Hides any post containing `male`, OR `anus`, OR `intersex`.

### Combined Tags (AND within a line)
```text
female fox nude
herm wolf anal_penetration
```
Hides a post only if **all** tags on that line are present on the post.

### Operators (`-` NOT, `~` OR)
Because a blacklist subtracts matching posts, `-tag` means "hide unless `tag` is present":
- `-female` — Hide any post that does **not** have `female`.
- `pokémon -pikachu` — Hide all `pokémon` posts unless `pikachu` is also tagged.
- `fox -wolf -lion` — Hide `fox` posts that have neither `wolf` nor `lion`.
- `~wolf ~lion` — Hide posts with `wolf` OR `lion`.
- `-fox ~wolf ~lion` — Hide posts without `fox` that have `wolf` OR `lion`.
- `male ~wolf ~lion -fox` — Hide posts with `male` AND (`wolf` OR `lion`) AND NOT `fox`.

### Ratings
- `rating:safe` (`rating:s`), `rating:questionable` (`rating:q`), `rating:explicit` (`rating:e`)
- Can be combined on a line, e.g., `rating:explicit solo male`.

### Specific Posts & Users
- Specific posts: `id:1000`
- By username: `username:bob` (or `userid:1234` to persist across name changes; `user:` works too but `userid:`/`username:` are preferred).
- **Blacklisting users themselves** (comments, DMails, etc. via the `blacklist_users` setting): the user tag (`userid:1234` or `username:bob`) must be the **only** token on its line.
- To hide only a user's **uploads** without hiding their comments/DMails, use `uploader:bob` or `uploader:!1234`.

### Comments
Lines starting with `#` are ignored as comments:
```text
# Body Parts
anus
# temporarily disabled:
# intersex
```

### Quick Toggles
Users expect quick toggles per blacklist line as well as "Disable all" / "Re-enable all", remembered across page loads.

## Supported Blacklist Metatags

| Metatag | Equality (`x:100`) | Comparison (`x:>100`) | Range (`x:50..100`) | Notes |
| --- | :---: | :---: | :---: | --- |
| `id` | ✅ | ✅ | ✅ | |
| `status` | ✅ | | | Only `flagged`, `pending`, `deleted` |
| `rating` | ✅ | | | `s`/`safe`, `q`/`questionable`, `e`/`explicit` |
| `type` | ✅ | | | File extension (`jpg`, `png`, `gif`, `webp`, `mp4`, `webm`, `swf`) |
| `width` | ✅ | ✅ | ✅ | |
| `height` | ✅ | ✅ | ✅ | |
| `filesize` | ✅ | ✅ | ✅ | Bytes, `kb`, or `mb` |
| `score` | ✅ | ✅ | ✅ | |
| `favcount` | ✅ | ✅ | ✅ | |
| `fav:me` | ✅ | | | Current user's favorites only |
| `uploader` | ✅ | | | Uploads only (does not hide user's comments) |
| `user` | ✅ | | | Not recommended; prefer `userid`/`username` |
| `userid` | ✅ | ✅ | ✅ | Comparison/range modes only hide uploads, not the user |
| `username` | ✅ | | | |
| `pool` | ✅ | | | |
| `tagcount` | ✅ | ✅ | ✅ | |

## Complex Examples

| Goal | Blacklist Lines |
| --- | --- |
| Hide `wolf` unless EITHER `dragon` OR `fox` is present | `wolf -dragon -fox` |
| Hide `wolf` unless BOTH `dragon` AND `fox` are present | `wolf -dragon` + `wolf -fox` (two lines) |
| Hide `wolf` unless BOTH `rating:s` AND `score:>0` | `wolf ~rating:q ~rating:e ~score:<=0` (or `wolf -rating:s` + `wolf score:<=0`) |
