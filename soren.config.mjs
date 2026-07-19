// soren.config.mjs — QA suites for Luma.
//
// Run locally:   node ../../_shared/soren/soren.mjs run Luma
//                node ../../_shared/soren/soren.mjs run Luma unit
//                node ../../_shared/soren/soren.mjs doctor Luma
//
// Soren (🦉, the QA counterpart to Rocket) lives in _shared/soren and is pluggable
// per project via this file. See _shared/soren/docs/config.md for every field.
//
// LAYOUT NOTE: the git repo is NESTED — Apps/Luma/Luma. Soren's discovery only
// scans one level (Apps/<Dir>/soren.config.mjs), so a one-line re-export shim
// lives at Apps/Luma/soren.config.mjs and points here. Because that shim makes
// the *resolved* config path the OUTER directory, `root` is pinned explicitly to
// this file's own directory rather than left to default.
//
// SIMULATOR NOTE: `OS=latest` is not decoration. This machine carries three iOS
// runtimes (26.5 and TWO distinct 27.0 builds) that expose identically-named
// devices; an unpinned `name=…` destination is ambiguous and intermittently dies
// with "Mach error -308 (ipc/mig) server died" before a single test runs.

import { fileURLToPath } from 'node:url';

export default {
  name: 'Luma',
  root: fileURLToPath(new URL('.', import.meta.url)),

  suites: {
    // ── The unit suite: LumaTests/{Unit,Integration} — the Metal/MPS color-match
    //    pipeline (ColorMatchFilter, ColorGradingParameters), the CPU-side
    //    ImageMatcher ranking and StyleTitleGenerator, and the App Intents edit
    //    pipeline (which injects a mock through EditPipelineProvider.make).
    //
    //    Luma has NO coverage-ratchet script — unlike Deepsi/Embr/Mi Speaks, its
    //    .local-ci.conf sets no PREBUILD_CMD. Scripts/run_tests.sh exists but pins a
    //    destination that no longer exists on this machine ("iPhone 16, OS=18.6"),
    //    so it is deliberately not wrapped: it would fail for reasons unrelated to
    //    the code under test.
    //
    //    HISTORICAL NOTE: LumaTests/PhotoLibraryManagerIntegrationTests used to be
    //    skipped here because it HUNG FOREVER on the simulator — not failed, hung.
    //    PhotoLibraryManager's id-mapping helpers filtered their input and then
    //    called PHPhotoLibrary's mapping APIs unconditionally, including with an
    //    EMPTY array once every id had been filtered out; that synchronous Photos
    //    XPC round-trip never returns on a simulator with no Photos authorization.
    //    Fixed by early `guard !…isEmpty else { return [] }` in both localId2CloudId
    //    and cloudId2LocalId (which also removes a pointless blocking IPC from the
    //    shipping app), plus skipUnlessPhotosAuthorized() on the remaining tests that
    //    reach a mapping API with non-empty input. The class is back in the gate.
    unit: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      extraArgs: [
        '-only-testing:LumaTests',
        '-parallel-testing-enabled', 'NO',
      ],
      description: 'LumaTests unit + integration',
    },

    // ── The UI suite: real XCUITest assertions over the welcome screen, the tools
    //    panel, the intensity slider, the Styles manager, save/export behaviour and
    //    the photo-library permission-denied path. These are genuine tests, not a
    //    screenshot rig — the screenshot capture tool is a separate shell entry
    //    point (Tools/capture_screenshots.sh, Tools/capture_screenshots_mac.sh) and
    //    is intentionally NOT a suite: it is a capture tool, not a test.
    //
    //    Unsigned is fine — Luma holds no keychain items and no App Group; its only
    //    entitlements are iCloud KVS and the increased-memory-limit flag, neither of
    //    which the UI tests assert on.
    ui: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      extraArgs: ['-only-testing:LumaUITests', '-parallel-testing-enabled', 'NO'],
      description: 'LumaUITests on the iPhone 17 Pro Max simulator',
    },
  },

  // No migration surface: styles are Photos-library asset ids plus an iCloud-KVS
  // metadata dictionary, with no versioned schema to upgrade. The one migration-ish
  // path — StyleTitleGenerator's idempotent one-time naming of pre-1.5.0 styles — is
  // covered inside the `unit` suite rather than by a separate harness.

  release: { requireGreen: ['unit', 'ui'] },
};
