# e305 Design System (`docs/DESIGN.md`)

> **Authoritative reference for how e305 looks.** Every agent (and human) building or changing UI must read this file first, reuse the templates listed here, and keep this file up to date when a standard changes. If a screen needs something this file does not cover, add the new rule here in the same task.

The design language is **Material 3 Expressive** (`material_ui`, `useMaterial3: true`). All colors, shapes, and component themes come from `buildAppTheme()` in `lib/ui/theme/app_theme.dart`. Screens must **not** override them with one-off values.

---

## 1. Golden rules

1. **Never hardcode a `fontSize`.** Pick a text role from §2 (`theme.textTheme.<role>`). `copyWith` may change color, weight (`w600`/`w700` only), or height — not size.
2. **Never hardcode a color.** Use `Theme.of(context).colorScheme.*` (or the helpers in `lib/ui/post_viewer/tag_category_colors.dart` — e.g. `tagCategoryColor`, `ratingBadgeColor`, `ratingSolidBadgeColors`, `favoriteHeartColor`, `uploaderTagColor` — and `resolveDTextColor` in `lib/ui/widgets/dtext_view.dart`).
3. **Use the shared templates (§5)** instead of re-building pills, search bars, pager bars, banners, section headers, metric cards, status/rating/diff badges, dialogs, sheets, or empty states by hand.
4. **Do not use `dense: true`** on `ListTile` / `SwitchListTile` / `CheckboxListTile` / `PopupMenuItem` — it makes menu text smaller than the rest of the app. Also never pass `visualDensity: VisualDensity.compact` inside `AppActionPill` or on any interactive control (`TextButton`, `FilledButton`, `SegmentedButton`, `ActionChip`) where it shrinks the touch target below `44 dp`.
5. **Do not wrap labels in `FittedBox(BoxFit.scaleDown)`** — it shrinks long labels below the standard size. Use `maxLines: 1` + `TextOverflow.ellipsis` or natural wrapping.
6. **Test across the multi-condition matrix (§7)** — verify Light, Dark, and AMOLED Dark themes, narrow phones (`320 dp` wide), foldables/wide viewports, large text scales (`1.3×`–`2.0×`), and `leftHandedMode` with zero overflow.

---

## 2. Typography (text roles)

Sizes are the Material 3 default scale (`ThemeData(useMaterial3: true).textTheme`). Use the **role**, never the number.

| Role (`textTheme.*`) | Size / weight | Use for |
|---|---|---|
| `titleLarge` | 22 / w400 | Screen titles, bottom-sheet titles, dialog titles |
| `titleMedium` | 16 / w500 | **Card and list-item titles** (listing rows, settings category rows, wiki/pool/forum cards) |
| `titleSmall` | 14 / w500 | Section headers *inside* a card or sheet body |
| `bodyLarge` | 16 / w400 | Navigation-drawer items, `ListTile` titles, search bar text and hint, form field text |
| `bodyMedium` | 14 / w400 | Descriptions, subtitles, paragraph text |
| `bodySmall` | 12 / w400 | Meta lines (`by user · 3h ago`), captions, helper text, timestamps |
| `labelLarge` | 14 / w500 | Buttons, chips, pill labels (`Page N`), tabs |
| `labelMedium` | 12 / w500 | Group headers in the drawer (`BROWSE`, `TOOLS`), compact badges |
| `labelSmall` | 11 / w500 | Overlays on thumbnails (vote counts, `GIF` badge), tiny pills — **the smallest allowed text** |

Rules of thumb:
- A list item has **one** title role (`titleMedium` for cards, `bodyLarge` for `ListTile`) and **one** meta role (`bodySmall`). Do not mix `titleSmall` titles and `bodyLarge` siblings in the same list.
- Descriptions and meta text use `colorScheme.onSurfaceVariant`. Empty/sign-in descriptions (`ExpressiveEmptyState`, `ListingSignInGate`, `SectionPlaceholderScreen`) use `bodyMedium` (`14 sp`); `bodySmall` (`12 sp`) is reserved for metadata lines, captions, helper text, and timestamps.
- Drawer destinations (`NavigationDrawerDestination`) and drawer `ListTile`s (`_buildDrawerTile`) both render at `bodyLarge` (`16 sp`, `w600` selected / `w400` unselected) with `tileHeight: 56` and **no** `FittedBox(BoxFit.scaleDown)`.
- Anything below `labelSmall` (`11 sp`) is forbidden; if something doesn't fit, shorten the text or allow wrapping.

---

## 3. Sizes

### 3.1 Buttons & touch targets

