# Changelog

## Unreleased

### 2.1.3
- The app's privacy manifest now lists every system API it uses, for the app and its extensions.
- A gem button at the top of the main screen opens the plans; once you own one it becomes a quiet outline. The plans screen no longer waits forever when the App Store is slow.
- A new plans screen: each paid feature shown as a picture, with the price, renewal terms, Restore and the legal links always in view. It offers Luma monthly, yearly or once, then Miller Suite and Ultimate, and never sells something you already have.
- The plans are now offered once after the first saved edit (it used to take five on three days). Later offers are unchanged.
- A purchase of Miller Suite or Ultimate in another Miller app is now picked up reliably, on every platform.

### Fixed
- People who bought Luma before it became free could still meet the paywall. A purchase made on iPhone now counts on the Mac and the reverse, and TestFlight no longer forgets that you had Luma before.
- Mac: an alert over the welcome screen ignored clicks on OK while the photo wall was moving. The wall's position is now read off the clock instead of being one long animation.
- Mac: "Reopen a Previous Edit" kept only the last edit clicked, so two could not be reopened together. Each click now ticks or unticks a row.
- Mac: a mouse could not move between the photos when reviewing a set of similar shots. Added previous and next buttons, also on the arrow keys, and centred the photo.
- Mac: VoiceOver can now tell whether Compare is showing the original, and the style and mask hints say "right-click" instead of "swipe" and "touch and hold".
- Photos picked on iPhone could stay at "Developing 0 of N" forever: the board's model was re-created whenever the app's root view re-evaluated (scene change, entitlement refresh) while the develop loop kept polling the first one. The model is now owned by the view (`@StateObject`). Found by the iPhone UI suite (15 of 62 failing).
- QA: the diagnostics-trim test accounts for the 400-character entry cap; the feature-print distance test skips on the simulator's placeholder prints.

### Added
- **The plans show themselves, rarely.** Someone who has saved five edits on three different days and has bought nothing sees Luma's plans once, when a save is done and nothing is open. Three times in all, weeks apart, never next to a review request, never to anyone who paid. Settings, then Miller Suite, still opens them any time.
- **Free tier: 10 edited photos a month.** Without a plan, Luma lets you save edits to 10 different photos each calendar month (editing the same photo again is free, opening the editor is always free); the 11th new photo, in the app or from Shortcuts, offers Miller Suite, Luma Pro or the lifetime unlock. Entitled and grandfathered people are never capped and never see the counter; free people see what is left in Settings > Miller Suite.

## 2.0.4 — 2026-12-09

### Security
- Incoming recipes (`luma://apply-recipe`, the shared-container handoff) are size-capped (1 MB, 32 layers, 200 retouch spots, 80-character names), their masks, retouch spots and framing are clamped before use, and the preset list is bounded, so another app on the device cannot exhaust memory or flood Presets.
- Photo Studio handoff files and the diagnostics log are written with file protection; the diagnostics log no longer records the full text of an unknown URL, only its host.
- Adjustment data read from a photo (which can arrive shared or AirDropped from someone else), and the recipe clipboard, are bounded (4 MB, 128 layers, 1000 retouch spots) so a crafted edit cannot stall the editor or the Photos extension; style labels read from it are length-capped.
- The diagnostics log writes one bounded line per entry (control characters flattened, 400 characters), so text from an incoming URL cannot forge log lines; `source` from a URL is capped like `name`, and an unknown-field error no longer echoes unbounded text.
- A photo handed to Ari and never collected is now cleared at the next launch once it is an hour old, rather than waiting for another handoff.
- The iCloud edit-metadata mirror no longer encrypts under a throwaway key when the Keychain is briefly unavailable (which made what it wrote unreadable); it skips the write instead.

### Added
- **Screenshot mode shows the Ari door.** The Retouch panel staged for App Store captures now offers “Remove Something in Ari” when Ari is installed, as a real card does; the capture never hands a photo over.
- **Recipes can come in, not just go out.** Luma has exported a look as
  Lightroom XMP, a .cube LUT or JSON for a while; now it takes one. Three
  new Shortcuts actions — **Apply Recipe** (develop a photo through a
  recipe and get the file back, optionally keeping it as a preset), **Save
  Recipe as Preset**, and **Edit Recipe in Luma** (open the editor on the
  photo you are working on with the recipe live on every slider) — and a
  URL, `luma://apply-recipe`, that does the same from another app. A
  recipe is the sliders as JSON, in either Luma's own exported shape or a
  readable one (`"colorMixer": {"blue": {"saturation": -0.3}}`), and a bad
  one is refused with the field named rather than quietly clamped. The
  photo's own framing is kept. `docs-recipe-intent.md` is the contract,
  `docs-recipe-prompt.md` the version a language model is given.
- **Ari can drive a look.** Ari's "Describe a Look for Luma" writes a
  recipe from a sentence and opens it here; Luma renders it, and every
  slider Ari set is yours to finish. Ari writes sliders, Luma renders
  them — nobody is pretending the model saw the photo.

## 2.0.3 — 2026-10-14

### Added
- **Optimized for iPhone Duo.** The App Store listing now carries iPhone Duo
  screenshots in all nine languages.

