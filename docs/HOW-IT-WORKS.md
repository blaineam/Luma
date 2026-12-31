# How Luma works

This is the darkroom door. Behind it are the edit pipeline, the masks, the Photos extension, the Shortcuts actions and the tests, along with a few lessons learned the hard way. If you only want nicer photos, the [readme](../README.md) is the friendlier place to start.

Luma learns the look of photos you've already developed ("styles" — reference photos you pick from your library) and develops new photos to match. The match is not a baked filter: it is fitted as a **set of adjustments you can keep editing**, rendered with Core Image, and stored on the asset as non-destructive `PHAdjustmentData`. Edits save back to your Photos Library (in place or to the Luma Edits album).

## The edit pipeline

| Piece | What it does |
| --- | --- |
| `LumaCore/Adjustments/LumaAdjustments.swift` | The recipe. Photos-app vocabulary (Exposure, Brilliance, Highlights, Shadows, Contrast, Brightness, Black Point, Saturation, Vibrance, Warmth, Tint, Sharpness, Definition, Noise Reduction, Vignette) plus White Point, Grain, four-channel tone curves, an eight-band hue/saturation/luminance colour mixer and split toning. Bipolar sliders are −1…1, unipolar 0…1. |
| `LumaCore/Adjustments/LumaToneMap.swift` | Every Light slider and both curve layers collapsed into one pure `Float -> Float`, fed to a single `CIColorCurves` pass. Monotone by construction (the shadow/highlight kernel is the integral of a strictly positive derivative), which the preview, the saved render and the solver's bisection all depend on. |
| `LumaCore/Adjustments/LumaColorCube.swift` | The mixer and split toning, baked into a 32³ colour cube. Band weights form a partition of unity, so hues between two families split proportionally. |
| `LumaCore/Adjustments/LumaRenderer.swift` | The Core Image chain, and RAW loading via `CIRAWFilter`. One shared `CIContext`. |
| `LumaCore/Adjustments/ImageSignature.swift` | A compact description of how a photo *looks*: histograms, chroma spread, per-hue-family statistics, shadow/highlight cast. The solver compares these, never pixels. Optionally **weighted per pixel**, which is how a signature can describe "the subject" or "the shadows" rather than the whole frame — weighting rather than cropping keeps a soft mask soft. |
| `LumaCore/Adjustments/StyleSolver.swift` | Fits a recipe to a reference: bisect the tonal sliders against the real transfer function, fit the residual as curves / mixer / split toning, then a bounded coordinate descent scored on real renders. Also fits **inside a mask** — for a content-describing mask the same mask is applied to the reference, so the fit is region against region. Returns nil rather than fitting to a region too small to measure. |
| `LumaCore/Photos/` | The Photos round-trip: `LumaEditPayload` (the `PHAdjustmentData` codec) and `LumaPhotoEditor` (`PHContentEditingInput`/`Output`). `Luma/Logic/Photos/LumaEditSaver.swift` is the app-side piece that knows how an edit reaches the library. |
| `LumaCore/Editor/` | The editor — live preview with pinch/pan and a compare toggle, sliders, curve editor, colour mixer, split toning, masks, per-step undo/redo, intensity, Match a Style. `AdjustmentsEditorContent` is the chrome-less editor the Photos extension embeds; `AdjustmentsEditorView` wraps it for in-app presentation. |
| `LumaCore/Adjustments/LensDistortion.ci.metal` + `LensDistortion.swift` | The radial lens-distortion warp, as a Core Image kernel. **Needs `MTL_COMPILER_FLAGS = -fcikernel`** — `OTHER_METAL_COMPILER_FLAGS` resolves in the build settings but never reaches the compiler under Xcode 27, and it must be set at **project** scope; at target scope it is ignored. The failure mode is silent: the library builds, and `CIWarpKernel` then reports *"Function does not exist in library data"*. `LensCorrectionTests.testTheDistortionKernelLoads` is the guard. |
| `LumaCore/Adjustments/LumaGeometry.swift` + `GeometryRenderer.swift` | Reframing: crop, straighten, perspective, quarter turns, mirroring — all as normalized parameters, applied before every other stage. The covering zoom that keeps empty corners out of the frame is bisected against the real content quad, since with a projective transform in play there is no closed form. |
| `LumaCore/Photos/LumaVideoRenderer.swift` | The same recipe applied to every frame, via `AVVideoComposition` + `AVAssetExportSession`. Content-aware masks are dropped from motion; the composition's render size is measured from the geometry rather than re-derived. |
| `LumaCore/Culling/SubjectAnalysis.swift` | What a photo is *of*, and the judgement built on it: subject detection (faces → animals → foreground segmentation, in order of how specific an answer they give), composition, expression and gaze. Split into a Vision half and a pure-arithmetic half — all the judgement is in the arithmetic half and is testable, because Vision's detectors do not run on the simulator. |
| `LumaCore/Culling/` | `PhotoQuality` (sharpness, face capture quality, clipping, contrast, and the score that orders a group) and `CullingAnalyzer` (the measures, feature prints, and the clustering). The clustering is a pure function over a distance closure, separate from Vision — it is the part with logic in it, and feature prints are unavailable on the simulator, so a Vision-coupled test would simply not run. |
| `LumaCore/Adjustments/HealSpot.swift` + `HealRenderer.swift` | Retouching, kept parametric: a spot is a centre, a radius, a feather and where its replacement comes from, so a blemish removal is still re-editable a month later. Applied straight after reframing and *before* the grade, so the repair is graded along with everything around it. The automatic source search scores candidates on **flatness first** — a patch containing another blemish is exactly what must not be cloned in, and it shows up as spread within the patch whichever way its edge runs. |
| `LumaCore/Masks/` | Masking: `LumaMask` / `MaskedLayer` / `LumaRecipe` (the model — masks are parameters, never stored pixels) and `MaskRenderer` (gradients from Core Image, range masks derived from the current render, subject/people from Vision, all delivered as alpha for `CIBlendWithMask`). |
| `LumaCore/Storage/PresetStore.swift` | Named presets and the recipe clipboard, both in the shared container. Deliberately not `UIPasteboard`: a look should not be lost because a phone number was copied in between, and it has to reach the extension. |
| `LumaCore/Storage/` | The style library on disk: `LumaStorage` (the shared App Group container plus the one-time move out of Documents), `ImageManager` (files + the id→hash mapping), `StyleLibrary` (the library as picker items). |
| `LumaPhotoEditing/` | The Photos editing extension (`PHContentEditingController`), so Luma's sliders are available from **Edit → ••• → Luma** inside the Photos app. It links **PhotosUI explicitly** (`-framework PhotosUI` in `OTHER_LDFLAGS`) — see the note below. |

