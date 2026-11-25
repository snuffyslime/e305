# DText Formatting (`e621:dtext`)

> **Source:** [e621:dtext](https://e621.net/wiki_pages/show_or_new?title=e621:dtext)  
> **Last Updated (e621):** `2026-01-21T12:43:47.416-05:00`

DText is e621's custom text formatting language — a mix of Textile, MediaWiki, BBCode, and Markdown/Snudown — used in post descriptions, comments, forum posts, wiki pages, DMails, blips, pool descriptions, notes, tickets, and user profiles.

## Basic Inline Formatting

| Syntax | Result |
| --- | --- |
| `[b]Bold[/b]` | **Bold** |
| `[i]Italics[/i]` | *Italics* |
| `[s]Strikeout[/s]` | ~~Strikeout~~ |
| `[u]Underline[/u]` | <u>Underline</u> |
| `[sup]Superscript[/sup]` | <sup>Superscript</sup> |
| `[sub]Subscript[/sub]` | <sub>Subscript</sub> |
| `[spoiler]I'm a spoiler![/spoiler]` | Hidden spoiler text (click/tap to reveal) |
| `` `inline code` `` | `inline code` |
| `[color=red]I'm red![/color]` | Colored text (Privileged+ accounts only) |

### Colors (Privileged+ only)

| Syntax | Info |
| --- | --- |
| `[color=pink]Text[/color]` | Standard HTML color names |
| `[color=artist]Text[/color]` | Tag category names (`artist`, `species`, `character`, `copyright`, `general`, `meta`, `lore`, `invalid`) |
| `[color=#ff0000]Text[/color]` | 6-digit or 3-digit hex codes |

## Links

| Syntax | Behavior |
| --- | --- |
| `https://example.com` | Auto-linked URL |
| `<https://example.com/link_(test)>` | Angle brackets preserve trailing chars like `)` |
| `"A link":https://example.com/` | Link with custom label |
| `"A link":[https://example.com/link_(test)]` | Custom label + bracketed URL for special characters |
| `"A link":/users` | Relative site link |
| `[[simple background]]` | Wiki page link |
| `[[wiki page|Some Text]]` | Wiki link with custom label |
| `[[mammal#equine]]` | Link to anchor on another wiki page |
| `[[#quote]]` / `[[#anchors|Custom]]` | Link to anchor on current page |
| `{{mammal -cat}}` | Link to post search |
| `post #1234` | Link to post |
| `post changes #1234` | Link to post's tag history |
| `topic #1234` | Link to forum topic |
| `forum #12345` | Link to specific forum post |
| `comment #1234` | Link to post comment |
| `blip #1234` | Link to blip |
| `pool #1234` | Link to pool |
| `set #1234` | Link to post set |
| `takedown #1234` | Link to takedown request |
| `record #4321` | Link to user feedback record |
| `ticket #1234` | Link to complaint/username ticket |
| `thumb #12345` | Embedded post thumbnail preview |

## Block Formatting

### Quote
```text
[quote]Please quote me![/quote]
[quote=red]Colored left border quote (same color rules as [color])[/quote]
```

### Code Block
```text
[code]
std::cout << "Hello, World!";
[/code]
```
Content inside `[code]...[/code]` is monospaced and not parsed as DText.

### Headers
`h1. Header 1` through `h6. Header 6`.

### Lists
Use `*` for bullet items and `**`, `***` for nested lists:
```text
* Item 1
* Item 2
** Item 2A
** Item 2B
* Item 3
```

### Collapsible Sections
Can contain any DText except headers (page anchors do not work inside collapsed sections):
```text
[section]Collapsed block[/section]
[section=Some Title]Titled collapsed block[/section]
[section,expanded=Title]Expanded by default[/section]
```

### Tables
BBCode/HTML-style table:
```text
[table]
  [thead]
    [tr][th]Header[/th][th]Header[/th][/tr]
  [/thead]
  [tbody]
    [tr][td]Cell[/td][td]Cell[/td][/tr]
  [/tbody]
[/table]
```

Compact `ltable` (cells separated by `|`; cells cannot contain literal `|`):
```text
[ltable]
Header A | Header B | Header C
Cell A1  | Cell B1  | Cell C1
[/ltable]
```

## Escaping & Anchors

- Escape DText with inline backticks (`` `...` ``) or `[code]...[/code]`.
- Escape a literal backtick with a backslash (`\``).
- Define an anchor anywhere with `[#anchor_name]` (letters, numbers, and underscores only; hidden when rendered) and link to it via `[[#anchor_name]]` or `[[page_name#anchor_name]]`.

## API Note

To render DText server-side via the API (including resolving `thumb #12345` posts), use `POST /dtext_preview.json`. See [Tags, Artists & Wiki API](../api/tags-artists-and-wiki.md#dtext).
