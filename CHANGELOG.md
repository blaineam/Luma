# Changelog

## 1.5.0 (build 6) — 2026-06-11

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
