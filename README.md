<div align="center">

# e305

**A fast, open-source, Material 3 Expressive native client for e621 & e926**

*Zero WebViews · Zero Paywalls · Cross-Platform (Android, Linux, Windows, macOS & iOS)*

[![Version](https://img.shields.io/badge/version-0.7.0%20beta-6750A4?style=for-the-badge)](https://github.com/snuffyslime/e305/releases)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue?style=for-the-badge)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
[![Material 3 Expressive](https://img.shields.io/badge/Material%203-Expressive-B4BEFE?style=for-the-badge)](https://m3.material.io)
[![FOSS Ready](https://img.shields.io/badge/Android-FOSS%20%26%20Full-3DDC84?style=for-the-badge&logo=android&logoColor=black)](#downloads--build-flavors)

[![Patreon](https://img.shields.io/badge/Patreon-Support%20e305-FF424D?style=for-the-badge&logo=patreon&logoColor=white)](https://www.patreon.com/snuffyslime)

[Beta Status](#beta-status) · [Features](#features) · [Downloads & Build Flavors](#downloads--build-flavors) · [Community Milestones](#community-milestones) · [Building from Source](#building-from-source) · [Support e305](#support-e305)

<br />

<p align="center">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/1.jpg" width="18%" alt="e305 justified post grid and floating search bar" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/2.jpg" width="18%" alt="e305 Pools browser with comic preview strips" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/3.jpg" width="18%" alt="e305 Forums topic viewer with DText and inline reply" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/4.png" width="18%" alt="e305 Reverse Image Search via IQDB" />
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/5.png" width="18%" alt="e305 Upload Post screen with Single/Batch Pool and AI Suggest" />
</p>

</div>

---

## Beta Status

> **⚠️ `e305` is currently in Beta.**
>
> Core features are working and used daily, but the app still needs more polish, UI refinement, and bug fixing before a `1.0` release. Bug reports, UX feedback, and contributions are very welcome!
>
> - **Tested platforms:** **Android** and **Linux** are actively built and tested.
> - **Untested platforms:** **Windows**, **iOS**, and **macOS** builds are generated automatically via CI and are currently **untested** on real hardware — expect rough edges or platform-specific issues until dedicated testing is available.

---

## Why `e305`?

`e305` is built from the ground up with **Material 3 Expressive** directly on top of the native e621/e926 API — **no WebView wrappers, no ads, no tracking, and no locked features**.

- **100% Free Customization:** All **20 color palettes**, **Pure-Black AMOLED dark mode**, **Material You Dynamic Color**, and all **6 custom app icons** are free for everyone across every platform and build.
- **Followed Tags & Background Sync:** Follow tags and multi-tag rules (locally or synced with your account), run scheduled background sync on Android, get grouped artist notifications when new posts arrive, and spot newly discovered posts with dismissible `NEW` pills.
- **Complete Native Coverage:** Browse all **45 native sections** — not just posts, but Pools, Sets, Wiki, Tags, Artists, Comments, Forums, Blips, Notes, DMails, Tag Proposals, Popular Archive, Search Trends, Reverse Image Search, Search Forks, and full Staff Moderation tools.
- **SFW-First & Multi-Account Ready:** Defaults to `e926.net` on first run, supports anonymous browsing or signed-in accounts across `e926.net`, `e621.net`, or custom compatible hosts, and encrypts API keys natively in Android Keystore / Apple Keychain.

---

## Features

### Browsing, Search & On-Device Personalized Feed
- **3 Grid Layouts:**
  - **Infinite View** *(default)* — edge-to-edge Knuth-Plass justified rows preserving natural aspect ratios with smooth continuous scrolling and lookahead preloading.
  - **Justified (Paged)** — natural aspect-ratio rows with swipe and keyboard page navigation and smooth directional page-switch animations.
  - **1:1 Square** — uniform square grid with swipe/keyboard paging and keyset pagination past the 750-page numeric limit.
- **Search Forks & Saved Fork Sessions:** Fork any search into two independent side-by-side (or tabbed) branches with overlap indicators, and save/reopen local fork comparison sessions anytime (hideable in Settings → Browsing → Search bar buttons).
- **On-Device Personalized `Feed`:** Learns locally in SQLite from your favorites, followed tags (including combined AND/exclusion rules), votes, downloads, and explicit feedback — never from passive scrolling — mixing your established interests with occasional fresh discovery while respecting Safe Mode, blacklists, and account isolation.
- **Structured Invisible Filters:** Compact two-stage filter sheet for sort order (tap active sort to flip `↓`/`↑`), ratings, file types, score/favorite/comment thresholds, date ranges, dimensions, duration, file size, and boolean flags without cluttering the search box.
- **Offline-Instant Tag & Cheatsheet Autocomplete:** Syncs e621's daily tag, alias, and Avoid Posting exports into a local SQLite database for zero-latency autocomplete, typo autocorrect on metatags (`order:`, `rating:`, `type:`, etc.), live tag-category text coloring, and plain-English **Semantic Tag Search**.
- **Client-Side Blacklist Engine:** Full e621 rule syntax (`AND`, `-not`, `~or`, `*` wildcards, metatags, comments), synced with your account or run in **Local-only** mode with Hide or Blur toggles.
- **Native URL Routing & Quick Jump:** Paste any `e621.net` / `e926.net` URL straight into the search bar to open it natively, or press `Ctrl+K` (`Cmd+K` on macOS) for the universal Command Palette.

### Post Viewer & Media Playback
- **Visible-First Loading & Smooth Swiping:** Prioritizes currently visible images ahead of background preloading, opens menus immediately with soft glowing placeholders, and pre-caches **right-3 / left-2** adjacent posts so swiping feels instant.
- **Native Video Playback:** Android Media3/ExoPlayer (`video_player`) on Android and `media_kit` on desktop/iOS, with remembered mute state, double-tap `-5s`/`+5s` seek, **YouTube-style long-press fast-forward** (configurable `1.5×`–`3×` in Settings), pinch-to-zoom (`1.0x–5.0x`), and opt-in landscape autorotation in fullscreen.
- **Direct Media Sharing & Download on Favorite:** Tap Share to share either the post link or the **actual image, GIF, or video file** directly, and optionally auto-download posts whenever you favorite them.
- **Rich Post Details & Editing:** Accurate live vote/favorite counts, collapsible DText descriptions & inline comments, parent/child & pool strips, on-image notes toggle/editor, full post & multi-select batch editing, and both native **DText** and auto-converting **Markdown → DText** composers.

### Followed Tags & Background Sync
- Supports both **Local Mode** (unlimited followed tags & combined rules) and **Server Sync** (`favorite_tags` / `saved_searches`).
- Configurable Android WorkManager background sync (`15m` up to `30 days`) with lockscreen-private, **grouped per-artist notifications** that deep-link straight into Followed Tags.
- Marks newly found posts with a top-right **`NEW`** pill (auto-cleared as viewed, with a one-tap **Mark all as viewed** action and a Settings toggle to hide `NEW` pills completely).

### Uploads & Optional AI Auto-Tagger
- **Single & Batch / Pool Uploads:** Quota checking, one-tap URL whitelist & source auto-fixer, IQDB duplicate lookup, silent offline **Avoid Posting / Conditional DNP** enforcement, natural A–Z page sorting, 1-by-1 batch review, and automatic pool creation/appending.
- **Opt-In AI Auto-Tagger** *(off by default, human-review enforced)*:
  - **Offline Local ONNX Runtime** *(Android, Linux, Windows, macOS)* with built-in presets (`Z3D-E621-Convnext`, `EVA02-Large-E621`, `JTP-3 Hydra`, `WD-SwinV2-v3`) or any custom Hugging Face repository, with resumable background downloads.
  - **On-Device OS AI:** Google ML Kit **Gemini Nano** *(Android `full` flavor)* and **Apple Intelligence** (`FoundationModels` on supported Apple OS versions).
  - **Cloud / Local API:** Gemini Cloud, Claude, or any OpenAI-compatible endpoint (including local Ollama, LM Studio, or vLLM).

### Downloads, Cache & Backup
- **Resumable Background Downloads:** Atomic `.part` streaming with Android Foreground Service progress/cancel notifications, custom folder & Android SAF (`content://`) support, **39 filename template tokens** with subfolder support (e.g. `{artist}/e305_{artist}_{id}`), and a retroactive metadata filename updater.
- **Configurable Disk Cache & Data Saver:** Persistent LRU disk cache (`32 MB` – `50 GB`, default `1 GB`), separate Wi-Fi vs. Mobile Data image quality and preloading rules, and a strict **Data Saver** mode that pauses all background preloading.
- **Single-File JSON Backup & Restore:** Backs up settings, accounts, blacklists, View History, and Followed Tags (scrubbing API keys by default).

### Themes, Ergonomics & Desktop Support
- **20 Free Color Palettes:** `e305 Classic`, `Catppuccin`, `Dracula`, `Nord`, `Gruvbox`, `Tokyo Night`, `Rosé Pine`, `Solarized`, `Kanagawa`, `Everforest`, `One Dark`, plus 9 Material 3 Expressive palettes — all WCAG AA contrast-verified with **Pure-Black AMOLED dark mode** and **6 free custom app icons**.
- **Adaptive Ergonomics:** Bottom-first floating chrome, **Left-Handed Mode**, foldable hinge-aware two-pane layouts, permanent collapsible desktop **Navigation Rail** with smooth content-only menu switching, mouse-wheel post switching, and full keyboard-only navigation (`F1` / `?` for the shortcut sheet).

### Staff & Moderation Tools
- **Role-Aware Access:** Automatically detects your account's privilege level (`Janitor`, `Moderator`, `BD Staff`, `Admin`, or approval-enabled `Former Staff`) so staff queues stay hidden for regular users by default, with an optional read-only **Staff Preview** switch in Settings.
- **Modqueue & Pending Posts:** Dedicated justified-card moderation queue with fast **Approve**, **Disapprove** (reason & note), **Flag**, **Delete / Undelete**, and inline post moderation bars inside the Post Viewer.
- **Staff Workbench (Two-Pane on Desktop, Tablets & Foldables):** Native master-detail hub bringing together **Post Replacements**, **Appeals Desk**, **Post Disapprovals**, **Ticket Moderation Queue**, **User Staff Lookup & Feedbacks**, **Alts & Spammer Cleanup**, **Post & Comment Vote Audits**, **Edit Histories**, **Staff Notes**, **Staff Wikis & Files**, **Takedown Processing**, and post utilities (**Unflag**, **Regenerate**, **Move Favorites**, **Bulk Reowner**, **Stuck DNP**, **Expunge**).
- **Admin & Tag Governance:** Native management for **Tag Aliases**, **Implications**, **Bulk Update Requests (BURs)**, **IP Bans**, **Email Blacklists**, **Search Trends**, **Exception Logs**, **Admin User Editor**, and **Site News**.
- **Public Transparency Logs (Open to Everyone):** Browse **Mod Actions**, **Bans**, **Post Events**, **Post Changes**, **Avoid Posting**, **Takedowns**, **My Tickets**, and **Upload Whitelists** natively even without staff permissions.

---

## Downloads & Build Flavors

All app features are identical and **100% free** across every build. Grab binaries from the [Releases](https://github.com/snuffyslime/e305/releases) page:

> **Store Release Status:** Official **Google Play Store**, **F-Droid**, and **IzzyOnDroid** listings are currently **pending**. Until those store releases go live, install directly from GitHub Releases below.

| Platform / Flavor | Package / Artifact | Store / Test Status | Proprietary SDKs | AI Auto-Tagger |
| --- | --- | --- | --- | --- |
| **Android — `foss`** *(GitHub / F-Droid / IzzyOnDroid)* | `e305-*-android-foss-<abi>.apk` | Tested on Android *(F-Droid & IzzyOnDroid pending)* | **None** (100% FOSS) | Local ONNX |
| **Android — `full`** *(GitHub / Google Play)* | `e305-*-android-full-<abi>.apk` / `.aab` | Tested on Android *(Google Play pending)* | ML Kit Gemini Nano | Local ONNX + Gemini Nano |
| **Linux (x64)** | `e305-*-linux-x64.tar.gz` | Tested on Linux | None | Local ONNX (bundled) |
| **Windows (x64)** | `e305-*-windows-x64.zip` | **Untested** (CI build) | None | Local ONNX (bundled) |
| **macOS *(Unofficial)*** | `e305-*-macos-unofficial.zip` | **Untested** (CI build) | None | Local ONNX + Apple FoundationModels |
| **iOS *(Unofficial Sideload)*** | `e305-*-ios-unofficial-unsigned.ipa` | **Untested** (CI build) | None | Local ONNX / Apple FoundationModels |

> **Android ABI tip:** Almost all modern Android phones use **`arm64-v8a`**. Older 32-bit devices use `armeabi-v7a`, and emulators/x86 tablets use `x86_64`.
>
> **Unofficial iOS / macOS note:** Until the [\$200 Apple Developer milestone](#community-milestones) is reached, iOS releases are published on GitHub as unsigned `.ipa` archives that can be sideloaded with **AltStore**, **SideStore**, **TrollStore**, or **Sideloadly**.

---

## Community Milestones

Every feature in `e305` is and will remain **100% free and open source**. Voluntary support goes directly toward funding official Apple platform support and dedicated development hardware:

| Milestone | Goal | What It Unlocks |
| --- | --- | --- |
| **\$200** | **Official iOS & macOS Release** | Covers Apple Developer Program fees so official signed iOS App Store and notarized macOS builds can be published (replacing unsigned sideloads). |
| **\$3,000** | **Proper Native iOS & macOS Versions** | Funds dedicated Apple hardware for full native iOS and macOS development, real-device testing, and platform-specific polish. |

---

## Support `e305`

Donations are **100% voluntary** — they never lock or gate features, and they directly support continued open-source development and the milestones above:

- **Patreon:** [patreon.com/snuffyslime](https://www.patreon.com/snuffyslime) — **includes early access to `e305` pre-releases** before public GitHub releases.

---

## Building from Source

### Prerequisites
- **Flutter `3.50+`** (Dart SDK `^3.14.0`)
- **Android builds:** Android SDK (API 26+ target), JDK 17
- **Linux desktop builds:** `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `libmpv-dev`

### Build Commands

```bash
# Install dependencies
flutter pub get

# Android — Pure FOSS APKs (F-Droid / IzzyOnDroid, zero Google SDKs)
flutter build apk --flavor foss --release --split-per-abi
# Add -Pe305.unsigned=true for unsigned F-Droid server builds

# Android — Full APKs for GitHub (includes ML Kit Gemini Nano)
flutter build apk --flavor full --release --split-per-abi \
  --obfuscate --split-debug-info=build/debug-info \
  --dart-define=E305_DISTRIBUTION=github

# Android — Google Play Store App Bundle (.aab)
flutter build appbundle --flavor full --release \
  --obfuscate --split-debug-info=build/debug-info \
  --dart-define=E305_DISTRIBUTION=play_store

# Linux (x64)
flutter build linux --release

# Windows (x64 — currently untested)
flutter build windows --release

# macOS (with bundled MIT ONNX Runtime — currently untested)
flutter build macos --release
./macos/scripts/bundle_onnxruntime.sh build/macos/Build/Products/Release/e305.app/Contents/Frameworks

# iOS (Unofficial unsigned build for sideloading — currently untested)
flutter build ios --release --no-codesign
```

### Android Release Signing
`android/app/build.gradle.kts` reads signing credentials from `android/key.properties` *(git-ignored)* or environment variables (`E305_KEYSTORE_PATH`, `E305_KEYSTORE_PASSWORD`, `E305_KEY_ALIAS`, `E305_KEY_PASSWORD`). For automated GitHub Releases in [`.github/workflows/release.yml`](.github/workflows/release.yml), add these four repository secrets:
- `E305_KEYSTORE_BASE64` (base64-encoded `.jks` keystore)
- `E305_KEYSTORE_PASSWORD`
- `E305_KEY_ALIAS`
- `E305_KEY_PASSWORD`

---

## Documentation

- [Implemented Features Reference (`docs/FEATURES.md`)](docs/FEATURES.md)
- [Material 3 Expressive Design System (`docs/DESIGN.md`)](docs/DESIGN.md)
- [Privacy Policy (`PRIVACY.md`)](PRIVACY.md)

---

## License

`e305` is free and open-source software licensed under the [GNU General Public License v3.0](LICENSE).

---

## Disclaimer

`e305` is an independent, unofficial open-source third-party client and is not affiliated with or endorsed by e621.net or e926.net. Users are responsible for complying with the terms of service, uploading guidelines, and local laws applicable to any host they connect to.
