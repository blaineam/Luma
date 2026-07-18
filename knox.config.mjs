// Knox 🦊 audit config for Luma — an on-device photo "style" editor. Resolved
// by `knox audit Luma`. This file lives WITH the repo so the audit surface
// travels with the code.
//
// LAYOUT NOTE: the git repo is NESTED (Apps/Luma/Luma) and Knox's co-located
// lookup only scans one level, so a re-export shim sits at
// Apps/Luma/knox.config.mjs. `root` is therefore pinned to THIS file's directory.
//
// WHAT LUMA IS, honestly: the user picks reference photos from their library
// ("styles"); Luma extracts a colour signature from each, then develops other
// photos to match through a Metal/MPS colour-match pipeline and writes the
// result back to the Photos library (in place, or into a "Luma Edits" album).
// Style thumbnails and intermediates are cached in the app container; the
// edit METADATA (which style, what intensity, which original maps to which
// edited asset) is synced through NSUbiquitousKeyValueStore. Style names are
// generated on-device with Vision (VNClassifyImageRequest) and indexed into
// Spotlight. App Intents expose the whole edit pipeline to Shortcuts and Siri.
//
// There is NO network code in the target, no account, no credential, no
// third-party SDK and no server. Luma also ships NO PrivacyInfo.xcprivacy —
// unlike its three sibling apps, which all declare one. Whether that is an
// omission worth fixing is itself in scope.
//
// The interesting question here is NOT cryptography (there is none) — it is
// PHOTO CUSTODY: whether photos, thumbnails, Vision-derived scene labels and
// the original↔edited mapping stay where the user expects, and whether the
// Shortcuts surface can be used to move photos the user never chose.

import { fileURLToPath } from 'node:url';