### Masks

An edit is a `LumaRecipe`: reframing, global `LumaAdjustments`, an ordered list of `MaskedLayer`s each pairing a `LumaMask` with its own full recipe, and a list of retouch spots. Layers composite in order through `CIBlendWithMask`, each seeing what the previous ones produced.

| Mask | How it's built |
| --- | --- |
| Linear / radial gradient | `CILinearGradient` / `CIRadialGradient`, positioned by normalized points so a mask drawn on the 1600px preview means the same thing on the full-resolution render. |
| Luminance range | Rec.709 luminance via `CIColorMatrix`, then a `CIColorCurves` table that carves out the band. Measured on the *current* render, so the band tracks the other adjustments. |
| Colour range | A generated colour cube mapping RGB to a hue-distance weight, gated by saturation so greys are excluded. |
| Subject / Background | `VNGenerateForegroundInstanceMaskRequest`; Background is the same mask inverted. |
| People | `VNGeneratePersonSegmentationRequest`. |

### Design language

`LumaCore/Design/LumaDesign.swift` holds the rules and the scales. Two worth knowing before changing anything:

**Photo surfaces are a fixed neutral dark, chrome is not.** The reason is perceptual rather than stylistic — a bright surround biases how you read an image's exposure, so you over-brighten to compensate — and it applies in light mode too, which is why `photoGround` is a literal colour instead of a system one.

