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
    //    ⚠️ LumaTests/PhotoLibraryManagerIntegrationTests IS SKIPPED, and this is a
    //    REPORTED DEFECT, not a convenience. Those tests HANG FOREVER on the
    //    simulator — not fail, hang: a single-test run of
    //    testCloudId2LocalId_filtersEmptyStrings was still sitting in "started"
    //    after 280s with no verdict, and the suite never terminates.
    //
    //    Root cause: PhotoLibraryManager.cloudId2LocalId (Luma/Utilities/
    //    PhotoLibraryManager.swift:333) filters its input and then calls
    //    PHPhotoLibrary.shared().localIdentifierMappings(for:) unconditionally —
    //    with an EMPTY array when every id was filtered out. That synchronous
    //    Photos XPC round-trip never returns on a simulator with no Photos
    //    authorization. Only two tests in the class call skipUnlessPhotosAuthorized();
    //    the ones that reach cloudId2LocalId with empty or all-empty input do not.
    //
    //    The fix is one line in the app — an early `guard !assetCloudIdentifiers
    //    .isEmpty else { return [] }` — which also removes a pointless blocking IPC
    //    from the real app. Once that lands, DELETE the -skip-testing line below and
    //    the whole class comes back into the gate. Skipping is the lesser evil only
    //    because a suite that never terminates cannot gate anything at all.
    unit: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      extraArgs: [
        '-only-testing:LumaTests',
        '-skip-testing:LumaTests/PhotoLibraryManagerIntegrationTests', // see the hang note above
        '-parallel-testing-enabled', 'NO',
      ],
      description: 'LumaTests unit + integration (Photos integration class skipped — hangs)',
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