| Element | Size | Notes |
|---|---|---|
| Minimum touch target (any tappable) | **44 × 44 dp** (48 for Material default tap padding) | |
| Icon button (normal) | 48 × 48 (Material default) | `IconButton`, app bar actions |
| Icon button / menu **inside a bottom pill** (`AppActionPill`, `AppPagerPill`) | **44 × 44** (`kBottomChromeIconButtonSize`) | Locked via `AppBottomPill` (`fixedSize: 44×44`, `VisualDensity.standard`, uniform `colorScheme.onSurfaceVariant` foreground + `24dp` icon size matching `Refresh`, while preserving active `IconButton.filledTonal` toggle colors) and `_PillSlot` for `IconButton`, `IconButton.filledTonal`, `PopupMenuButton`, `ListingCreateButton`, `ListingSortMenuButton<T>`. Callers must **not** pass `visualDensity: VisualDensity.compact` or `padding: EdgeInsets.all(8)`. |
| Icon button **inside the search bar** (`AppBottomSearchBar`) | **40 × 40** (`kBottomChromeSearchBarIconSize`) | Applied automatically by `AppBottomSearchBar` (`fixedSize: 40×40`, `padding: EdgeInsets.zero`, `VisualDensity.standard`). **Only** Hamburger Menu (or leading icon) and Send/Submit (`AppSearchBarSubmitButton`) live inside the bar. |
| Icon glyph | 24 (20 in dense chips, 18 inside 28-dp avatars) | |
| `ElevatedButton` / `FilledButton` / `FilledButton.tonal` / `OutlinedButton` / `TextButton` / `SegmentedButton` | min height **44** (theme, `StadiumBorder()`) | Prefer `FilledButton` over `ElevatedButton`. |
| Chips (`FilterChip`, `ChoiceChip`, `ActionChip`) | M3 default (32 visual height, 48 tap target, `12 dp` radius) | Label role `labelLarge`; do not shrink with `VisualDensity.compact` + `shrinkWrap` |

### 3.2 Bottom chrome (floating, bottom of every feed / listing / tool screen)

| Element | Size |
|---|---|
| Pager pill `[ ‹ Page N › ]` (`AppPagerPill`) | **Disabled everywhere** (`shouldShowPageSwitcher(context) == false`) — hidden on both desktop (`Linux`/`Windows`/`macOS`) and phones (`Android`/`iOS`), which use horizontal swipe gestures and keyboard shortcuts (`Ctrl+←/→`, `Alt+←/→`, `PageUp/PageDown`, `Ctrl+G`) with a transient fading `Page N` badge instead |
| Action pill (`AppActionPill`) | **48 high** (`kBottomChromePillHeight`), **horizontal `Row`** of `44 × 44` slots (`4 dp` horizontal padding, horizontally scrollable fallback on narrow screens) across both mobile and desktop, holding every non-menu/non-send action (Filters, Save, Sort, Create, Clear when non-empty) with **Refresh pinned at the very right**. On desktop menus **without a search bar** (`ListingFloatingBottomActions`, `shouldDockFloatingActionsTopRight`), the floating action pill docks cleanly to the **top-right corner** without a bottom scrim. Accepts optional explicit `Axis? axis` override. |
| Search bar (`AppBottomSearchBar`) | **54 high** (`kBottomChromeSearchBarHeight`), max width 720, 6 dp horizontal padding |
| Gap between stacked rows | **8 dp** (`kBottomChromeGap`) |
| Dock outer padding | `fromLTRB(12, 12, 12, 10)` plus the safe-area inset |
| Max width on wide screens | **720 dp** (`kBottomChromeMaxWidth`), centered |
| Elevation (pills + search bar) | **3** (`kBottomChromeElevation`) |

---

## 4. Spacing, shape & elevation

**Spacing scale (4-dp grid):** `4 · 8 · 12 · 16 · 24 · 32`. Use these only.

| Where | Value |
|---|---|
| Listing/list horizontal padding | **12** (matches the bottom chrome so cards align with the pills) |
| Sheet / dialog content padding | **16** (horizontal), **16–24** (vertical) |
| Card inner padding | **12–16** |
| Gap between list cards | **8** |
| Gap between a title and its meta line | **2–4** |
| Gap between sections inside a sheet | **16** |

**Corner radii**

| Component | Radius |
|---|---|
| Cards | **20** (`CardThemeData`) |
| Navigation drawer (outer edge) | **24** (`DrawerThemeData`) |
| Bottom sheets (top corners) / Dialogs | **28** (`BottomSheetThemeData`, `DialogThemeData`) |
| Popup menus / Menus / Inputs / SnackBars / Inner tiles | **16** (`PopupMenuThemeData`, `MenuThemeData`, `InputDecorationThemeData`, `SnackBarThemeData`, `ListTileThemeData`) |
| Small inner pills, chips, thumbnails inside cards, tooltips | **12** (`ChipThemeData`, `TooltipThemeData`, `AppRatingBadge`, `AppTagDiffChip`) |
| Floating chrome pills, search bar, buttons, segmented buttons, drawer indicator, status pills | **Stadium** (`AppBottomPill`, `SearchBarThemeData`, button themes, `NavigationDrawerThemeData.indicatorShape`, `AppStatusPill`) |