### Fixed
- **The welcome screen looks finished for everyone, not just in screenshots.**
  Someone with fewer than six saved edits had the gaps filled from the
  editor's sample list, which includes cards still developing, so the wall
  showed spinning gears that never stopped — and with no edits at all, six
  of its eighteen cards were gears. The wall now pads only with developed
  samples, skips any saved edit whose developed photo or style isn't on the
  device, and appears in one piece instead of three cards at a time.
- **The welcome screen no longer reads the photo library before you have
  given Luma access.** Until you do, the wall is built straight from the
  bundled samples, with no request to Photos at all; once access is given
  it shows your own work the next time you come back to it. "Reopen a
  Previous Edit" now appears only when there is something of yours to
  reopen — the samples used to count.
- **Nothing else reads the library before access is given, either.**
  Looking up past edits and matching photos between devices waited on
  Photos even without access, which could stall; they now return
  straight away until you allow access.
- **German: "Split Toning" and "Presets" were still English.** They are
  "Teiltonung" and "Vorgaben" now, as in the German photo apps people
  already use, and the rest of the German interface and store description
  say the same (one screen already said "Vorgabe", which made the English
  one look like a mistake — it was). An audit of all eight languages found
  no other English left in the interface.

## 2.0.2

### Fixed
- **Every App Store listing now shows Luma in its own language.** The Mac
  listing had English screenshots in all eight translated locales, and the
  Japanese iPhone set carried a screenshot of a different app: the capture rig
  shot on a stock simulator that another app's rig was using at the same time.
  `Tools/capture_screenshots.sh` now captures on dedicated "Luma Store"
  simulators with every other third-party app removed, and discards (and
  fails on) any frame taken while anything but Luma is running.
  `Tools/capture_screenshots_mac.sh` captures every scene in all nine locales.
- **Edit cards line up at every window size.** The result pane was a fixed
  4:3 box with the developed photo fitted inside, so any other shape left
  bands of photo ground above and below the picture — on a dark Mac window
  the Original and Style thumbnails looked taller than the photo beside
  them. The row now takes one measurement (the width it is offered) and the
  photo's own shape, and sizes the thumbnail column and the photo to the
  same height from those; a portrait that would pass 640 points narrows
  instead and centres. The thumbnail column scales with the row (floored at
  92 points, so the phone is unchanged) and the row stops growing at 1,100
  points. Found along the way: the row measured itself through a flexible
  frame with no minimum width, which takes its child's width as a floor, so
  after the window shrank the row kept its old width and ran off the edge.
- **Store screenshots of the welcome screen show finished work.** In
  screenshot mode the welcome wall used the editor's sample list, which
  includes cards still developing, and on a tall iPad or Mac window those
  drew as rows of spinning gears; the wall also fades its cards in 1.2 s
  apart and was shot at 4 s. Screenshot mode now fills the wall with
  developed samples only, and the rigs wait for it to fill. The Mac rig
  also sizes the window to the canvas's 16:10 shape and leaves even margins
  above and below, and retakes any frame shot while the window lacked focus.
- Apple's **Files** and **Shortcuts** apps are now called by their local names in
  every translation (文件 / Dateien / Fichiers…, 快捷指令 / Kurzbefehle /
  Raccourcis…). The translation tool had treated both as untranslatable brand
  names, but Apple ships them translated, so strings like "从 Files 打开" didn't
  match what people see on their home screen.

## 2.0.0 — unreleased

### Added
- **Luma is a real editor now, not a look matcher.** A style match used to end in pixels: the reference photo's colour distribution was moved onto yours and the result alpha-blended back, so the only thing left to tune was "how much of it". Matching now produces a **recipe** — a set of adjustments you own and can keep editing.
  - **The adjustment model** (`LumaCore/Adjustments/LumaAdjustments.swift`) mirrors the Photos app's vocabulary — Exposure, Brilliance, Highlights, Shadows, Contrast, Brightness, Black Point, Saturation, Vibrance, Warmth, Tint, Sharpness, Definition, Noise Reduction, Vignette — plus the developer controls a Photomator-class editor has: White Point, Grain, four-channel **tone curves**, an eight-band **colour mixer** (hue/saturation/luminance per hue family) and **split toning**.
  - **The editor** (`LumaCore/Editor/`) opens from a card's new **Adjust** button: live preview, press-and-hold to compare against the original, double-tap any slider to reset, a draggable curve editor, the colour mixer and split toning, and **Match a Style** to refit from a different reference without leaving the screen.
  - **Intensity now scales the recipe, not a blend.** 60% intensity means every adjustment at 60% of its fitted value — so the sliders stay meaningful at any setting, instead of fading a finished picture over the original.
  - **The renderer** (`LumaCore/Adjustments/LumaRenderer.swift`) is a Core Image pipeline: white balance, the whole tonal stack collapsed into one `CIColorCurves` pass, the mixer and split toning as a generated colour cube, then vibrance/saturation, detail and effects. **RAW files develop through `CIRAWFilter`**, so on a RAW capture the sliders act on sensor data with its full highlight headroom rather than on a baked preview.
  - **The solver** (`LumaCore/Adjustments/StyleSolver.swift`) fits the recipe on device in three stages: bisect each tonal slider against the real transfer function (every one is monotone, so a 1-D search lands the exact value that puts your photo's percentiles on the reference's); fit the residual that no global slider can express — curves by histogram matching, the mixer by hue-band deltas, split toning by the leftover cast in shadows and highlights; then a short coordinate descent scored by actually rendering the photo and comparing signatures.
