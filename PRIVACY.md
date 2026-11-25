# Privacy Policy for `e305`

**Effective Date:** November 25, 2026  
**Developer:** snuffyslime (`org.snuffyslime.e305`)  
**Source Code:** https://github.com/snuffyslime/e305

---

## 1. Summary

`e305` is an open-source, third-party client for e926 and other e621-compatible image boards.

- **No developer servers:** The developer does not operate any backend server that receives your data.
- **No analytics, ads, or tracking:** `e305` contains no advertising SDKs, analytics SDKs, or behavioral tracking.
- **On-device by default:** Your settings, preferences, history, followed tags, blacklists, and Feed personalization stay locally on your device.

---

## 2. Information Stored Locally on Your Device

To provide app features, `e305` stores the following data **locally on your device only**:

- **Account credentials & API keys:** If you choose to sign in to a compatible host, your API key is stored using Android Keystore (AES-256-GCM) on Android and Apple Keychain on iOS/macOS. You can also browse anonymously without signing in.
- **Preferences & app state:** Theme, layout, network/Data Saver preferences, blacklists, Followed Tags, View History, on-device Feed tuning signals, download records, and cached images/tag databases.
- **User-initiated backups:** If you export a JSON backup file, it is saved only to the local folder you choose. Account and AI API keys are excluded from backups by default unless you explicitly enable including them.

You can delete local data at any time from **Settings** (clear cache, remove accounts, clear history, reset Feed tuning) or by uninstalling the app.

---

## 3. Direct Third-Party Services You Choose to Connect To

Because `e305` is a client app, network requests go **directly from your device** to the services you choose to use:

1. **Image Board Host (`e926.net` by default, or any host you configure):**
   - Requests for posts, tags, comments, favorites, votes, uploads, and account settings are sent directly to your selected host and governed by that host's privacy policy.
2. **Voluntary Donations (Optional):**
   - On Android `full` / Google Play builds, voluntary in-app donations are processed directly by **Google Play Billing** under Google's Privacy Policy. `e305` never sees or stores your payment card or billing details.
   - Voluntary external support links open **GitHub Sponsors** or **Patreon** in your web browser only when tapped.
3. **Optional AI Auto-Tagging (Disabled by Default):**
   - **Local ONNX models:** Run completely offline on your device. Downloading a model fetches files directly from **Hugging Face** only when you initiate a download.
   - **Google ML Kit Gemini Nano / Apple Intelligence:** Run on-device through your operating system's local AI service only if you explicitly enable and invoke them.
   - **Cloud / Custom AI Providers (Gemini, Claude, OpenAI-compatible):** Only used if you explicitly enable AI tagging, select a cloud provider, enter your own API key, and tap Suggest Tags. Images sent for tagging go directly from your device to the provider you configured.

---

## 4. Data Sharing & Children's Privacy

- **No sale or sharing of personal data:** The developer does not collect, sell, rent, or share user data with third parties.
- **Age restriction:** `e305` is intended for adult users (18+) and is not directed to children under 13 (or the applicable age of digital consent in your jurisdiction).

---

## 5. Changes & Contact

Updates to this policy will be published in `PRIVACY.md` in the project repository. If you have questions or privacy requests, please open an issue at:

- https://github.com/snuffyslime/e305/issues
