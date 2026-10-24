# Recipes into Luma — the Apply Recipe intent and `luma://apply-recipe`

The contract for handing Luma a look from outside: a Shortcut, another app,
or a language model writing sliders from a sentence. Ari's "Describe a Look
for Luma" is the first caller, and this document is also what Ari gives its
model as the tool description, so keep the schema section exact.

## Why a recipe and not a picture

Luma's edits are parameters. A style match, a preset, a paste — every one
ends as a `LumaRecipe`: the sliders, the curves, the masked layers, and the
framing. Rendering is just that recipe run over the photo, so whatever
arrives as a recipe is editable the moment it lands: every slider is where
the recipe put it, and the person finishes the look by hand.

That is also the honest shape for a language model. A model asked for "a
moody film look" does not see the photo (unless it is a vision model and
was actually given the frame); it knows what the words usually mean in
slider terms. Writing those sliders and letting Luma render them keeps the
model's contribution visible and reversible — the opposite of a model
handing back pixels and calling it an edit.

## The three doors

| Entry | What it does | Needs |
|---|---|---|
| **Apply Recipe** (App Intent) | Renders a photo through the recipe, saves the result to Photos, returns the file. Optional *Save as Preset* keeps the recipe under a name. | Photo (or your latest photo), Recipe JSON, optional Intensity 0–100 |
| **Save Recipe as Preset** (App Intent) | Keeps the recipe in the editor's Presets without rendering anything. | Name, Recipe JSON |
| **Edit Recipe in Luma** (App Intent) and **`luma://apply-recipe`** (URL) | Opens Luma's editor on the photo being worked on with the recipe live on the sliders. | Recipe JSON, optional name and intensity |

All three decode the same JSON and refuse the same things, with the same
messages (below).

### The URL

```
luma://apply-recipe?recipe=<percent-encoded JSON>&intensity=80&name=Moody%20Film&source=Ari
luma://apply-recipe?handoff=<id>&source=Ari
luma://apply-recipe?recipe=…&name=Moody%20Film&preset=1
```

- `recipe` — the JSON, percent-encoded. A flat adjustments object is a few
  hundred bytes; every URL opener handles it. Build it with `URLComponents`
  and query items rather than by hand.
- `handoff` — for a full recipe with masks that would not fit a URL: the
  caller writes `PhotoStudioHandoff/<id>.recipe.json` into the shared App
  Group `group.com.blainemiller.photostudio` (the same container the Photo
  Studio handoff uses; `id` is hex and dashes, up to 64 characters), then
  opens the URL. Luma reads the file once and removes it.
- `intensity` — 0…100, how much of the recipe to apply. Defaults to 100: a
  recipe is already the look. Wins over an `intensity` inside the JSON.