- **Edits are non-destructive and re-editable in Photos.** Saving in place now goes through `PHContentEditingOutput` with a stable `PHAdjustmentData` payload (`com.blainemiller.Luma.adjustments`, `LumaCore/Photos/`): the original file is never touched, **Revert to Original** works, the recipe travels with the asset through iCloud Photos, and reopening the photo in Luma restores the sliders instead of starting again from the rendered result. Re-saving at a new intensity re-renders the untouched original rather than stacking an edit on an edit.
- **Export goes somewhere useful.** The Export action now writes **Camera Raw XMP** (drops straight into Lightroom, including the tone curves, HSL bands and split toning), a real **3D LUT (.cube)** generated by pushing an identity lattice through Luma's own renderer so it matches what is on screen, or JSON.

- **Luma's sliders inside the Photos app.** A new Photos editing extension (`LumaPhotoEditing/`) puts the whole editor under **Edit → ••• → Luma** in Photos: it reads back a recipe Luma wrote earlier, lets you change every slider, and hands Photos a fresh render plus the updated recipe. This is the supported route — there is no public API that writes into Photos' own Light/Color/B&W sliders, and the README explains exactly why. The extension is English-only until its string catalog is translated.
- **Match a Style works inside Photos too.** The style library moved from the app's Documents directory into a shared App Group container (`group.com.blainemiller.Luma`), so the extension reads the same styles, names and ordering the app shows. Existing libraries are moved across on first launch — the migration is idempotent and merges rather than replaces, so an interrupted run resumes without losing styles.
- The engine moved to `LumaCore/`, a filesystem-synchronized group compiled into both the app and the extension.

- **Video, in the Photos extension.** Edit a clip from **Edit → ••• → Luma** the same way you edit a photo. Nothing about the pipeline changes — it is Core Image either way, and `AVVideoComposition` hands each frame over as a `CIImage` — so the framing, the tone, the colour, the curves, the mixer, split toning and the gradient and range masks all apply to a clip exactly as they do to a still. You edit against a frame from a quarter of the way in, past any fade-up, rather than the small poster frame Photos offers.
  - **Content-aware masks are left out of motion.** A Vision segmentation costs hundreds of milliseconds per frame and visibly crawls when recomputed independently on each one; approximating it would look worse than not offering it.
  - Reframing a clip resizes every frame, so the composition's render size is measured by running the geometry over a frame-sized rectangle rather than re-deriving it — the two cannot drift apart, and a render size that disagrees with the filter's output gives letterboxing or a crop on top of the crop.