Off-grid radii and spacing (`10`, `14`, `18`, `22`) are forbidden — use `4 · 8 · 12 · 16 · 24 · 32` only.

**Elevation & borders:** floating chrome (pills, search bar, suggestion panels) = `3`; cards = `0` with a tonal surface (`surfaceContainerLow`/`High`); dialogs/sheets use theme defaults. AMOLED dark mode adds a hairline `outlineVariant` border (`amoledHairlineBorderSide(context)` at `0.42` alpha; `0.35` on non-AMOLED floating pills/search bar).

---

## 5. Reusable widget templates

Always build from these. They live in:

- `lib/ui/widgets/bottom_chrome.dart` — floating bottom area (pills, search bar, utility row)
- `lib/ui/listings/listing_scaffold_widgets.dart` — listing-screen wrappers (dock, pager, sign-in gate, state body) and listing-specific template re-exports
- `lib/ui/widgets/expressive_ui.dart` — sheets, dialogs, empty/error states, hinge-aware layouts, and general R2 shared templates
- `lib/ui/widgets/`, `lib/ui/tags/`, `lib/ui/search/`, `lib/ui/sections/` — shared rich text, image, autocomplete, blacklist, and section panel widgets

### 5.1 Bottom chrome (`bottom_chrome.dart` & `listing_scaffold_widgets.dart`)

The floating area at the bottom of every feed/listing screen is always:

```
Phone (Android / iOS — gesture paging, no pager pill):
                                   [ ⚙  ★  ＋  ✕  ⟳ ]  <- AppBottomUtilityRow = horizontal AppActionPill (Refresh at far right)
  ( ☰  Search tags…                              ➤ )   <- AppBottomSearchBar (Hamburger Menu + Send)

Desktop (Linux / Windows / macOS):
  [ ‹ Page N › ]                   [ ⚙  ★  ＋  ✕  ⟳ ]  <- AppBottomUtilityRow = AppPagerPill + horizontal AppActionPill
  ( ☰  Search tags…                              ➤ )   <- AppBottomSearchBar (Hamburger Menu + Send)
```