**Do not pair `lumaPhotoGround()` with `.environment(\.colorScheme, .dark)`.** It reads as the obvious companion and it does not stay where it is put: applied to the editor's preview it darkened the navigation bar, the slider panel and the section strip as well, turning the whole editor dark in light mode. Only the ground behind the photo is fixed.

### A SwiftUI layout trap worth knowing

A `.resizable()` image proposes its own (very large) ideal size, and **`.frame(maxWidth: .infinity)` cannot clamp a proposal that is unbounded** — the list then sizes each row to its content. In `EditCard` the first row came out **418pt wide at x −8 on a 393pt screen** while later rows settled at 384 and 378: the card hung off both edges, permanently, and only the first one.

Four plausible fixes changed nothing (`.clipped()`, brace nesting, row insets, pinning the outer frame) because none addressed the proposal. A `GeometryReader` handing down a definite width fixed it immediately. The lesson is the one this repo keeps relearning: **measure before theorising.** A temporary `GeometryReader` overlay printing `frame(in: .global)` gave the numbers in one screenshot and ended the guessing.

### A test that passed with the bug in it

`testALargeHoleIsNotSmearedToAPoint` first measured **variance** inside the filled hole, on the theory that a smear would be flat. It is not. Propagating a checkerboard's alternating edges inward produces plenty of variance — the broken fill actually scored *higher* on it (0.092 against 0.080), so the test passed with the bug present and proved nothing.

Distance from the real content is what separates them: **0.31 broken against 0.11 fixed.**

The general lesson, and the reason this is written down: after fixing something, **re-break it and watch the test fail.** Disabling the pyramid and re-running took one command and was the only thing that showed the assertion was worthless.

### Judging a photo

`PhotoQuality.factors` is the design: a list of `(name, value, weight)` for **whatever could actually be measured**, and `score` is their weighted mean, renormalized over what is present.

That renormalization is the whole point. The previous version branched — `sharpness * 0.7 + exposure * 0.3` with no face, a different formula with one — so every photo without a human in it was silently judged on a different scale, and that scale was "most edge contrast anywhere in the frame". A blurred dog in front of a crisp fence won. Absent factors must be *absent*, not zero: scoring a missing face as zero would make every landscape lose to every portrait.

Focus is measured inside the subject (`sharpness(of:width:height:region:)`), never only over the frame. **Scale coordinates before rounding them** — rounding a normalized coordinate up lands on 1.0 for anything above zero and quietly expands every region back to the whole frame, which turns the entire subject rework into a no-op that still compiles and still returns plausible numbers. `testRegionSharpnessSeesOnlyItsRegion` is the guard.

### Localization

Eight languages, in `Luma/Localizable.xcstrings`. Fill gaps with `levi translate Luma`.

**Audit with `levi audit Luma --deep`, not by reading the source.** The 2.0 editor shipped with 200 strings that never reached the catalog: `String(localized:)` calls compile and run perfectly with no catalog entry, falling back to the English literal, so nothing fails and nothing warns — the app simply speaks English to everyone while the store shows eight localized listings. The deep audit builds with `SWIFT_EMIT_LOC_STRINGS=YES` and diffs what the *compiler* emits against the catalog, which is the only way to see a string the catalog never knew to ask about. `levi translate` alone will not find them: it fills gaps in keys the catalog already has, so a missing key reads as "everything already current".

### Retouch

Blemish removal is the one edit here that is genuinely local pixel work, and the obvious implementation bakes the result into the image. Luma does not. A `HealSpot` stores a centre, a radius, a feather and a source offset — nothing else — so the repair is a parameter like every other, it can be moved or undone at any point in the future, and fifty of them still fit comfortably in the `PHAdjustmentData` payload that rides along with the asset.