- **Cull** — a new button beside Styles. Pick a burst, or several shots of the same thing, and Luma groups the near-duplicates and suggests which one to keep.
  - Photos are grouped by Vision feature print with **single-link** clustering, because that is the shape a burst has: the first and last frames of a pan can be quite different while every neighbouring pair is nearly identical.
  - Each frame is measured on **sharpness** (variance of the Laplacian — the standard focus measure), **face capture quality** (Vision's judgement of eyes-open, in-focus, usable expression), and how much is **clipped** or flat. Sharpness dominates when there are no faces, because it is the one fault Luma's own sliders cannot fix afterwards; where there are faces, their quality counts for as much — a technically sharp photo of someone blinking is not the keeper.
  - The pick is a suggestion. Tap any frame to change it.
  - **Results are tagged into Photos so you can find them there.** PhotoKit gives a third-party app exactly two ways to mark a photo — albums and the Favourite flag; there are no keywords or captions to write. So the picks go into a **Luma Keepers** album **best first**, which makes the album itself carry the ranking, and the rest go into **Luma Culled** for a review pass. Two albums, not a growing pile: one album per cull would be tidy for a week and unusable by the end of a month, so per-session albums are an option rather than the default (and when on, the date follows the stable prefix so sessions group together instead of scattering through an alphabetical list).
  - **Favouriting is off by default.** Favourites is a signal you maintain yourself, and a culling tool that fills it with every burst it touched has taken something over rather than helped. It is one toggle away if you want it.
  - Culling the same burst twice does not file it twice, and albums are only created when there is something to put in them.
  - **Nothing is deleted.** The decision to throw a photo away stays with the person who took it; a culling tool that is wrong once is one nobody trusts again.
- **Lens distortion correction**, in the Crop tab. The one correction Core Image has no stock filter for, so it is a `CIWarpKernel`: handed a destination pixel it returns the source pixel to read, which is exactly the inverse mapping a lens correction is. The `r³` profile is the classic first-order radial term — zero at the centre, which is why a lens is straightest there and why a correction must leave it untouched — growing quickly toward the corners. Edges are clamped before the warp, since pulling the frame inward exposes the outside of the picture and a smeared edge beats a transparent border with the crop tool right there.
- **Chromatic aberration and defringe.** A lens focuses red and blue at slightly different magnifications, so high-contrast edges near the corners grow coloured fringes. The correction rescales red against blue about the frame's centre — green stays put, since that is what the lens was focused for — bounded at a thousandth of the frame, because fringing is a one-or-two-pixel phenomenon and a slider that can visibly tear a picture apart is not a correction. **Defringe** then desaturates what is left, working only on the violet and cyan that fringing actually produces, so a photo of a purple flower does not pay for a lens's behaviour at an edge. Both run before sharpening: sharpening a coloured fringe only makes it a crisper coloured fringe.
- **Auto Enhance.** The same machinery as a style match, pointed at an idealized target instead of another photo: the tonal sliders are bisected against the real transfer function to put the blacks, midtones and highlights where a well-printed photo has them, the cast is neutralised on a grey-world assumption, and flat colour gets a little vibrance. It deliberately leaves the curves, the colour mixer and any masks alone — an automatic pass should not overwrite the decisions you have already made.
- **Presets and a clipboard.** Save the current sliders as a named preset and apply it to anything; or copy the look from one photo and paste it onto the next. Both leave the **framing behind** — a crop belongs to the photo it was drawn on, and pasting one onto a differently-shaped picture is never what was meant. Presets live in the shared container, so the Photos extension has them too.
- **Black & White.** A proper monochrome conversion rather than pulling saturation to zero: the **colour mixer's luminance sliders become the channel mix**, so lifting red turns reds into a lighter grey exactly the way a red filter lightens them in a darkroom print. Split toning still applies on top, which is how you get a warm or cold-toned print. Unlike everything else, it survives the intensity slider unchanged — half a monochrome conversion is a different look, not a weaker one.
- **The first cull of a session reported nothing to cull.** The culling sheet was presented on a Bool while reading the chosen photos from separate state assigned a line earlier, so it opened before they arrived and analysed an empty list — and picking the same photos again worked, because by then the state held the previous selection. It is bound to the photos themselves now. The same race was one line from doing something worse in the editor: "Match Style Here" on a mask could have been built with the previous target and graded the whole photo.
- **The card's rows line up.** Its height was computed from a guess at the screen width rather than the width the row actually gets, so the left-hand thumbnails and the developed photo never shared a top or bottom edge, and the intensity slider — positioned against a height the content did not have — was drawn over the picture. The row takes its height from the photo's own shape now. The Adjust and menu controls are full-size targets rather than caption-sized text.
- **A design language, written down** (`LumaCore/Design/LumaDesign.swift`). Four rules, each with a reason, because a rule without one gets broken the first time it is inconvenient: the photo is the subject and nothing floats over it; photo surfaces are a fixed neutral dark; exactly one action on screen is the accented one; and spacing, radii and control heights come from one table rather than from nudging paddings until they look right.
  - **The toolbar is the workflow now.** It used to be four buttons in four colours — blue Styles, orange Cull, green Edit, teal Save — laid out with `geometry.size.width / 2 - 25 - 8`, which made a navigation link and a commit action look equally urgent and neither of them look like the thing to do next. Now it says where you are ("Developing 12 of 18") and offers one accented action: the next step, whatever that is.
  - **Photos are judged on neutral grey.** A bright surround makes an image read darker and flatter than it is, so you over-brighten and the edit is wrong everywhere else. The ground behind the preview is a fixed neutral; the controls still follow your system appearance, because that part is your choice.
  - **The card's layout is on the scale too.** The three photos were sized by `geometry.size.width * 1 / 3 - 20` into fixed boxes, so the developed photo — the one thing the card exists to show — was centre-cropped, and a portrait was squeezed into a landscape slot. The row is now as tall as the photo needs, within bounds, and the two small tiles say **Original** and **Style** so it is clear which is the photo and which is the look being copied.
  - **The editor's control bar.** "Match a Style" was a pill that truncated to "Match a St…", which is worse than no words; it is an icon with a proper accessibility label. Reset is no longer painted destructive red — nothing here is destroyed, every adjustment is a parameter and the original was never touched, and colouring the one control that undoes an experiment like a hazard discourages experimenting.
  - **The rest of the screens follow the same rules.** Welcome leads with what Luma is and offers a real button instead of an invisible tap gesture on the whole view, and says so plainly when there is no previous work to show rather than scrolling an empty wall. My Styles gets a count, a proper toolbar and one accented action — "Update Styles" used to sit opposite Done as a second bare text button, which made leaving the screen and replacing its entire contents look equally routine. Culling says how many sets are waiting and what it is measuring while it works.
  - **The usage guide is a screen now, and describes this app.** It lived inside a Settings section as seven numbered paragraphs iterated with `ForEach(0..<7)` over a seven-element array, and it explained an app that no longer exists — an "Edits button" that would "become available", three thumbnails in a row, and not a word about crop, masks, retouch, culling or video. **How Luma Works** lays out the five stages as they actually are.
  - **Nothing sits on top of the photo.** The card's actions were a strip that appeared over the picture when you tapped it: translucent, so the labels were unreadable against a photograph; tall, so they covered a good part of it; and overlapping the thumbnails beside them. They are in the caption's menu now — opaque, legible, and out of the way — and the card is no longer a button that hides things. Intensity stays inline, because a slider cannot live in a menu.
  - **Cards say what they are.** A row used to be three unlabelled thumbnails with nothing saying which was the original, which was the style, or whether it had finished. It now carries its state, the style's name when it has one, the intensity, and a visible way into the editor — which was previously reachable only by tapping the card to reveal a tool strip, and so was not reachable at all.
- **Culling judges a photo, not a sharpness contest.** Point it at a pet and the old version only ever measured one thing: `VNDetectFaceCaptureQualityRequest` is human faces only, so with no face the score collapsed to "whichever frame has the most edge contrast *anywhere* in it" — and a photo with a crisp background behind a blurred dog beat the reverse.
  - **Factors are now optional and reweighted.** Each measure contributes only when it could actually be taken, and the weights renormalize over what is present. A pet photo is judged on the things that apply to a pet photo; a landscape is not quietly marked down for having no face.
  - **Focus is measured where it matters.** The subject is found first — faces, then animals, then a foreground segmentation — and sharpness is taken *inside* it. Eyes weigh heaviest of all, because that is what anyone looks at first and the one fault nothing downstream repairs. For a pet, the head region is a stated approximation: Vision recognizes animals but gives no landmarks, so Luma takes the head end of the box and says so.
  - **Motion blur is separated from softness.** Camera shake and a moving subject smear along an axis while defocus softens every direction equally, so comparing gradient energy across orientations tells "moved" from "missed focus". Gated on there being real detail to judge — the ratio between two near-zero numbers is noise, not motion.
  - **Composition counts**: subject size, placement (centred or on thirds, both of which are compositions — halfway between is the one that reads as an accident), and whether a large subject runs off the edge.
  - **Expression and gaze**, for people: eyes open from the eye landmarks' aspect ratio, smiling from the lift of the mouth corners rather than mouth openness — a yawn is not a grin — and how close the head is to facing the camera.
- **A whole day groups into moments, not one blob.** Grouping was appearance-only, and single-link clustering will happily chain a morning of similar scenes into one enormous group with a single "keeper" standing for the afternoon. Capture time now has to agree too: photos more than two minutes apart are two photographs, not a burst.
- **Look before you commit.** A new full-size reviewer opens any set: page through the frames, see every factor Luma measured with the weakest one called out, and move the pick. A 120-point thumbnail is not enough to tell a sharp frame from a nearly sharp one, which is exactly the judgement being asked for. Sets whose top two nearly tied are flagged as close calls — the ones where the score is least entitled to the last word. A pick you make by hand is remembered, so re-analysing never quietly overrules you.
- **Cull straight into the editor.** Send one frame or every keeper from the culling screen to the editor, because deciding what is worth working on is followed by working on it.
- **The app speaks eight languages again.** The 2.0 editor was built without its strings ever reaching the string catalog, so while the App Store showed eight fully localized listings, everything inside — the editor, masks, crop, culling, retouch — was English. 200 strings, translated into all eight. The gap was invisible from the source: `levi audit --deep` finds it by harvesting what the *compiler* emits and diffing that against the catalog, which is the only way to see strings the catalog never knew to ask about.
- **The compare toggle moved off the photo.** It used to float over the top of the preview, permanently clipping the picture it was there to help you look at. It is a navigation-bar button now, next to Done. In the Photos extension — which has no navigation bar of its own — it sits beside undo and redo. Both share one control, so the two placements cannot drift apart.
- **The section strip scrolls to whatever is selected.** With eleven sections it is wider than any phone, and a section chosen by anything but a tap on a visible tab left the bar parked somewhere unrelated to the panel below it.
- **A picture sent to Ari comes back.** The first version was one-way, on the reasoning that Ari saving to Photos is a complete outcome. It is not: you go there to remove something and then want to carry on grading, so ending in the library leaves a new asset and an unfinished edit. Ari now writes the result back and reopens Luma on the card that sent it. What returns is pixels, and Luma's edits are parameters, so the object is gone **and the grade survives** — the whole point of the round trip.
- **A match to an extreme reference no longer wrecks the photo.** Matching a canyon to *Earthrise* used to pin exposure, highlights and shadows at their ends and paint the scene blue and yellow: most of that reference is black sky, and the solver matched the sky too. The reference is now measured without the void when more than a third of it is near-black or near-white. And a recipe that still pins two or more sliders is scaled back as a whole, so it keeps its character and the balance between sliders. Taking saturation all the way down is left alone, because that is a black-and-white reference matched correctly. The test uses a mostly black reference and fails without the fix.
- **Luma now actually listens for Ari's return link.** The receiving code existed and its parsing was tested, but no view handled `luma://photo-studio-return`. Ari's save opened Luma, and the picture stayed in the shared container. `LumaApp` now handles it. The note that a picture is out at Ari is also saved to disk, so a return still lands if iOS closed Luma in the meantime. A new test covers the whole way back: handoff out, result written, link received, picture taken by the card that sent it. It still can't prove the app listens for the link (the missing piece was app wiring); the return steps now write to the diagnostics log.
- **What comes back from Ari is what you keep editing.** Returning to Luma updated the card's thumbnail and nothing else. The Adjust screen you left open still showed the old photo; re-rendering, Adjust and both save paths read the Photos library original, so the removal disappeared as soon as you did anything with it. And Luma had sent Ari the editor's 1600-pixel *graded* preview, so the picture that came back would have been graded twice. Now Luma sends the ungraded photo at full size, and keeps what comes back at full size for that card (`StudioSource`). Adjust, re-render and both save paths read it. An open Adjust screen swaps it in under the sliders you already set. Saving in place renders it over the asset, fitted to the original's size; Photos keeps the original, so Revert still works.
- **Card rows keep their height.** The result pane took the finished photo's shape, so a row sized for the 4:3 placeholder grew by half when a portrait finished developing, and the list jumped. The pane is now always 4:3, and the photo is fitted inside it, whole.
- **…and now it actually does.** On device, saving in Ari still wrote a new photo to the library. Luma wrote the handoff note's date as a number (`JSONEncoder`'s default) while Ari reads dates as ISO 8601 text, so the whole note failed to decode — return address included — and Ari fell back to saving into Photos. The note now writes ISO 8601, and Ari reads each field separately so one bad field can't cost the return address. The contract test missed it because it built an ISO 8601 decoder and then decoded with a plain one. It now decodes with the right one and checks that the date is written as text.
- **Generative removal is Ari's job, and Luma now hands over to it.** Luma is a developing room: every edit is a parameter you can read back and reverse, and nothing it does invents content — even content-aware fill rebuilds a spot from texture already in the frame, which is what spotting a print has always meant. Taking a whole object out means inventing what was behind it, which makes the photograph a different kind of object. That belongs on the other side of an app boundary where the distinction is visible, not buried in a slider. Retouch offers **Remove Something in Ari** when Ari Helper is installed, and shows nothing at all when it is not.
- **Retouch is content-aware now.** Cloning copies one patch from one offset, so it repeats whatever was there — fine on flat skin or sky, obvious the moment the surroundings have structure. A spot is rebuilt by **PatchMatch synthesis** instead, assembled from many patches sampled all around it, which is what lets a repair follow an edge rather than stamp over it. Clone is still there for when you want to say exactly where the pixels come from.
  - **Synthesis is coarse-to-fine.** The first version worked at one scale and could not fill anything wider than its own patch: a candidate is judged on how well it agrees with the *known* pixels in a patch, and for a spot of realistic size about 77% of the hole sits in patches that are entirely hole. Those pixels kept the starting guess — the boundary propagated inward — so a repair came out as the surrounding edges stretched to a point. Shrinking the image until the hole is patch-sized fixes it at the root: every patch has context, and each finer level starts from a filled version of itself.
  - **The repair is deterministic.** PatchMatch is a randomised algorithm, and a randomised renderer would give the preview and the saved file two different repairs — the edit you approved would not be the edit you got. The generator is seeded from the spot, and synthesis runs at a fixed working scale regardless of the image's resolution, for the same reason.
  - **Recipes written before this keep cloning.** Silently re-synthesising a finished edit would change a picture that was already approved.
  - This is not Apple's Clean Up, and cannot be: that model has no public API. What it is, is the technique behind content-aware fill, running entirely on device.