- `name` — what the editor calls the look (and the preset, if saved).
- `source` — who sent it, for the title when there is no name ("Recipe
  from Ari").
- `preset` — `1` keeps the recipe under its name in the editor's Presets
  as soon as it arrives; any other value is the name to keep it under.

What happens in Luma:

1. If a photo is open in the editor, the recipe lands on it: the sliders
   move to the recipe's values and the card behind the editor re-renders.
2. Otherwise the newest developed card on the board takes it and the editor
   opens on that card.
3. With an empty board Luma asks for a photo; the recipe waits and lands on
   it once it has developed.

The photo's own framing (crop, straighten, perspective) is kept. A crop
belongs to the photo it was drawn on.

A refused recipe shows an alert in Luma saying which field and why. Callers
must list `luma` in `LSApplicationQueriesSchemes` or `canOpenURL` answers
false however Luma is installed; on macOS `NSWorkspace` opens it directly.

## The JSON

Two shapes. Missing keys mean "untouched". Unknown keys are an error, so a
typo cannot silently do nothing.

### Bare adjustments (the usual case)

```json
{
  "name": "Moody Film",
  "exposure": -0.1,
  "contrast": 0.3,
  "highlights": -0.2,
  "shadows": 0.15,
  "saturation": -0.25,
  "warmth": 0.1,
  "grain": 0.35,
  "vignette": 0.2,
  "splitToning": { "shadowHue": 210, "shadowStrength": 0.25, "highlightHue": 40, "highlightStrength": 0.15 },
  "colorMixer": { "blue": { "saturation": -0.3 }, "orange": { "luminance": 0.1 } },
  "curves": { "master": [0.03, 0.24, 0.5, 0.76, 0.97] }
}
```

### Full recipe (what Luma exports)

```json
{ "base": { …adjustments as above… }, "geometry": {…}, "layers": […], "retouch": […] }
```

`geometry`, `layers` and `retouch` are Luma's own Codable shapes, for
recipes Luma wrote. Hand-written and model-written recipes should use the
bare shape.

### Fields

**Envelope** (either shape): `name` (text), `intensity` (0…100). Both
optional. `source`, `notes`, `description`, `$schema` and `version` are
accepted and ignored.

**Light** — all −1…1, 0 = untouched:
`exposure` (±1 is ±3 EV), `brilliance`, `highlights`, `shadows`,
`contrast`, `brightness`, `blackPoint`, `whitePoint`.

**Color** — all −1…1:
`saturation`, `vibrance`, `warmth` (+ warmer), `tint` (+ magenta, − green).

**Detail**:
`sharpness` 0…1, `definition` 0…1, `noiseReduction` 0…1,
`chromaticAberration` −1…1, `defringe` 0…1.

**Effects**:
`vignette` −1…1 (+ darkens the corners, − lightens), `grain` 0…1,
`blackAndWhite` true/false (converts after the color mixer, so the mixer's
per-band luminance becomes the channel mix).

**`curves`** — object with any of `master`, `red`, `green`, `blue`, each
five numbers 0…1: the output at input 0, ¼, ½, ¾, 1. Identity is
`[0, 0.25, 0.5, 0.75, 1]`. Lift the first for faded blacks, lower the last
for rolled-off highlights, raise the middle to brighten. Luma's exported
form `{"master": {"values": [...]}}` is also accepted.

**`colorMixer`** — object keyed by band: `red`, `orange`, `yellow`,
`green`, `aqua`, `blue`, `purple`, `magenta`, each with any of `hue`,
`saturation`, `luminance`, all −1…1. (`hue` shifts the band toward its
neighbours; +1 is a full step.) Luma's exported form `{"bands": [8 objects
in that order]}` and a bare eight-object array are also accepted.

**`splitToning`** — `shadowHue` 0…360, `shadowStrength` 0…1,
`highlightHue` 0…360, `highlightStrength` 0…1, `balance` −1…1 (moves the
shadow/highlight split). Hues in degrees: 0 red, 40 orange, 60 yellow, 120
green, 180 cyan, 210 blue, 270 purple, 300 magenta. A strength of 0 means
no toning however the hue is set.

### Intensity

Intensity scales every slider toward "untouched" — the same thing the
editor's intensity slider does — so 50 on a contrast of 0.3 renders 0.15.
Hues and framing do not scale (a direction is not an amount). The preset,
when saved, keeps the full recipe, not the scaled one.

## Refusals

Every refusal names the field. These go back to Shortcuts as the error, to
Ari's model as the tool result, and to the person as an alert.

| Case | Message |
|---|---|
| Not JSON | The recipe isn't valid JSON. |
| Not an object | The recipe must be a JSON object of Luma adjustments. |
| A key Luma does not have | Unknown recipe field: saturaton. Luma's sliders are exposure, brilliance, … |
| A value outside its range | contrast is 1.4, outside its range of -1…1. |
| Wrong type | exposure must be a number. |
| Wrong count | curves.master needs 5 values, not 2. |
| Nothing changed | The recipe doesn't change anything — every value is at its default. |

Out-of-range values are **refused, not clamped**. Luma's own `sanitized()`
clamps anything that reaches the renderer, but a recipe that quietly
renders differently from what was written teaches its writer nothing.

## For a model writing recipes (the tool description)

The compact form Ari embeds as its system prompt is in
`docs-recipe-prompt.md`. It says the same thing as this file in fewer
words; change both together.

## Where it lives

- `LumaCore/Storage/RecipeImport.swift` — decoding, validation, the URL.
- `LumaCore/Photos/RecipeInbox.swift` — the recipe waiting for its card.
- `Luma/AppIntents/ApplyRecipeIntent.swift` — the three intents.
- `Luma/UI/LumaApp.swift` (`onOpenURL`), `ContentView.routeIncomingRecipe`,
  `EditCard.adoptIncomingRecipe` — the route into the editor.
- Tests: `LumaTests/Unit/RecipeImportTests.swift`,
  `RecipeIntentsTests` in `AppIntentsTests.swift`.

## Not done

- No recipe *out* over a URL: Luma exports XMP/.cube/JSON through the share
  sheet, not to a caller. "Ask Ari to adjust what I did" would need it.
- The intents take JSON text, not a Recipe file; Shortcuts' Text actions
  carry it fine, a `.json` file from Files has to go through Get Text.
- Masks (`layers`) ride through from a Luma export but there is no
  documented hand-writable shape for them yet.