Spots apply **after reframing and before the grade**. Healing last would paste ungraded pixels into a graded picture; healing first means a repair is cloned from pixels that already match its surroundings and then graded along with them.

The source is chosen automatically when a spot is placed, and adjustable afterwards by dragging its handle. The search tries sixteen directions at three distances and scores each candidate on two things: how closely it matches the brightness of a ring drawn well clear of the blemish, and how **flat** the candidate itself is. Flatness dominates — a slightly mismatched but clean patch blends, a well-matched but busy one does not, and matching brightness alone will happily choose a second blemish whose average happens to come out right.

Everything arrives as a white image carrying the mask in **alpha**, because that is what `CIBlendWithMask` reads — anything computed from image content comes out as brightness and gets moved across. Vision masks are cached per render target (`MaskCache`): once per photo for the preview, once more for the full-resolution save, never per frame.

### On "Photos app compatible"

The ideal — save an edit and have it show up *in the Photos app's own* Light/Color/B&W sliders — is not reachable from any public API, and it is worth being precise about why:

- Photos stores its own edits as a `PHAdjustmentData` whose `formatIdentifier` is Apple's (`com.apple.photo`) and whose payload is an opaque, versioned archive produced by the private PhotoImaging stack. There is no published schema and no API to construct one.
- The public contract PhotoKit offers third parties is deliberately the mirror image: you write **your own** format identifier and **your own** blob, and you declare `canHandleAdjustmentData` for it. Photos treats any format it does not own as opaque — it will render your output and let the user revert, but it will not interpret your parameters, and there is no call anywhere in PhotoKit, PhotosUI or Core Image that writes a value into a built-in slider.
- Several of Photos' sliders are not plain numbers anyway. Brilliance, Definition, Noise Reduction and the Auto behaviour are content-adaptive: Photos derives per-image analysis (histograms, sky/face/depth masks) and the slider is a strength applied to *that*. The number alone would not reproduce the look in another renderer even if the container format were known.
- Reverse-engineering the blob would mean private API (App Store rejection) and a format that changes between iOS releases.

The consequence is symmetric, and worth knowing: Photos cannot read Luma's recipe, and Luma cannot read Photos'. When a photo has been edited in Photos first, PhotoKit hands Luma the **rendered** result as its base, so the two stack rather than merge.

What *is* supported, and what Luma does:

- **Luma's own payload, round-tripped through `PHAdjustmentData`** — the edit is non-destructive, the original is never touched, **Revert to Original** works from Photos, it syncs through iCloud Photos, and reopening the photo restores every slider instead of starting again from pixels.
- **A Photos editing extension** (`LumaPhotoEditing/`) — the only supported way to edit from inside Photos. **Edit → ••• → Luma** opens Luma's sliders on that photo, reads back a recipe Luma wrote earlier, and hands Photos a new render plus an updated recipe.
- **Interchange for everything else** — Camera Raw XMP for Lightroom, and a real `.cube` LUT. Neither format has anywhere to put a local edit, so exporting an edit that uses masks or retouching says what is being left out rather than quietly handing over a different picture.

**The extension must link PhotosUI explicitly.** PhotosUI vends both `PHContentEditingController` and the extension context class `ExtensionFoundation` looks up when Photos opens an editing extension. `import PhotosUI` is *not* enough to guarantee a link — with nothing from the module used at runtime beyond a protocol conformance it goes unlinked, and the extension then traps inside `+[EXConcreteExtensionContextVendor _extensionContextClass]` before any of its own code runs. The symptom is a black sheet with nothing in the extension's logs, which looks exactly like an editor bug and is not one. Diagnose this class of failure by pulling the device's crash reports:

```bash
xcrun devicectl device copy from --device <udid> --domain-type systemCrashLogs --source . --destination ./crashlogs
```