- **Retouch.** Tap a blemish; it goes. Removing a spot is the one edit in Luma that is genuinely local pixel work, and the obvious way to build it is to bake the result into the picture — which would make it the one edit you could never change your mind about. So it isn't built that way: a spot is a **centre, a radius, a softness and where its replacement comes from**, stored as parameters like everything else. Move it, resize it, or take it away a month later, and the photo underneath was never touched.
  - **Where the replacement comes from is chosen for you**, and you can overrule it by dragging the green handle. The search tries sixteen directions at three distances and scores each candidate on two things: how well it matches the brightness around the blemish, and how **flat** it is. Flatness dominates, because a patch containing another blemish, an eye or an edge is exactly what must not be cloned in — and matching brightness alone will cheerfully pick a second blemish whose average happens to come out right.
  - **Repairs are graded, not pasted.** Spots apply after the crop and *before* the tone and colour work, so a repair is cloned from pixels that already match its surroundings and then graded along with them. The other order pastes ungraded pixels into a graded picture.
  - **Intensity leaves it alone**, the way it leaves the crop alone. A blemish is either gone or it isn't; half a repair is a smudge.
  - XMP and `.cube` have nowhere to put a local edit, so exporting an edit that uses retouching or masks now says what is being left out instead of quietly handing over a different picture.