Desktop (Linux / Windows / macOS — horizontal AppActionPill):
[ ‹ Page N › ]                  [ ⚙  ★  ＋ ]    ← AppBottomUtilityRow = AppPagerPill + horizontal AppActionPill
( ☰  Search tags…              ✕   ⟳ )          ← AppBottomSearchBar
```

| Template | What it is |
|---|---|
| `AppLeftHandedModeScope` | Inherited widget wrapped around the app in `lib/main.dart` so every `AppBottomUtilityRow` (including `ListingBottomSearchDock` and `ListingFloatingBottomActions`) automatically flips `AppActionPill` to the left edge in left-handed mode. |
| `AppDrawerHostScope` | Inherited drawer-host wrapper provided by `_DrawerSwipeHost` with `AppDrawerHostScope.wrap(context, child)` so pushed detail routes (`ForumTopicDetailScreen`, `WikiArticleDetailScreen`, `SetDetailScreen`, recursive `[[wiki]]` links) inherit both the permanent big-screen `DesktopNavigationRail` (`width >= 840 dp`) / phone edge-swipe `NavigationDrawer` (`drawerEdgeDragWidth: 72`) and universal content-area horizontal swipe switching seamlessly. |
| `AppHorizontalSwipeScope` & `AppHorizontalSwipeDetector` | Passive `Listener` + `NotificationListener` content-area horizontal swipe engine (`lib/ui/widgets/horizontal_swipe_scope.dart`) that **never** enters Flutter's Gesture Arena (so vertical scrolling, diagonal thumb arcs, inner horizontal scrollers, and phone drawer drags never stall or lose gestures), with strict priority ordering (`modeTabs` → `filterChips` → `pager`), route-safe auto-registration across `AppSegmentedPillBar`, `ListingFilterChipStrip`, `ListingBottomSearchDock`, and `ListingFloatingBottomActions`, strict horizontal dominance (`|dx| >= 1.8 × |dy|`), child gesture suppression (`suppressCurrentGesture()`), and `72 dp` phone screen-edge exclusion (`excludeScreenEdges: !isBigScreen`) paired with generous `drawerEdgeDragWidth: 72` (past Android's system-back strip) plus passive mid-screen drawer fallback. |
| `DesktopNavigationRail` | Permanent collapsible big-screen navigation rail (`lib/ui/widgets/desktop_navigation_rail.dart`, shown when `width >= 840 dp` on both `SearchScreen` and all `_DrawerSwipeHost` standalone menus). Starts **collapsed** (`72 dp`, icons only, `>= 48 dp` stadium targets, hover `Tooltip` with section title + keyboard shortcut, pinned Settings & Customize Menu footer) and smoothly animates (`220 ms`, `Curves.easeOutCubic`) to **expanded** (`268 dp`, `bodyLarge` `16 sp`, `56 dp` row height, group headers, full Account card). Supports direct rail swipe to expand/collapse (mirrored on the right edge in `leftHandedMode`), `Ctrl+B`, and `☰` button toggle with persisted `AppSettings.desktopRailExpanded`. |
| `AppBottomPill` | The floating stadium container (border, elevation 3, `48×48` min size, `44×44` icon buttons with uniform `colorScheme.onSurfaceVariant` icon theme and `24dp` icon size matching `Refresh`, preserving active `IconButton.filledTonal` colors). Building block for `AppActionPill`, `AppPagerPill`, and the swipeable `AppBottomPill(floating: false)` top date-switcher pill (shared between `PopularArchiveScreen` and `SearchTrendsScreen` Daily Top Searches — placed directly on `colors.surface` with no dark outer wrapper box, matching `AppPagerPill` horizontal drag thresholds). |
| `AppActionPill(actions:, floating:, axis:)` | The floating pill holding **every search-bar button except Menu, Refresh, and Clear**: Filters, Save this search, Semantic search toggle, Sort, Create (＋), Mark all read, Whitelist checker, Feed options, Followed-tags settings, … Defaults to **horizontal** (`Row`, `48 dp` high, `4 dp` horizontal padding) on desktop (`Linux`, `Windows`, `macOS`) and **vertical** (`Column`, `48 dp` wide, `4 dp` vertical padding) on mobile (`Android`, `iOS`), with an optional explicit `axis` override. Pass plain `IconButton`s, `ListingSortMenuButton<T>`, or `PopupMenuButton(padding: EdgeInsets.zero, icon: ...)` — each gets a uniform `44 × 44` slot with uniform `onSurfaceVariant` styling. |
| `AppPagerPill(...)` | The swipeable/tappable `[ ‹ Page N › ]` pill. Pass `onTapPage` for jump-to-page. |
| `AppBottomUtilityRow(pager:, trailing:, mirrored:)` | Places the pager and action pill side-by-side, aligned along their bottom edge right above the search bar. When a horizontal desktop `AppActionPill` would crowd `AppPagerPill` on narrow windows (`320dp`–`500dp`) or `2.0×` text scale, stacks cleanly onto two rows without clipping or colliding. Defaults `mirrored` from `AppLeftHandedModeScope.of(context)` so left-handed mode flips the action pill to the left edge everywhere. |
| `AppSearchFocusSuppressionScope` | Inherited notifier (`ValueListenable<bool>`) used by drawer hosts and route transitions to suppress search-bar focus restoration so closing drawers, switching sections, or popping routes never auto-opens the soft keyboard. |
| `AppBottomSearchBar(...)` | The 54-dp floating M3 search bar (`40×40` internal buttons, uniform `onSurfaceVariant` icon theme, subtle `outlineVariant` hairline border with steady border, fill, and elevation during focus). **Only** a leading widget (Menu / search icon) and trailing **Clear** + **Refresh** go inside it. Whenever an upward search overlay (tag suggestions, quick-jump, pasted URL card, semantic translation, or cheatsheet prompt) is open, `AppBottomUtilityRow` hides so the overlay docks snugly `8 dp` (`kBottomChromeGap`) above the bar and constrains its height cleanly above the soft keyboard and below the status bar. Wraps `SearchBar(autoFocus: false)` in `ExcludeFocus` reacting to `ModalRoute.isCurrentOf(context)` and `AppSearchFocusSuppressionScope` so route returns and drawer transitions never steal focus back. |
| `AppSearchBarClearButton` | The standard `✕` inside the search bar. |

**Placement rule (applies to every screen with a search bar):**
- *Bottom of screen (strictly 3 elements max):*
  1. **Search bar (`AppBottomSearchBar`)**: Hamburger Menu button (`Icons.menu`, wired via `AppDrawerOpenerScope` / `AppRootDrawerOpener`), Clear (only when the field has text), Refresh.
  2. **Page switcher (`AppPagerPill`)**: directly above the search bar.
  3. **Action pill (`AppActionPill`)**: directly above the search bar alongside the pager (horizontal `Row` on desktop, vertical `Column` on mobile; flipped to the left edge in `leftHandedMode`), holding every other button.
- *Top of screen (directly below the `AppBar` title):* mode switchers (`AppSegmentedPillBar<T>`) and filter chip strips (`ListingTopFilterBar` wrapping `ListingFilterChipStrip<T>`). Never stack filter strips above the bottom search bar.
- Searchless screens (`ListingFloatingBottomActions`) put **all** actions, including Refresh, into the same `AppActionPill`.

Listing screens do not use the bottom chrome primitives directly — they use the wrappers in `lib/ui/listings/listing_scaffold_widgets.dart`:

| Wrapper / Template | Use |
|---|---|
| `ListingBottomSearchDock` | Screens **with** a search bar: pass `trailingActions` (Refresh is detected and kept inside the bar), `createButton`, `pager`, `leading`. Keep filter strips at the top using `ListingTopFilterBar`. |
| `ListingFloatingBottomActions` | Screens **without** a search bar — docks at the bottom-right on mobile (`Android`/`iOS`) and at the **top-right** (`shouldDockFloatingActionsTopRight`) without a bottom scrim on desktop (`Linux`/`Windows`/`macOS`). |
| `ListingTopFilterBar` | Uniform top-of-screen container (`padding: fromLTRB(12, 4, 12, 8)`) directly under `AppBar` for `ListingFilterChipStrip<T>` and other filter strips. |
| `AppSegmentedPillBar<T>` | Compact `44 dp` floating stadium pill-track mode selector (`surfaceContainerHigh` track, `primary` active pill) placed directly under `AppBar` across Popular Archive, Reverse Image Search, Search Trends, Forums, Tag Proposals (`TagProposalsScreen`), and Upload Post (`UploadPostScreen`). |
| `ListingPagerBar` | `AppPagerPill` + `ExpressiveDialog` jump-to-page dialog. |
| `ListingCreateButton` | The standard circular `＋` (`Icons.control_point_rounded`) for `New Pool`, `New Set`, … |
| `ListingStateBody` | Loading / error / empty wrapper rendering immediate glowing skeletons (`ExpressiveListingSkeleton`, `ListingSkeletonVariant.cards` / `.mediaCards` / `.postGrid`), directional page-switch animations (`DirectionalPageTransitionSwitcher` via optional `page` / `pageScopeKey`), and `ExpressiveErrorCard` / `ExpressiveEmptyState`. |
| `ListingSignInGate` | "Sign in for X" card for authenticated listings (`Expressive` icon badge, `bodyMedium` description, `FilledButton.icon`). |
| `ListingFilterChipStrip<T>` | Re-exported from `expressive_ui.dart` (also has `.chips` named constructor) — horizontally scrollable `ChoiceChip` strip with no fixed height so chips never clip at `2.0×` text scale. |
| `ListingSortMenuButton<T>` | Re-exported from `expressive_ui.dart` — uniform `44×44` `PopupMenuButton` (`padding: EdgeInsets.zero`) with non-dense checkmark rows. |

`SearchScreen` (Search, Feed, Hot, Favorites, Followed Tags, History) builds the same chrome from the primitives directly, with the user-configurable buttons from **Settings → Browsing → Search bar buttons** (`AppSettings.hiddenSearchBarButtons`). **Save this search** (`save_search`) is enabled by default (`AppSettings.defaultHiddenSearchBarButtons = {'search_mode'}`).

### 5.2 Expressive UI & shared R2 templates (`expressive_ui.dart`)

| Template | Use |
|---|---|
| `isAmoledDarkTheme` / `amoledHairlineBorderSide` | Detect pure-black AMOLED dark mode and build consistent hairline borders. |
| `HingeAwareTwoPane` / `shouldUseTwoPane` / `verticalHingeBounds` | Foldable-aware two-pane layouts that split cleanly around vertical hinges. |
| `showAdaptiveModalSheet` | Every modal bottom sheet (drag-handle bottom sheet on compact phones with optional `enableDrag: false` for custom two-stage swipe-to-expand sheets like `FiltersSheet`, `28dp` hinge-avoiding dialog on wide/foldable screens). |
| `ExpressiveHeaderBar` | Title row for sheets/dialogs (`40dp` shaped icon badge, wrapping title + optional `AppStatusPill`, optional subtitle and trailing actions). |
| `ExpressiveDialog` / `confirmExpressiveActionDialog` | Dialogs (`28dp` radius, shaped icon badge) and "Are you sure?" confirmations (`FilledButton`, never `ElevatedButton`). |
| `ExpressiveEmptyState` / `ExpressiveErrorCard` | Empty (`bodyMedium` subtitle) and error placeholders (`16dp` padding, `FilledButton.tonalIcon` retry). |
| `ExpressiveSpringScale` | Spatial spring scale animation (`Springs.expressiveFastSpatial`). |
| `AppStatusPill` / `AppMetaPill` / `AppRatingBadge` | Shared status/count pills (`AppStatusTone`, `StadiumBorder`), neutral icon+label metadata pills, and WCAG AA rating badges (`S`/`Q`/`E` or full labels, `12dp` radius). When interactive inside dense listing/detail cards (clickable entity/tag/alias/user/post metadata), keep natural compact pill height (no `44dp` outer wrapper inflating card spacing) and use `MaterialTapTargetSize.shrinkWrap` on card-inline `ActionChip`s while keeping full readable font sizes. For full-width tappable metric/summary rows inside hero cards (such as User Profile Feedback), use a `surfaceContainerHigh` tonal container (`16dp` radius, `>= 44dp` min height, AMOLED hairline border) holding semantic `AppStatusPill` badges and a trailing chevron. |
| `ExpressiveBannerCard` | Shared inline advisory, warning, status, or error banner (`ExpressiveBannerTone`, `16dp` radius, optional title/action/dismiss). |
| `AppSectionHeader` | Shared section header (`AppSectionHeaderVariant.standard` for cards/sheets, `groupLabel` for drawer/settings subgroup labels, optional trailing divider). |
| `AppMetricCard` | Shared KPI / stat / diagnostic card (`20dp` radius, `12dp`/`16dp` padding, optional accent dot, icon, subtitle, and `onTap`). |
| `AppTagDiffChip` | Shared compact tag/source/version diff chip (`AppTagDiffTone`, `12dp` radius, `labelMedium`, `8×4` padding — keeps tag clouds and diff cards dense without shrinking font size). |
| `AppSegmentedPillBar<T>` / `AppSegmentedPillOption<T>` | Compact floating stadium pill-track mode switcher (`44 dp` track height, centered & horizontally scrollable so `320 dp @ 2.0×` never clips). |
| `ListingFilterChipStrip<T>` / `ListingFilterOption<T>` | Centered, horizontally scrollable filter chip strip placed at the top of listing screens inside `ListingTopFilterBar` (no fixed height clipping). |
| `ListingSortMenuButton<T>` / `ListingSortOption<T>` | Uniform `44×44` sort menu button for `AppActionPill`. |

### 5.3 Shared rich text, media & panel widgets

| File | Exports | Purpose |
|---|---|---|
| `lib/ui/widgets/dtext_view.dart` | `DTextView`, `resolveDTextColor` | Native e621 DText renderer (headers `h1.`–`h6.` with or without trailing space such as `h5.Title`, `[code]`, `[quote]`, `[section]`, `[ltable]`, `[spoiler]`, `[sup]`/`[sub]` at `>= labelSmall` `11sp`, WCAG AA hex/named color resolution with `surfaceColor` support for AMOLED `#000000`). |
| `lib/ui/widgets/dtext_composer_field.dart` | `DTextComposerField`, `DTextInputMode`, `MarkdownDTextHelper`, `resolveDTextForSubmit` | Write/Preview DText & Markdown composer with `AppStatusPill` counters/warnings, compact `shrinkWrap` formatting toolbar (`Wrap` in dialogs/composers, single-row horizontal strip in compact docks like Forums reply), uniform `8dp` vertical spacing above/below the collapsed-by-default `"Generated DText"` card in Markdown mode, and automatic Markdown → DText conversion on submit. |
| `lib/ui/widgets/cached_post_image.dart` | `CachedPostImage`, `CachedPostImageProvider`, `computeGridDecodeWidth` | Priority-aware (`ImageFetchPriority.high` / `low`) cached image widget with `ExpressiveImageGlowPlaceholder` loading frame, 180ms fade-in, DPR/column-quantized grid decode sizing, and height-bounded `ResizeImagePolicy.fit` (`maxAspectHeightMultiplier = 3`) decoding so tall comics never OOM. |
| `lib/ui/widgets/glow_shimmer.dart` | `ExpressiveImageGlowPlaceholder`, `ExpressiveGridSkeleton`, `ExpressiveListingSkeleton`, `ListingSkeletonVariant` | Gemini-style M3 Expressive glowing loading placeholder and immediate menu-open skeleton grids/lists driven by a single shared `Ticker` (`RepaintBoundary` + `CustomPaint`, zero per-frame widget rebuilds, 30s burst cap, Light/Dark/AMOLED `ColorScheme` aurora waves, full `MediaQuery.disableAnimationsOf` + `TickerMode` reduced-motion support). |
| `lib/ui/widgets/page_transition_switcher.dart` | `DirectionalPageTransitionSwitcher` | Smooth directional page-switching animation (`220ms` `Curves.easeOutCubic`, 8% slide + fade; Next slides from right, Previous from left; ignores scope/section switches; respects reduced motion; bypassed completely when `enabled: false` in Infinite View without duplicating `ScrollController`/`GlobalKey`). |
| `lib/ui/widgets/dialog_controller_scope.dart` | `DialogControllerScope` | Owns `TextEditingController` lifecycle across dialog/sheet dismissal transitions. |
| `lib/ui/tags/tag_autocomplete.dart` | `TagSuggestionsPanel`, `TagAutocompleteService`, `CheatsheetTagSuggestion`, `SearchCheatsheetSuggestions`, `extractCursorToken`, `replaceCursorToken`, `appendTagsToController` | Shared color-coded autocomplete dropdown (`16dp` radius, standard non-dense `ListTile` with `bodyLarge` title and `bodySmall` subtitle); renders offline-instant `CheatsheetTagSuggestion` rows in Meta category color with `bodyLarge` title, `bodySmall` description (or `typo → description` for autocorrect), and `labelMedium` `'Metatag'` trailing label. |
| `lib/ui/search/blacklist_bar.dart` | `BlacklistBar`, `BlacklistEditorSheet`, `showBlacklistEditorSheet` | Compact collapsible feed blacklist summary/chips (`32dp` compact header actions & `shrinkWrap` rule chips without shrinking font size) and adaptive blacklist editor sheet (`showAdaptiveModalSheet`, `ExpressiveHeaderBar`, `ExpressiveBannerCard`). |
| `lib/ui/search/section_quick_jump_panel.dart` | `SectionQuickJumpPanel` | Floating quick-jump section panel (`elevation: 3`, `16dp` radius, `labelMedium` header, `bodyLarge` rows, `>= 48dp` row height). `_E621UrlQuickOpenCard` in `lib/ui/search/search_screen.dart` follows the exact same floating suggestion card geometry (`elevation: 3`, `16dp` radius, `>= 48dp` row height) for pasted `e621.net`/`e926.net` URLs. |
| `lib/ui/community/collection_preview_strip.dart` | `CollectionPreviewStrip`, `CollectionPreviewPostCache` | Reusable M3 Expressive horizontal preview strip (`12dp` rounded `CachedPostImage` tiles, WCAG AA solid rating badges, `GIF`/video indicators, `ExpressiveImageGlowPlaceholder` loading tiles, empty fallback) and account-scoped batch post cache shared by `PoolsScreen` and `SetsScreen`. |
| `lib/ui/post_viewer/post_suggestions_strip.dart` | `PostSuggestionsStrip`, `PostSuggestionsCache` | Reusable M3 Expressive horizontal `"Suggested for you"` strip rendered at the bottom of `PostViewerScreen` (`AppSectionHeader` + refresh `IconButton`, `12dp` rounded `CachedPostImage` cards, `AppRatingBadge`, `GIF`/`VID` badges, `labelSmall` stats footer, adaptive `2.0×` text-scale sizing, skeleton cards, quiet empty hiding, `ExpressiveBannerCard` retry fallback, bounded swipe-back LRU cache). |
| `lib/ui/sections/section_placeholder_screen.dart` | `SectionPlaceholderScreen` | Unified placeholder & sign-in advisory screen aligned with `ListingSignInGate`. |