Extension notes: the style library lives in the shared App Group container `group.com.blainemiller.Luma` (entitled on both targets), so **Match a Style** works in the extension exactly as it does in the app. A library still sitting in the app's Documents directory is moved across on first launch by `LumaStorage.migrateLegacyDocumentsIfNeeded()` — idempotent, and it merges rather than replaces. The extension's `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` must stay in step with the app target's, or App Store validation rejects the bundle.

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

- Open `Luma.xcodeproj` (filesystem-synchronized groups — new files under `Luma/`, `LumaCore/`, `LumaPhotoEditing/` and `LumaTests/` are picked up automatically). `LumaCore/` is compiled into **both** the app and the Photos editing extension, so anything added there must not reach for app-only types.
- Unit tests: `xcodebuild test -project Luma.xcodeproj -scheme Luma -only-testing:LumaTests -parallel-testing-enabled NO -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'`
- The `soren` and `levi` commands here are the author's own test and translation tools, which aren't in this repository. The `xcodebuild` lines work without them.
- QA gate: `node ../../_shared/soren/soren.mjs run Luma` runs `unit` (LumaTests on the iPhone simulator), `ui` (LumaUITests on iPhone), `mac` (LumaTests on Mac Catalyst), `ipad` (LumaUITests on iPad) and `uimac` (LumaUITests on Mac Catalyst — written, not yet green, so outside the release gate; it drives the real pointer, so run it on an idle Mac), plus `coverage` (unit + UI tests in one run, for the merged line-coverage figure).
- **UI tests launch with `-LumaUITestMode`** (DEBUG builds only — in Release every switch is a constant `false` and the argument strings do not exist). It implies the screenshot rig's mode, so `-LumaScreenshotScene <scene>` still lands on an editor/culling/settings scene, and adds: a scratch store (`$TMPDIR/LumaUITestStorage`, wiped by `-LumaUITestReset`) and a scratch defaults suite (`com.blainemiller.Luma.uitest`); stand-ins for the Photos picker, saving and cull filing; `-LumaUITestStyles` (three titled styles), `-LumaUITestBoard` (three finished cards), `-LumaUITestEmptyWall`, `-LumaUITestPhotosDenied`, `-LumaUITestSaveFails` and `-LumaUITestRequestEditPicker <styleID>`. The processing loop runs in this mode, so a picked photo really matches, solves and develops. See `LumaCore/Storage/UITestMode.swift` and `Luma/Utilities/UITestFixtures.swift`; `UITestModeTests` guards the isolation. Tests share `LumaUITests/LumaUITestCase.swift` and prefer accessibility identifiers.
- **A test run never touches a real library.** Under XCTest `LumaStorage.root` is a scratch folder, and under `-LumaUITestMode` the UI-tested app's is too. This is not tidiness: an unsigned Mac Catalyst build is not sandboxed, so it would otherwise resolve the shipping Mac app's real App Group container (and the real `~/Documents`) — and the preset tests start by deleting every preset. `TestStorageIsolationTests` and `UITestModeTests` are the guards; `uimac` also builds ad hoc, unsandboxed and without entitlements.
- Testability seams, all inert in the shipping app: `PhotoLibraryManager(metadataStore:encryptionKey:)`, `PhotoStudioReturn(defaults:)`, `PhotoStudioHandoff.containerOverride`, `PhotoStyleModel.originalProvider` / `styleLibraryProvider`, `CullFiler` over `CullFilingLibrary`, `EditSession.hasUnsavedChanges(since:)` (the extension's cancel confirmation).
- The App Intents route through `StyleEditPipelineProtocol` (`Luma/AppIntents/StyleEditPipeline.swift`); tests inject a mock via `EditPipelineProvider.make`.

## Read on

- [Recipes for Luma](../docs-recipe-intent.md): the format another app or a Shortcut uses to hand Luma a look, and the [version for a language model](../docs-recipe-prompt.md).
- [The hand-off to Ari](../docs-photo-studio-handoff.md): how a photo goes to Ari's Photo Studio and comes back.
- [Changelog](../CHANGELOG.md): what changed, and when.
