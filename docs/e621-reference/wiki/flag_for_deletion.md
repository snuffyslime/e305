# Flag for Deletion (`e621:flag_for_deletion`)

> **Source:** [e621:flag_for_deletion](https://e621.net/wiki_pages/show_or_new?title=e621:flag_for_deletion)  
> **Last Updated (e621):** `2026-11-12T12:56:29.912-05:00`

> **Artists!**  
> If you are the artist/copyright holder of art on this site and want it removed, file a [takedown request](https://e621.net/static/takedown) instead of flagging for deletion.

## How to Flag for Deletion

1. Click **Flag** on a post page (`POST /post_flags.json`).
2. Select the appropriate reason from the list. When linking another post (e.g., duplicate/inferior version), include the exact parent post ID.
   - If multiple options fit, pick the **uppermost, correct option**.
3. Submit the flag.
4. The post enters the moderation queue (`status:flagged`) to be reviewed by approvers.
5. An approver either deletes or approves/reapproves the post.

## Valid Flag Reasons

1. **Does not meet the uploading guidelines** — Fails site standards (artistic worth, quality, relevancy, etc.). Personal dislike is *not* a valid reason; use your blacklist instead.
2. **Young human-like character in an explicit situation** — [human](https://e621.net/wiki_pages/show_or_new?title=human)/[humanoid](https://e621.net/wiki_pages/show_or_new?title=humanoid) young characters depicted sexually or explicitly nude.
3. **The artist of this post is on the avoid posting list** — Artist has Do Not Post (DNP) status (check [conditional_dnp](https://e621.net/wiki_pages/show_or_new?title=conditional_dnp) for exceptions).
4. **Paysite, commercial, or subscription content** — Patreon leaks, piracy reposts, paid packs, etc. (excludes artist-published [promotional material](https://e621.net/wiki_pages/show_or_new?title=promotional_material)).
5. **Trace of another artist's work** — Direct trace/copy of another artist's artwork. Leave details in comments or parent the post to the original if hosted on e621.
6. **Previously deleted** — Reupload of a previously deleted post. Leave details in comments or parent to the deleted post.
7. **Real-life pornography** — Real-life human or animal sexual/nude content. No exceptions. (Non-erotic photographs may be acceptable if otherwise within guidelines.)
8. **File is either corrupted, broken, or otherwise does not work** — Broken video or corrupted image; explain the issue in comments.
9. **Duplicate or inferior version of another post** — A superior (larger, less compressed, or artist-fixed) version already exists. Does *not* apply to edits or alternate versions.

If the issue does not match one of the above reasons, do **not** flag the post — consider [reporting the post](report_post.md) instead (for tag vandalism, description abuse, malicious files, etc.).

## Important Rules & Parenting Courtesy

- Flagged posts are not guaranteed to be deleted.
- **Never strip tags** from a flagged or deleted post — that is tag vandalism and results in disciplinary action.
- **Never flag** for an unfitting reason; use your [blacklist](blacklist.md) to hide content you dislike.
- **Parenting duplicates/inferior versions:** Parent the flagged post to the superior post before deletion so viewers can jump to the better version and users' favorites automatically transfer to the parent when the inferior post is deleted. See [e621:post_relationships](https://e621.net/wiki_pages/show_or_new?title=e621:post_relationships).

## See Also

- [Report Post](report_post.md)
- API endpoint: `POST /post_flags.json` in [Posts & Media API](../api/posts-and-media.md#post-flags)