**Post Grid Tile (`PostGridTile`) top-right `NEW` badge coordination rule:**
- Newly discovered Followed Tags posts render a top-right M3 Expressive `StadiumBorder` `NEW` pill (`colorScheme.primary` background, `colorScheme.onPrimary` foreground, `labelSmall` 11sp floor, `ValueKey('post_tile_new_badge_<id>')`).
- When both `NEW` and a media badge (`GIF` / `WEBM` / `SWF`, `ValueKey('post_tile_media_badge_<id>')`) are present on the same tile, they coordinate inside a single top-right cluster (`Wrap(alignment: WrapAlignment.end, spacing: 4, runSpacing: 4)` on standard tiles, compact single-line `Row` with `Flexible(child: mediaPill)` on compact-height tiles, and dedicated width budgeting in ultra-short tiles) with `left: isSelectionMode ? 32 : 4` so they never overlap each other, the top-left selection badge, or the bottom-right blacklist indicator (which shifts to `Alignment.bottomRight` on compact blacklisted tiles when any top-right badge is present).

### 5.4 Adding a new template

1. Put it in `lib/ui/widgets/` (or the listings scaffold file if listing-specific).
2. Use the size constants and text roles from this document — no magic numbers.
3. Add it to the tables above and add a widget test (see `test/ui/widgets/bottom_chrome_test.dart` for the pattern).
4. Update `docs/FEATURES.md`.

