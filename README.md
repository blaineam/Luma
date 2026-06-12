# luma

Auto edit your photos in your own style.

Luma learns the look of photos you've already developed ("styles" — reference photos you pick from your library) and develops new photos to match, using a Metal/MPS color-match pipeline with an adjustable intensity. Edits save back to your Photos Library (in place or to the Luma Edits album).

## Style intelligence (1.5.0 build 8+)

- **Descriptive style names** — every style gets a Vision-generated title like "Sunset · Beach · Warm tones" (on-device `VNClassifyImageRequest` labels + dominant-color tone buckets, `Luma/Logic/CPU/StyleTitleGenerator.swift`). Existing styles are named once on first launch (idempotent migration). User renames always beat generated titles.
- **My Styles screen** — the header Styles button opens a management screen (`Luma/UI/StylesManagerView.swift`) listing every style with its thumbnail and name, with rename, delete, and Update Styles actions.
- **Match ranking** — `ImageMatcher.findMatches` exposes the similarity scoring as a stable best-first ranking that powers auto-match, the picker's "Sort by match" toggle, and the Shortcuts below.

## Shortcuts / App Intents (1.5.0+)

Luma exposes its edit pipeline to the Shortcuts app and Siri:

| Intent | What it does |
| --- | --- |
| **Apply Style** | Develops a photo (library photo or image file) in a chosen Luma style at 0–100 intensity; leave the style empty to auto-match — and use **Match Rank** to develop with the nth-best match instead of the best. **Saves the developed photo to your Photos library** (into the "Luma Edits" album when full library access is granted) and shows it with a confirmation dialog — and still returns the styled image file for Shortcuts chaining. Invoked without a photo (Siri voice / Spotlight, where no picker can be shown), it offers your most recent photo behind a confirmation, and falls back to opening Luma's photo picker (style pre-selected) when Photos access or photos are unavailable. |
| **List Styles** | Returns all saved Luma styles (with thumbnails and descriptive names). |
| **List Style Matches** | Ranks all saved styles against a photo, best first, each with its similarity score (optional limit). |
| **Get Setting / Set Setting** | Read/change Default Intensity and Update Original Photos. |

The "Edit with Luma" App Shortcut is available from Spotlight/Siri with no setup, and your styles are indexed in Spotlight by their descriptive names and scene keywords (searching styles by name works in Shortcuts too).

Intent photo inputs are decoded through `IntentImageNormalizer` (`Luma/AppIntents/StyleEditPipeline.swift`): ImageIO thumbnailing downsamples full-resolution originals to a 2048 px long edge *while* decoding (bounded memory — required because Siri runs the intent in a background-launched process with a tight jetsam limit) and bakes EXIF orientation into the pixels, so HEICs and rotated camera JPEGs reach the Metal pipeline upright.

Intent results are persisted through `EditedPhotoSaver` (`Luma/AppIntents/EditedPhotoSaver.swift`): a bare Siri voice invocation silently discards a value-only intent result, so Apply Style saves the developed photo to the library (add-only authorization, requested when undetermined) and returns a dialog + snippet in addition to the file value. Save/authorization failures throw user-visible intent errors — never a silent success.

## Development

- Open `Luma.xcodeproj` (filesystem-synchronized groups — new files under `Luma/` and `LumaTests/` are picked up automatically).
- Unit tests: `xcodebuild test -project Luma.xcodeproj -scheme Luma -only-testing:LumaTests -parallel-testing-enabled NO -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'`
- The App Intents route through `StyleEditPipelineProtocol` (`Luma/AppIntents/StyleEditPipeline.swift`); tests inject a mock via `EditPipelineProvider.make`.

See [CHANGELOG.md](CHANGELOG.md).
