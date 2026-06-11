# luma

Auto edit your photos in your own style.

Luma learns the look of photos you've already developed ("styles" — reference photos you pick from your library) and develops new photos to match, using a Metal/MPS color-match pipeline with an adjustable intensity. Edits save back to your Photos Library (in place or to the Luma Edits album).

## Shortcuts / App Intents (1.5.0+)

Luma exposes its edit pipeline to the Shortcuts app and Siri:

| Intent | What it does |
| --- | --- |
| **Apply Style** | Develops a photo (library photo or image file) in a chosen Luma style at 0–100 intensity; leave the style empty to auto-match. Returns the styled image file for chaining. |
| **List Styles** | Returns all saved Luma styles (with thumbnails). |
| **Get Setting / Set Setting** | Read/change Default Intensity and Update Original Photos. |

The "Edit with Luma" App Shortcut is available from Spotlight/Siri with no setup, and your styles are indexed in Spotlight.

## Development

- Open `Luma.xcodeproj` (filesystem-synchronized groups — new files under `Luma/` and `LumaTests/` are picked up automatically).
- Unit tests: `xcodebuild test -project Luma.xcodeproj -scheme Luma -only-testing:LumaTests -parallel-testing-enabled NO -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'`
- The App Intents route through `StyleEditPipelineProtocol` (`Luma/AppIntents/StyleEditPipeline.swift`); tests inject a mock via `EditPipelineProvider.make`.

See [CHANGELOG.md](CHANGELOG.md).
