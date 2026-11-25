# Tagging Guidelines (`e621:tags`)

> **Source:** [e621:tags](https://e621.net/wiki_pages/show_or_new?title=e621:tags)  
> **Last Updated (e621):** `2025-12-01T11:09:33.972-05:00`

Tags are keywords describing posts so users can find content they like and filter/blacklist content they dislike. Tags belong to categories and interact via [Aliases](https://e621.net/wiki_pages/show_or_new?title=e621:tag_relationships#Aliases), [Implications](https://e621.net/wiki_pages/show_or_new?title=e621:tag_relationships#Implications), and [Bulk Update Requests](https://e621.net/wiki_pages/show_or_new?title=e621:tag_relationships#BUR).

## Guidelines

### Tag What You See (TWYS)
- All **General** category tags must be directly evident within the post itself (outward visual appearance, not artist lore or external text).
- Example: a character who appears male must be tagged `male` even if lore says otherwise; use **Lore** tags to document non-visible lore/identity.
- **Character** and **Species** tags are partially TWYS: external info can help identify ambiguous depictions, but cannot actively contradict what is visually depicted.
- **Artist**, **Contributor**, **Copyright**, and **Meta** tags are valid when objectively true.

### Minimum Tag Requirements
- Posts are expected to have at least **10 General, non-implied tags** upon upload (Artist, Character, Species, Copyright, Lore, Meta, Invalid, and auto-implied tags do not count toward the 10).
- Eased only for extremely simplistic posts (e.g., `zero_pictured`) where 10 distinct tags don't reasonably apply.
- Contentious or objectionable content (including extreme/unusual fetishes) must always be tagged upon upload.

### Forbidden Characters
- Only ASCII English letters, numbers, and allowed symbols (no Unicode or non-English letters).
- Reserved / disallowed in new tags:
  - `%`, `,`, `#`, `\`, `*` anywhere in the tag
  - `-`, `~` as the first character

## Tag Categories

### Artist (Category `1`, `#F2AC08`)
- Identifies the creator(s) of the artwork (not uploader, editor, or commissioner).
- Use `unknown_artist` if unidentified, or `anonymous_artist` if the artist wishes not to be named.
- Special non-artist tags deliberately typed as Artist for visibility:
  - `avoid_posting`, `conditional_dnp`
  - `epilepsy_warning`, `sound_warning`, `jumpscare_warning`
  - `unknown_artist_signature`

### Contributor (Category `2`, `#C0C0C0`)
- Significant non-primary creative contributors (not the main artist):
  - Voice actors: suffixed with `_(va)`
  - Character modelers: suffixed with `_(modeler)` (when they made the model but not the post composition)

### Character (Category `4`, `#00AA00`)
- Identifiable fictional or real-world individuals visible in the post (fursonas, copyrighted characters, fan characters, statues/kigurumi/album covers depicting them).
- Use `unknown_character` for owned/real-world characters whose name isn't known.

### Copyright (Category `3`, `#DD00DD`)
- Recognizable brands, franchises, companies, parodies, holidays (`christmas`, `easter`, `halloween`), and `real_world`.

### Species (Category `5`, `#ED5D1F`)
- Real and fictional species (`feline`, `canine`, `equid`, `scalie`, `robot`, `pokemon_(species)`, `human`, etc.).
- Use `unknown_species` (identifying features present, species unknown) or `ambiguous_species` (completely undeterminable).

### General (Category `0`, `#B4C7D9`)
- Everything else: genders, anatomy, clothing, objects, locations, poses, actions, fetishes, etc. All new untyped tags default to General.

### Meta (Category `7`, `#FFFFFF`)
- Technical/post facts rather than depicted content (`hi_res`, `16:9`, `1:1`, `animated`, `sound`, years like `2025` through `6th_century_bc`). Many are auto-added by the site or bots.

### Lore (Category `8`, `#228822`)
- Non-visible background/intent information outside TWYS (e.g., `herm_(lore)` to supplement TWYS gender tags, or non-obvious relationship/fetish tags like `incest`). Does *not* replace TWYS tags. New lore tags are requested on the forums.

### Invalid (Category `6`, `#FF3D3D`)
- Tags too ambiguous or broad to be useful; replace them with more specific tags rather than simply stripping them.

## Changing Tag Category

- Once a tag reaches **100+ posts**, its category locks and requires a Bulk Update Request (or Admin action).
- Creating a wiki page with a category prefix (e.g. `character:foo`) does **not** change the tag's category.
- Three methods for unlocked tags (`< 100` posts):
  1. Add the tag to a post → open its tag info (`?`) → **Edit Tag** → pick category (`PATCH /tags/{id}.json`).
  2. Find an existing tag at `/tags` → **Edit** → change category.
  3. For a **brand-new** tag, prefix it when tagging a post (e.g., `character:a_furry_man`, `artist:name`, `species:wolf`).
