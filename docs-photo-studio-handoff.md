# Luma → Ari Photo Studio handoff

The contract between the two apps, so the Ari side can be written without
reading Luma's source.

## Why the line is drawn here

Luma is a developing room. Every edit is a parameter that can be read back,
changed and reversed, and nothing it does invents content — even
content-aware fill rebuilds a spot from texture already in the frame, which
is what spotting a print has always meant.

Ari's Photo Studio is a generative editor. Taking a whole object out and
having something plausible appear behind it is a different operation, and
one Luma should not quietly start doing: a photograph with invented content
in it is no longer a record of what was there. Keeping that on the other
side of an app boundary makes the distinction visible instead of burying it
in a slider.

## What Luma does

1. Writes the **edited** frame (what is on screen, not the original) as HEIC
   into the shared container, plus a JSON manifest beside it.
2. Opens `ari://photo-studio?handoff=<id>`.

Nothing else. Luma does not wait for a result and does not expect one back;
Ari saving to Photos is a complete outcome.

## Shared container

Both apps need the App Group **`group.com.blainemiller.photostudio`**.

Neither existing group would do: Luma's is its own, and Ari's is Mi Speaks'.
A third one, named for what it carries, keeps either app's private storage
out of the other's reach.

```
<group>/PhotoStudioHandoff/<id>.heic   the frame
<group>/PhotoStudioHandoff/<id>.json   the manifest
```

## Manifest

```json
{
  "sourceApp": "Luma Editor",
  "assetIdentifier": "<PHAsset localIdentifier, or absent>",
  "intent": "removeObject",
  "createdAt": "2026-09-15T21:04:00Z"
}
```

- `intent` is `removeObject` or `open`. It says which tool to land on, not
  what to do.
- `assetIdentifier` is present when the frame came from the Photos library,
  so Ari can save back over the original rather than creating a duplicate.
  Treat it as a hint: the frame has Luma's edit baked in, so writing it back
  replaces that asset's rendered content.

## What Ari needs

1. Add `group.com.blainemiller.photostudio` to its entitlements.
2. Handle `ari://photo-studio?handoff=<id>` in the existing `onOpenURL`
   switch in `AriApp.swift`, beside `look`/`camera`.
3. Read `<id>.heic` and `<id>.json` from the shared container, **copy them
   into Ari's own storage**, then open Photo Studio on that image.
4. Delete the pair once copied.

Luma sweeps anything older than an hour on its next handoff, so a file left
behind is tidied rather than kept forever — but the receiving app copying
promptly is what keeps a shared container from filling with photographs.

## Failure behaviour

Luma shows the button only when **both** the shared container resolves and
`ari://` can be opened, so a device without Ari never sees a door to
nowhere. Luma must also list `ari` in `LSApplicationQueriesSchemes` or
`canOpenURL` answers false however Ari is installed.

## Not done

A return path. Ari could write `<id>-result.heic` and open
`luma://photo-studio-return?handoff=<id>`, which would let the generative
result come back as a new card. It needs a URL scheme on Luma's side, which
Luma does not have, and it is only worth adding if the round trip is what
people actually want rather than saving from Ari directly.