- **Crop, straighten and perspective.** Luma could grade a photo but not reframe one.
  - **Crop** by dragging the corners, with a thirds grid and aspect presets (Original, Square, 4:3, 3:2, 16:9). While the crop tool is open the preview is rendered *uncropped*, so what is being cropped away stays visible behind the handles.
  - **Straighten** by hand, or **Auto** — `VNDetectHorizonRequest` finds the horizon on device. If it can't find one it says so rather than claiming the photo is already level, and it ignores implausible angles, because a detector reporting a 40° horizon has found something that isn't one.
  - **Perspective**, vertical and horizontal, for a photo taken looking up at something tall or from off to the side.
  - **Rotate and flip** in quarter turns.
  - Straightening and perspective both zoom just enough that no empty corner can enter the frame — bisected against the actual content quad rather than approximated, because with perspective in play the closed form doesn't exist.
  - Framing runs *before* everything else, so a vignette centres on the crop, a gradient mask is placed against what you can see, and a style is fitted to the picture as framed. It is also the one thing the intensity slider leaves alone: fading a look is one thing, half-cropping a photo is a different picture.
- **Masks — adjustments that apply to part of the photo.** An edit is now a global recipe plus any number of masked layers, each with its own full set of sliders, curves, mixer and toning. Layers stack, so "darken the sky, then warm the subject" behaves the way it reads.
  - **Linear and radial gradients**, placed by dragging handles on the photo.
  - **Luminance range** ("only the shadows") and **colour range** ("only the blues"). Both are measured on the photo *as it currently looks*, so the band tracks your other adjustments instead of the untouched original.
  - **Subject, Background and People**, found on device with Vision — the same foreground-instance and person segmentation Photos uses to lift a subject out of a picture. A photo with no clear subject simply skips the layer rather than doing something surprising.
  - Every mask has invert, opacity, a **Show Mask** overlay, and can be renamed or switched off without being deleted. Masks are stored as *parameters* — two points, a tonal range, "ask Vision" — never as pixels, so a masked edit is still small enough to ride along in `PHAdjustmentData` and still fully re-editable.
  - Vision segmentation is cached per photo, so a mask costs one request rather than one per slider frame.
