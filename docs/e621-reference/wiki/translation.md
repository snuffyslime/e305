# Translation & Notes Guidelines (`e621:translation`)

> **Source:** [e621:translation](https://e621.net/wiki_pages/show_or_new?title=e621:translation)  
> **Last Updated (e621):** `2026-11-08T14:51:12.053-05:00`

Guidelines for translating non-English content via Notes, post descriptions, translation edits, and non-English tag names on e621.

## Policy Summary

- **Quality:**
  - Avoid trivial, low-quality, or inaccurate translation notes, translated descriptions, and image edits.
  - Add `translation_check` or `description_check` when uncertain about translation accuracy.
  - Always verify and edit outputs from dictionaries, OCR, or machine translators.
- **Collaboration:**
  - Do not edit-war in notes or descriptions.
  - **Only English translations** belong in notes and post descriptions; non-English translations belong in **comments** only.
  - Explain corrections thoroughly when fixing someone else's work.
- **Tag Naming:**
  - Check authoritative sources (or established fan translations) for character and copyright tags.
  - Check artist usernames across social networks or conventional transliteration for artist tags.

## Machine Translations

- Unedited machine translations are treated as low-quality when obviously mechanical (wrong negation, missing context/slang, wrong gendered pronouns in pro-drop/genderless languages, hallucinated phrases, missing translator's notes).
- Acceptable only for trivial text where human output matches, and `translation_check` should be added whenever unsure.

## Translation Edits of Images & Videos

- A `translation_edit` (baked-in translated image/video) must satisfy **both**:
  1. Accurate English translation of text/audio.
  2. High-quality, non-trivial visual edit (readable font matching original style, proper redrawing instead of blurring/boxes, based on the highest-quality original source, no third-party signatures).
- Otherwise the edit may be deleted or replaced.

## Formatting Tricks & Templates

### Translated Post Descriptions
Descriptions do not override Tag What You See (TWYS) general tags, but can clarify `_(lore)` tags. Recommended DText template:
```text
[i]Title/description from (source):[/i]
[section,expanded=Title in source language, or "(source language) Description"]
[/section]
[section,expanded=Title in English, or "Translated Description"]
[/section]
```
(Drop `,expanded` for very long descriptions.)

### Translator's Notes Inside Image Notes
Use `[sub]...[/sub]` for small translator's notes explaining idioms, puns, or cultural context:
```text
Beg! [sub]In Japanese, "chinchin" means both "penis" and "beg (for an animal)."[/sub]
```

### Non-English Translations (Comments Only)
```text
I have translated this post to (target language).
[section=日本語訳 ("x Translation" in your target language)]
[/section]
[section=日本語説明 ("x Description" in your target language)]
[/section]
```

## Name Translation Style Guide

- **Artists:** Don't translate; check romanized display names on Twitter/FurAffinity/etc. Use the artist's preferred romanization; add `_(artist)` if it collides with a common word.
- **Characters:** Prefer authoritative English names (or widely adopted community/fan-translation names; alias alternate transliterations). Rare exceptions preserve deliberate wordplay/references lost in official localization. Disambiguate collisions with artist name or media title.
- **Copyrights:** Prefer authoritative English titles (or established fan-translation titles). Don't automatically treat decorative English subtitles as the canonical title unless the community uses them.

## Handling Bad Translations & Abuse

- **Major errors:** Post a comment with the original transcript and clear explanation of the errors before/when fixing.
- **Minor nuance/context gaps:** Fix the note directly and add a `[sub]TN: ...[/sub]` explanation.
- **Reportable translation abuse** (via [Report Post](report_post.md) / tickets):
  - Edit-warring in notes
  - Adding non-English notes on English posts, or replacing English notes with non-English notes
  - Repeatedly forcing unjustified translations or trivial/low-quality edits
  - Submitting unchecked machine translations without `translation_check`

## Related API

- Interactive notes CRUD & history: `GET/POST /notes.json`, `PUT/DELETE /notes/{id}.json`, `PUT /notes/{id}/revert.json`, `GET /note_versions.json` — see [Posts & Media API](../api/posts-and-media.md#notes).
