# e305 Opaque-Box E2E Test Suite (`test/e2e/`)

## Overview
Requirement-driven, zero-network, deterministic Flutter E2E test suite exercising `e305` at its true UI/app boundaries (`E305App` and `SearchScreen` / feature screens) via:
- `test/e2e/harness/fake_fixtures.dart` — Canonical e621/e926 OpenAPI JSON builders (`ExtendedPost`, `ThumbnailPost`, `FullCurrentUser`, `Comment`, `Note`, `Pool`, `PostSet`, `ForumTopic`/`ForumPost`, `WikiPage`, `Tag`, `Blip`, `IQDB`, `Stats`, `SavedSearch`, `TagSubscription`).
- `test/e2e/harness/fake_e621_server.dart` — Stateful in-memory e621/e926 backend + `FakeE621HttpAdapter` (`Dio` `HttpClientAdapter`) supporting `e926.net` vs `e621.net`, Basic Auth enforcement, live fav/vote/post/user/community mutations, keyset (`b<id>`/`a<id>`) & numeric paging, fault injection queues, and request logging.
- `test/e2e/harness/fake_platform_channels.dart` — Scoped 1×1 PNG `HttpOverrides`, `Clipboard` / `url_launcher` / `path_provider` / `org.snuffyslime.e305/*` channel stubs, `InMemoryAppStorageService`, and `FakeVideoControllerTracker`.
- `test/e2e/harness/e2e_app_harness.dart` — `E2EAppHarness` with `.inMemory()` SQLite stores, zero-delay `ApiRateLimiter`, complete singleton/cache cleanup in `addTearDown`, and opaque-box UI drivers.

## Running the E2E Suite
```bash
/home/arch/Projects/fvm/versions/stable/bin/dart analyze lib test
/home/arch/Projects/fvm/versions/stable/bin/flutter test test/e2e/
```

## Tier Coverage Summary
| File | Tier | Scope |
|---|---|---|
| `tier1_browse_accounts_e2e_test.dart` | Tier 1 | Area A (Browse/Search/Filters/Paging/Hot/Square), Area B (Drawer Customization/QuickJump/LeftHanded), Area C (Favorites & Votes), Area H (Onboarding/Multi-Account/`SiteSettingsScreen`/Permissions/`staffPreviewOverride`) |
| `tier1_personalization_viewer_community_e2e_test.dart` | Tier 1 | Area D (Followed Tags), Area E (History & Blacklist), Area F (PostViewer/Notes/Comments/Fullscreen/Editor), Area G (Settings/Theme/Backup/Markdown->DText), Area I (Pools/Sets/Forums/Wiki/Blips/IQDB/Tags/Stats) |
| `tier2_boundary_corner_e2e_test.dart` | Tier 2 | Boundary & corner cases across Areas A–I (empty results, >40 tags, >750/410, Data Saver, 503 HTML retry, 340dp vs 1024dp, `e926` safe mode, anonymous guards, batch partial failures, >500 server overflow & >35 local chunking, 2000-history FIFO cap, 840dp rotation video identity, `.swf`/null media, corrupt/scrubbed backup JSON, `401`/`422` validation, `/status.json` -> `/health` fallback) |
| `tier2_feed_and_menu_e2e_test.dart` | Tier 2 | Personalized Feed (`AppSectionId.feed`, `SearchSection.feed`, cold-start fallback, warm retrieval & reason tags, `"Not interested"` dismissal, `"Reset Feed tuning"`, `e926.net` safe-host isolation, all-filtered recovery, multi-account isolation, numeric paging) and reordered default menus |
| `tier3_cross_feature_e2e_test.dart` | Tier 3 | 8 pairwise cross-feature integration scenarios |
| `tier4_real_world_journeys_e2e_test.dart` | Tier 4 | 7 realistic multi-step end-to-end user journeys |