- **Match a style inside a mask.** With a mask selected, **Match a Style Here** fits a look to that area alone. For a mask that describes content — the subject, the shadows, a colour family — the *same* mask is applied to the style photo too, so the fit is region against region: your subject against their subject, your shadows against their shadows. A gradient has no such meaning on someone else's photo, so a geometric mask measures your region against their whole frame. If the region is too small to describe a look — no subject found, a colour that isn't in the photo — Luma says so instead of fitting to a handful of pixels.
- **Reorder, duplicate and rename masks** from a touch-and-hold. Order matters — layers apply in sequence, so a darkening pass under a warming pass is a different edit from the reverse.
- **Undo and redo, per step.** A whole slider drag is one step, not one per emitted value; resets, curve drags, mixer changes, an intensity change and a style match are each one step too. Bounded at 60 steps.
- **Pinch to zoom and drag to pan the preview**, with double-tap to zoom in or back to fit, and panning bounded so the photo can't be dragged off screen.
- **Compare is a toggle, not a press-and-hold.** The old gesture fought with panning and could strand you on the original if it lost its `onEnded`. Both images share one transform, so you can zoom into a detail and flip back and forth on exactly that detail.
- **The editor lays out for the screen it's on.** Once there's width to spare — landscape, iPad, a Mac window — the controls move into a panel beside the photo instead of squeezing it from below.