export default {
  project: 'Luma',
  root: fileURLToPath(new URL('.', import.meta.url)),

  scope: [
    // Photos-library custody: authorization level requested, in-place edits vs.
    // album writes, and the iCloud-KVS "LumaEdits" metadata dictionary that maps
    // original asset ids to edited ones.
    'Luma/Utilities/PhotoLibraryManager.swift',
    // The on-disk cache: where style thumbnails and intermediates land, and
    // whether they carry file protection.
    'Luma/Utilities/ImageManager.swift',
    'Luma/Utilities/PhotoPickerView.swift',
    // The Shortcuts/Siri boundary — the only caller outside the app. ApplyStyle
    // can SAVE to the library and, invoked bare by voice, offers the user's most
    // recent photo; LatestPhotoProvider is what selects it.
    'Luma/AppIntents',
    // Vision-derived scene labels become style titles and are pushed into
    // Spotlight, i.e. out of the app's sandbox into a system index.
    'Luma/Logic/CPU/StyleTitleGenerator.swift',
    'Luma/Logic/CPU/ImageMatcher.swift',
    // The Metal/MPS pipeline: bounds and memory handling on attacker-sized input.
    'Luma/Logic/GPU/ColorMatchFilter.swift',
    'Luma/Logic/GPU/ColorGradingParameters.swift',
    // Entitlement reach (iCloud KVS + the increased-memory-limit flag).
    'Luma/Luma.entitlements',
  ],

  focusAreas: [
    'privacy',          // photo custody, Spotlight indexing, scene labels, KVS metadata
    'data-at-rest',     // cached thumbnails/intermediates and file protection
    'platform',         // Photos authorization levels, entitlements, Vision on-device
    'business-logic',   // what a Shortcut can make Luma read, save, or overwrite
    'input-validation', // IntentFile / HEIC decode paths and image bounds
    'memory-safety',    // GPU + ImageIO handling of hostile or huge images
  ],

  threatModel: `
    What Luma holds: the user's photographs — and, more subtly, a derived record
    of WHICH photos they cared enough about to edit and how those photos map to
    one another. There is no account, no key material, no server and no network
    egress in the target.

    Attacker capabilities worth modelling:
      - AN ATTACKER WITH THE USER'S iCLOUD ACCOUNT. The "LumaEdits" dictionary in
        NSUbiquitousKeyValueStore holds style asset ids, intensities, and
        original→edited asset associations in the clear. That is a map of the
        user's editing history and photo relationships, synced off-device. A
        prior in-repo audit (SECURITY_AUDIT.md, 2026-04-06) raised exactly this
        as C1; confirm whether it was addressed, partially addressed, or simply
        left, and judge the residual exposure honestly rather than restating the
        old finding.
      - A MALICIOUS OR CARELESS SHORTCUT. ApplyStyleIntent WRITES to the Photos
        library, and — invoked by voice with no photo, where no picker can be
        shown — reaches for the user's MOST RECENT PHOTO behind a confirmation.
        The questions: is that confirmation actually enforced on every path, can
        an intent be driven to overwrite ORIGINALS (the "Update Original Photos"
        setting) without the user understanding it, and can a Shortcut extract
        photo bytes it was never handed?
      - SOMEONE WITH THE UNLOCKED DEVICE, or another process reading residue.
        Thumbnails and full-size intermediates are cached in the container.
        ImageManager writes with .completeFileProtection in the paths reviewed
        here — verify EVERY write path does, including the ones a crash or a
        cancelled edit leaves behind.
      - DEVICE THEFT AT REST (locked). File protection on the cache is the only
        control; the app stores no secret to protect.
      - A HOSTILE IMAGE. Intent inputs are decoded through IntentImageNormalizer
        and pushed into a Metal pipeline under a tight jetsam limit in a
        background-launched process. Unbounded dimensions or a malformed HEIC are
        a denial-of-service (and potentially worse) primitive.
      - THE SPOTLIGHT INDEX as an information sink: Vision scene labels ("Beach",
        "Bedroom") derived from the user's own photos are written into a
        system-wide index that other surfaces can query.

    Trust boundaries:
      - The Photos library authorization boundary — note that Luma requests both
        full-library and add-only access on different paths; which is used where
        matters.
      - iCloud KVS — outside the device, inside the user's Apple account.
      - The App Intents / Shortcuts / Siri boundary.
      - Core Spotlight — outside the app sandbox.

    Crown jewels:
      - The user's photos, and the guarantee that Luma never sends them anywhere.
      - The integrity of ORIGINALS: an edit must never destroy an original the
        user did not consent to overwrite.
      - The editing-history metadata, which is a behavioural record even when the
        photos themselves stay put.
  `,

  acceptedRisks: [
    { id: 'accepted.photos-read-write-by-design', note: 'Reading the library to pick styles and writing developed photos back (in place, or into the "Luma Edits" album) is the app\'s entire purpose. Do not flag the access itself. DO flag writes that destroy an original without an explicit user-facing choice, or reads that exceed the authorization the user granted.' },
    { id: 'accepted.on-device-vision', note: 'Style titles come from on-device VNClassifyImageRequest — no image or label ever leaves the device for classification. Do not model this as a cloud ML call. Flagging where the resulting LABELS end up (Spotlight, KVS) is in scope; flagging the classification itself is not.' },
    { id: 'accepted.no-network-no-crypto-no-account', note: 'Luma has no server, no account, no credential, no analytics, no third-party SDK, and no outbound network code. Do not invent transport-security, authn or key-management findings. A network call or a stored secret discovered in the target IS a real finding.' },
    { id: 'accepted.prior-audit-superseded', note: 'SECURITY_AUDIT.md (2026-04-06) is a PRIOR manual audit, not a statement of current state — several of its findings have since been remediated (e.g. cache writes now use .completeFileProtection). Read it as history and as a checklist to re-verify, NOT as a list of live findings to restate. Confirm each against today\'s code before reporting it.' },
  ],

  contextDocs: [
    'SECURITY_AUDIT.md', // prior manual audit — re-verify, do not restate
    'README.md',         // the intended pipeline + intent contracts
  ],
};