---

## 6. Navigation drawer, big-screen rail & menus

- **Big screens (`width >= 840 dp`) — Permanent collapsible `DesktopNavigationRail`:** Rendered permanently alongside content (`Row` with `[DesktopNavigationRail, Expanded(content)]`, mirrored to the right edge in `leftHandedMode`) across both `SearchScreen` and every `_DrawerSwipeHost` standalone screen. Defaults to **collapsed** (`72 dp`, icons only, `surfaceContainerLow` `Material` surface, `1 dp` inner `outlineVariant` / AMOLED hairline divider, `>= 48 dp` targets with M3 `secondaryContainer` stadium pill and `Tooltip` showing title + keyboard shortcut) and animates smoothly (`220 ms`, `Curves.easeOutCubic`) to **expanded** (`268 dp`) via direct rail swipe, the top toggle button, the search bar `☰` button, or `Ctrl+B`, persisting state in `AppSettings.desktopRailExpanded`. Standalone section switches use `_SectionHostPageRoute` (with synchronized `sharedScrollOffset` and `pushAndRemoveUntil` replacement) so the rail stays completely stationary while only the content pane softly crossfades (`160 ms`), and desktop nested routes use `_DesktopFadePageTransitionsBuilder` in `app_theme.dart` instead of full-window zoom transitions. Expanded rows strictly match drawer typography (`bodyLarge` `16 sp`, `56 dp` `minTileHeight`, `w600` selected / `w400` unselected, `AppSectionHeaderVariant.groupLabel` headers, zero `FittedBox(BoxFit.scaleDown)`).
- **Phones / narrow viewports (`width < 840 dp`) — Modal `NavigationDrawer`:** Slide-out `drawer` (`endDrawer` in `leftHandedMode`) with generous `drawerEdgeDragWidth: 72` (past Android's system-back gesture zone) plus passive mid-screen drawer swipe on Infinite View / leftmost boundary and the bottom search bar `☰` button, while keeping vertical scrolling and `AppHorizontalSwipeDetector` page/tab/filter switching completely conflict-free.
- Drawer destinations (`NavigationDrawerDestination`), drawer tiles (`_buildDrawerTile`), and expanded `DesktopNavigationRail` tiles all use **`bodyLarge` 16 sp** and **`tileHeight: 56`** (`NavigationDrawerThemeData.tileHeight = 56`, `minTileHeight: 56`, `StadiumBorder()` indicator/shape); the active item is `w600` on `secondaryContainer` and unselected is `w400` on `onSurface`.
- Never wrap drawer destination labels in `FittedBox(BoxFit.scaleDown)` — use `maxLines: 1` + `TextOverflow.ellipsis` or natural wrapping.
- Group headers use `AppSectionHeader(variant: AppSectionHeaderVariant.groupLabel)` (`labelMedium`, `w700`, letter-spacing `0.4`, `onSurfaceVariant`; Staff header uses `primary`).
- Popup menu items use the default `PopupMenuItem` text (`bodyLarge`) — never `dense: true`.
- Settings rows: title `bodyLarge`, subtitle `bodyMedium`/`bodySmall` in `onSurfaceVariant`; category rows `titleMedium`.

---

## 7. Checklist & multi-condition test matrix

Verify every UI change across the full multi-condition matrix:

| Axis | Required Conditions |
|---|---|
| **Themes** | Light (`buildAppTheme(brightness: Brightness.light)`), Dark (`Brightness.dark`), AMOLED Dark (`Brightness.dark, useAmoledDark: true`) |
| **Viewports** | Narrow phone (`320 × 568` / `320 × 640`), Standard phone (`412 × 915`), Foldable / Wide (`852 × 883` with vertical hinge & `>= 600` dialog mode) |
| **Text scales** | `1.0×`, `1.3×`, `2.0×` (`MediaQueryData(textScaler: TextScaler.linear(...))`) |
| **Handedness** | Standard right-handed and `leftHandedMode: true` (`AppBottomUtilityRow(mirrored: true)`, `endDrawer`) |
| **Assertions** | `tester.takeException() == null` (zero overflow), uniform `44×44` `AppActionPill` targets, `40×40` `AppBottomSearchBar` targets (leading/menu, clear, refresh only), `bodyLarge` `16sp` drawer label parity, `>= 4.5:1` WCAG AA contrast |

Pre-completion checklist:
- [ ] No hardcoded `fontSize`, hardcoded colors, `dense: true`, or `FittedBox(BoxFit.scaleDown)`.
- [ ] Text uses a role from §2; sizes/spacing/radii come from §3–§4 (`4 · 8 · 12 · 16 · 24 · 32`).
- [ ] Bottom chrome built from §5.1 templates; button placement follows the placement rule and no `VisualDensity.compact` is passed inside `AppActionPill`.
- [ ] Multi-condition test matrix above verified with zero exceptions/overflows.
- [ ] `dart analyze` and `flutter analyze` clean (`No issues found!`) and `flutter test` green.
- [ ] `docs/DESIGN.md` and `docs/FEATURES.md` updated if anything above changed.