### Fixed
- **Luma no longer asks for Photos access on its own.** Finding a card's original called `PHAsset.fetchAssets`, which puts up the access question if it hasn't been answered yet. So the prompt could appear over the editor without you having done anything to ask for it. That lookup now returns nothing until access has been granted, and the question is asked only when you choose to add or save photos. (Build 61.)
- **ProRAW photos saved rotated, and then stopped saving at all.** `CIRAWFilter` develops a DNG **and applies the capture's orientation itself**; `CIImage(contentsOf:)` does neither. Luma treated the two the same and applied `fullSizeImageOrientation` on top, so every ProRAW capture came out a quarter turn wrong — and once the render was also being rotated back into the original's stored layout, the file's dimensions and orientation tag together described a differently-shaped picture than the asset, which Photos refuses outright (`PHPhotosError` 3302, `invalidResource`). The loader now reports whether it has already oriented the image, and the render is written the way the asset displays, tagged as needing no rotation — upright pixels and a tag of 1 cannot disagree with anything.
- **Live Photos can be edited.** A Live Photo is a still *and* a video, and Photos refuses a lone still as the rendered result — it rejects the whole change as an invalid resource, which is why saving in the app failed on almost every recent iPhone photo (Live is on by default). Luma now renders both halves through the same pipeline with `PHLivePhotoEditingContext`, so the motion is graded to match the still. Content-aware masks are dropped from the video frames on purpose: a Vision segmentation per frame is both far too slow to sit inside a save and visibly unstable frame to frame. Everything else — the framing, the tone and colour, the gradient and range masks — applies to the motion exactly as it does to the still.
- **The render no longer carries the source's metadata (`PHPhotosError` 3302 contributor).** A `CIImage` carries its source file's entire property dictionary, and `CIContext`'s encoders write all of it into the output — so a HEIC's metadata ended up inside a JPEG, and EXIF dimension tags described the photo as it was *before* it was cropped or turned. Photos read the resource back, found it disagreeing with itself, and refused it. The render now carries no inherited metadata at all, just its orientation; the original keeps its own, which Photos never replaces. The stale orientation tag that rotated every saved photo was the same problem wearing a smaller hat.
- **The Photos extension could not save.** Two causes in the handover back to Photos. The rendered file was written with an *atomic* write, which creates a temporary sibling and renames it — that needs write access to the containing directory, and inside an editing extension the sandbox grants the *file*, not the folder around it. And the format was chosen from the original's type rather than from the path Photos actually handed over, so a HEIF payload could land in a file Photos had named `.jpeg`. The write is now direct, and the format follows the destination URL.
- **The Mac Catalyst extension was rejected at upload (ITMS-90296).** Every executable in a Mac App Store submission must declare `com.apple.security.app-sandbox`, appex included. The app got it by default; the extension's own entitlements file overrode that default without re-declaring it.
- **Matching a black-and-white photo pinned Saturation at −100.** With no colour on either side, the chroma ratio was zero over a floored denominator, which reads as "desaturate completely" — and nothing downstream corrected it, because the refinement scores chroma *difference* and between two greys there is none. The look was unaffected but the slider was visibly, wrongly at the end of its travel. The seed now leaves saturation and vibrance alone when neither image has colour to compare.
- **The stored edit format is version 3** (masked layers). Version 2 payloads — every edit already saved by an earlier build — still decode, and still reopen with their sliders intact.
- **Saved edits came back rotated 90°.** Two causes, found in that order. A `CIImage` loaded from a file keeps that file's metadata, and it survives `oriented(forExifOrientation:)` — which rotates the *pixels* but leaves the EXIF tag saying "rotate me" — and `CIContext`'s encoders wrote that tag straight into the output. Clearing the tag was not enough on device, which showed the second cause: Photos applies the **asset's** orientation to the file an editing extension hands back, so upright pixels get rotated again whatever their own tag says. The render now happens in display space (where a gradient was placed, and where a vignette belongs) and is then rotated back into the original's stored pixel layout and stamped with the original's orientation tag — so the rendered file describes itself exactly the way the original does, and is right whichever of the two Photos actually honours.
- **The Adjust editor came up blank the first time it was opened.** It was presented with `.sheet(isPresented:)` while its content read a *separate* optional holding the photo, so SwiftUI built the sheet body once before the photo was there. It's bound to the value now.
- **The Photos extension shows something from the moment it loads.** An empty view cannot tell you whether an extension never launched, launched and failed, or launched and is still working — so it now installs a labelled placeholder in `viewDidLoad`, before Photos has even handed over the photo. A blank sheet from here can only mean the extension itself never got that far.
- **The Photos extension was a black sheet because it crashed on launch.** It did not link **PhotosUI** — which vends both `PHContentEditingController` and the extension context class `ExtensionFoundation` looks up when Photos opens an editing extension. Importing the module is not enough to guarantee a link: with nothing from PhotosUI used at runtime beyond a protocol conformance, the framework went unlinked and the lookup trapped in `+[EXConcreteExtensionContextVendor _extensionContextClass]` — *before any of the extension's own code ran*, which is why nothing appeared in its logs and why two rounds of fixes to the editor changed nothing. The target now passes `-framework PhotosUI` explicitly, so the dependency is a link-time fact rather than an inference. Found by pulling the device's crash reports with `devicectl device copy from --domain-type systemCrashLogs`.
- **The extension could also have shown nothing legitimately.** `EditSession`'s initializer was failable, and the extension returned from `startContentEditing` without installing anything when it failed. The session no longer fails; a photo Core Image can't open now says so on screen, and every path through `startContentEditing` installs a view.
- **Cold launch sat on an empty carousel.** Reading previous edits did a synchronous XPC hop into the Photos daemon plus an iCloud key-value-store sync *per thumbnail*, and asked for high-quality images with network access allowed — an iCloud download each before anything appeared. Metadata is now one round trip for the batch, and thumbnails come from whatever is already on device.
- The photo picker button is labelled **Edit** rather than "Edits".

### Changed
- **The legacy Metal pipeline is gone.** `ColorMatchFilter`, `ColorGradingParameters` and `ColorMatchShaders.metal` stopped rendering anything when the parametric pipeline landed and survived only through their own tests — about 600 lines kept alive by nothing. Removing them also freed the target's Metal library, which a Core Image kernel needs to itself.
- **`[ci skip]` in a commit subject now stops an Xcode Cloud run.** Xcode Cloud has no built-in skip condition, so every source commit started a run — and every run that finishes uploads a build and consumes an App Store Connect build number. Iteration builds that go to a device by `devicectl` have no business doing that.
- **Export says what it can't carry.** Neither Camera Raw settings nor a `.cube` LUT can express "only here", so exporting an edit that has masks now says up front how many masked adjustments are being left out, instead of handing over a file that quietly isn't the edit on screen.
- App Intents (**Apply Style**, and the in-app batch) develop through the new solver and renderer, so a Shortcut produces the same edit as the app.
- The in-app usage guide describes the Adjust editor in place of the old style-swap button (the style picker moved inside the editor).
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
