# Changelog

## 1.5.0 (build 9) — 2026-06-11

### Fixed
- **Siri photo prompt (QA: luma.intents.siri-phrase)** — invoking "Edit with Luma" (or Apply Style / List Style Matches without a photo) from Siri or Spotlight no longer dead-ends: the Photo parameter is now a plain `[.image]` `IntentFile` with a request-value dialog, so the system presents its photo-picker flow to supply the photo.
- **On-device style naming (QA: luma.names.picker / luma.names.migration)** — descriptive names now actually generate on devices:
  - The naming engine and launch migration now enumerate styles from disk (`ImageManager.styleIds`), not just the `.id_mapping.json` file — legacy installs whose refs predate the mapping (base64-named files, no mapping at all) were invisible to naming, so the migration "ran", named nothing, and stamped itself done. Legacy styles are adopted into the mapping (`setStyleTitle(createIfMissing:)`) pointing at their existing legacy-named files so rename/delete keep working.
  - Migration-flag ordering fixed: the done-flag is only persisted after a fully successful pass, and the migration re-runs whenever untitled (default-pattern "Style n") styles remain — a previously stamped flag no longer buries the bug.
  - **Title fallback ladder** — a descriptive title is now ALWAYS produced: confident Vision labels (≥ 0.3, max 2) + tone; otherwise the top-1 label (≥ 0.05) + tone (real photos often classify below the old hard 0.3 cutoff); tone-only as the floor. Vision errors still log and degrade to the tone bucket instead of silently leaving styles unnamed.

### Added
- **Regenerate Name** action in My Styles (swipe + context menu) — re-derives a fresh Vision title for one style on demand (an explicit request, so it replaces a user-set name too) and re-donates it to Spotlight.

### Testing
- 14 new unit tests: compose-title fallback ladder, legacy (pre-mapping) style discovery/adoption (`styleIds`, `createIfMissing`, delete-after-adoption), naming-failure reporting, migration flag-after-success + re-run-when-untitled + retry-on-failure, and regenerate-title semantics (replaces user titles, works on legacy styles, nil for missing styles).

## 1.5.0 (build 8) — 2026-06-11

### Testing
- **Style Spotlight donation suite** (`StyleSpotlightDonationTests`, 7 tests): `StyleIndexer` is now injectable behind a `StyleSpotlightIndexing` protocol (mocked `CSSearchableIndex`, Enter Space pattern), asserting delete-then-donate refresh on launch/style add/delete, donation titles + label/title keywords + thumbnails in the `CSSearchableItemAttributeSet`, rename re-donation with the new user title (no stale entries), empty-list purge, and donation despite a failed purge.

### Added
- **Descriptive style names (style intelligence)**:
  - Every style now gets a Vision-generated descriptive title like "Sunset · Beach · Warm tones" (on-device scene classification + dominant-color tone analysis). Existing styles are named automatically on first launch (one-shot, idempotent, background QoS).
  - Titles persist in ImageManager's id-mapping metadata (v2 schema, with transparent migration of the legacy v1 id→hash file) along with their source (`user`/`generated`) and classification labels.
  - **Rename anywhere**: long-press a style in the picker, or use the new My Styles screen. User names always beat generated ones; clearing a name brings the automatic title back.
  - Titles drive the Shortcuts entities (with partial, case-insensitive name/keyword search), Spotlight donations (labels become keywords), and the in-app picker labels.
- **My Styles management screen** — the Styles button in the header now stays put: before you have styles it picks them; afterwards it opens My Styles, listing every style with its thumbnail and name, with rename, delete, and Update Styles actions.
- **Smart match ranking**:
  - **List Style Matches** Shortcut — ranks all your styles against a photo, best first, each with its similarity score (and an optional limit), ready to chain into Apply Style.
  - **Apply Style → Match Rank** — when no style is given, choose which ranked match to develop with (1 = best, validated against your style count with a clear error).
  - The style picker gains a "Sort by match" toggle and shows style names under each thumbnail.

## 1.5.0 (build 7) — 2026-06-11

### Added
- **App Intents / Shortcuts support** (iOS 26 wave):
  - **Apply Style** — develop any photo (photo-library photo or image file) in one of your Luma styles, with an optional intensity (0–100, defaults to your Default Intensity setting). Leave the style empty to auto-match the closest style, exactly like in the app. Returns the styled image for chaining into other actions. Reports progress while developing.
  - **List Styles** — returns all of your saved Luma styles as entities (with thumbnails) for use in Shortcuts.
  - **Get Setting / Set Setting** — read or change Default Intensity and Update Original Photos from Shortcuts.
  - **App Shortcut** — "Edit with Luma" available in Spotlight and Siri without setup.
  - Styles are donated to Spotlight (IndexedEntity) on launch and whenever you update your style list.

### Fixed
- Test suite is now hermetic and deterministic: ImageManager tests account for the `.id_mapping.json` bookkeeping file, and Photos-library integration tests skip (instead of fail/hang) when the test host lacks Photos authorization.

## 1.4.2 (build 5)
- App Store screenshot automation, security hardening, prior releases.
