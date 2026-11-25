# Report Post (`e621:report_post`)

> **Source:** [e621:report_post](https://e621.net/wiki_pages/show_or_new?title=e621:report_post)  
> **Last Updated (e621):** `2023-02-07T08:32:32.485-05:00`

If you are the artist or copyright holder of an image and want it permanently deleted, file a [takedown request](https://e621.net/static/takedown) instead.

## How to Report a Post

1. Click **Report** on a post page (creates a post report ticket via `POST /tickets.json` with `ticket[model_type]=Post`).
2. Select the appropriate reporting reason from the list.
3. Add relevant details in the additional information field (e.g., which tags are being abused, or why a file/source is malicious).
4. Submit the complaint — it enters the ticket center for admin review.

## Reporting Reasons

- **Malicious File:** Files containing malicious code or hidden attached files.
- **Malicious Source:** Sources linking to malicious websites/pages.
- **Description Abuse:** Post descriptions used to harass someone or vandalize a valid description.
- **Note Abuse:** Notes in non-English languages, insulting users, or completely unrelated to the image.
- **Tagging Abuse:** Adding wrong tags, removing valid tags, or creating insulting tags.

## See Also

- [Flag for Deletion](flag_for_deletion.md)
- API endpoint: `POST /tickets.json` in [Users & Social API](../api/users-and-social.md#tickets)
