# Changelog

## Unreleased

### Changed
- **Mac app is Apple silicon only** — the Mac Catalyst build now compiles arm64 only (project-level `ARCHS[sdk=macosx*] = arm64`, `EXCLUDED_ARCHS[sdk=macosx*] = x86_64`). Apple's September 2026 guidance lets apps that require macOS 13+ drop Intel, and macOS 27 runs only on Apple silicon. iPhone/iPad builds are unchanged.

## 1.5.0 (build 13) — 2026-06-12

### Changed
- **Default develop intensity raised 50 → 70.** The Siri/Shortcuts default (and the in-app default for new styles) was 50, which produced an edit so subtle it was hard to tell anything had been applied. 70 makes the style clearly visible without looking overprocessed; users can still set any value 0–100 in Settings or per-intent.

## 1.5.0 (build 12) — 2026-06-12

### Fixed
- **Siri "Edit with Luma" silent no-op (QA: luma.intents.siri-phrase, round 2)** — build 11 fixed the crash, but the flow then "completed" with nothing to show for it: no saved photo, nothing on screen. Root cause: `ApplyStyleIntent.perform()` ended with `return .result(value: file)` — a **value-only** result. In the Shortcuts app that `IntentFile` feeds the next action, but a bare Siri voice invocation has no next action, so Siri **silently discards** the returned file: the edit really ran and was then thrown away. Fix, two halves:
  - **The edit is saved to your Photos library** (new `EditedPhotoSaver`, `Luma/AppIntents/EditedPhotoSaver.swift`): add-only authorization is checked (and requested when undetermined) before a `PHAssetCreationRequest` data save; with full library access the photo is also placed in the "Luma Edits" album like in-app saves. Authorization or save failures **throw** user-visible intent errors (`saveAccessDenied` points at Settings > Privacy & Security > Photos) — never a silent success.
  - **The result is shown**: the intent now returns a spoken/displayed dialog ("Developed with *<style>* and saved to your Photos.") plus a snippet of the developed image, alongside the same `IntentFile` so Shortcuts chaining is unchanged.
- Verified the rest of the silent-failure surface: the build-11 NSException traps (`PhotoLibraryManager` cloud-identifier mappings) aren't on the intent path, the memory-bounded decode still throws `invalidImage` on nil, and `develop()` throws on Metal/filter failure — no path returns success without output.

### Testing
- 11 new tests (271 unit/integration total + 24 UI, all green):
  - Intent saves the developed photo (and the latest-photo Siri path saves too), saved bytes decode and differ from the input, returned file == saved photo.
  - Save-denied and save-failed both **throw** instead of silently succeeding (regression guard for this exact bug), denied message names Settings.
  - `ensureAddOnlyAuthorization` ladder: authorized/limited pass without prompting, denied/restricted throw, notDetermined prompts and honors the answer.
  - Result-dialog wording (explicit style vs auto-match) and snippet thumbnail downsampling cap.
  - **Real-pipeline integration** (`StyleEditPipelineIntegrationTests`): `LumaEditPipeline.develop` (actual Metal `ColorMatchFilter`) on fixture gradients produces a non-nil output that measurably differs from the input at intensity 100, and stays close to it at intensity 0 — guarding against the style transfer silently no-oping in the intent context.

## 1.5.0 (build 11) — 2026-06-12

### Fixed
- **Siri "Edit with Luma" crash after the photo handoff (QA: luma.intents.siri-phrase)** — the confirmation worked, then the app process died and the edit never applied. Root cause: the latest-photo path hands the intent the **full-resolution original** (24–48 MP HEICs are typical), and `UIImage(data:)` + the Metal pipeline forced several full-size decodes (~200 MB of raw RGBA per copy at 48 MP) — far past the jetsam memory limit of an app process Siri launches in the background, which killed it right after the photo handoff. The in-app flow never hits this because it develops at ≤ 640 px. Fix: new `IntentImageNormalizer` decodes intent inputs via ImageIO thumbnailing, which **downsamples while decoding** (the full-res bitmap never materializes) to a 2048 px long edge (never upscaling) and **bakes EXIF orientation into the pixels** — so HEICs and oddly-oriented camera JPEGs arrive upright and memory-bounded. Both `ApplyStyleIntent` and `ListStyleMatchesIntent` now decode through it.
- **Photos cloud-identifier mapping crash** — `PHPhotoLibrary.localIdentifierMappings(for:)` / `cloudIdentifierMappings(forLocalIdentifiers:)` raise an Objective-C `NSInvalidArgumentException` ("key cannot be nil") on malformed identifier strings (e.g. corrupt/foreign iCloud KVS data) instead of returning `.failure` — and NSExceptions are uncatchable from Swift. Added `LumaExceptionCatcher` (tiny ObjC shim, bridged) and wrapped both mapping calls in `PhotoLibraryManager`, so corrupt identifiers degrade to "no mapping" with a log instead of crashing the app. This also fixes the 2 pre-existing `PhotoLibraryManagerIntegrationTests` crashes on Photos-authorized test hosts.

### Testing
- 6 new unit tests (260 total + 24 UI, all green): normalizer bakes EXIF orientation 6 into upright pixels with swapped dimensions (JPEG + HEIC, fixtures via `TestImageFactory.encodedData(image:type:exifOrientation:)`), downsamples an oversized photo to the 2048 px cap preserving aspect, never upscales small photos, returns nil for junk data; plus an end-to-end ApplyStyle latest-photo run asserting the image the pipeline's `develop` receives is already upright and size-capped (exactly where the crash lived).

## 1.5.0 (build 10) — 2026-06-11

### Fixed
- **Siri "Edit with Luma" dead-end, take 2 (QA: luma.intents.siri-phrase)** — build 9's request-value dialog couldn't actually work from a voice invocation: Siri cannot present a file/photo picker for `IntentFile` parameters, so it got stuck asking "which image?" in a loop. New UX:
  - The Photo parameter is now optional. Invoked without a photo (Siri voice / bare Spotlight), Apply Style defaults to your **most recent photo** behind a confirmation — "Edit your latest photo with *<style>*?" (or "…the best-matching style?") — with the photo's thumbnail shown in the confirmation snippet.
  - When the latest photo can't be fetched (Photos permission denied/restricted/not-yet-asked — a background intent can't show the prompt — or an empty/limited-empty library), the intent falls back to **continuing in the app**: Luma opens straight into the edits photo picker with the chosen style carried along, so the picked photos develop with that style instead of auto-matching (`EditPickerRouter` + `ForegroundContinuableIntent`).
  - Shortcuts-app invocations that pass a photo are unchanged (provider and confirmation are never consulted).
- **Flaky UI test** — `testAppPreservesStateAfterBackgrounding` asserted the foreground state immediately after `activate()` returns (a race; it read `runningBackground` mid-transition). It now uses the bounded `wait(for: .runningForeground, timeout:)`.

### Testing
- 10 new unit tests (254 total, all green, `-parallel-testing-enabled NO`): the `resolvePhotoSource` fallback ladder (explicit photo wins / latest photo / every provider failure → open-app), latest-photo develop with confirmation (message text incl. style name vs best-match wording, thumbnail pass-through, output filename), decline cancels without developing, no-access fallback never develops or confirms, explicit-photo path never touches the provider, and `EditPickerRouter` one-shot pending-style semantics. Photo provider and Siri confirmation are injected (`LatestPhotoProviderFactory` / `IntentConfirmerFactory`) so tests are hermetic — no PhotoKit, no Siri UI.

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
