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
import { execFileSync } from 'node:child_process';

// DEDICATED UI SIMULATORS. The default "iPhone 17 Pro Max" / "iPad Pro 13-inch
// (M5)" devices are shared by every app's suites, and several agents run UI
// suites at once. On 2026-10-05 Luma's `ui` failed 8–11 tests because other
// suites were driving the same iPhone at the same moment (Zap, SightQuick, and
// an orphaned Mi Speaks launch-test run that left it in landscape). The UI
// suites therefore run on simulators only Luma uses, created on first use on
// the newest iOS runtime and shut down afterwards (`shutdownSimulator`).
function dedicatedSimulator(name, deviceType) {
  try {
    const list = (...a) => JSON.parse(execFileSync('xcrun', ['simctl', 'list', ...a, '--json'], { encoding: 'utf8' }));
    for (const devs of Object.values(list('devices').devices)) {
      const hit = devs.find((d) => d.name === name && d.isAvailable);
      if (hit) return `platform=iOS Simulator,id=${hit.udid}`;
    }
    const runtime = list('runtimes').runtimes
      .filter((r) => r.platform === 'iOS' && r.isAvailable)
      .sort((x, y) => x.version.localeCompare(y.version, undefined, { numeric: true }))
      .pop();
    if (runtime) {
      const udid = execFileSync('xcrun', ['simctl', 'create', name, deviceType, runtime.identifier], { encoding: 'utf8' }).trim();
      return `platform=iOS Simulator,id=${udid}`;
    }
  } catch { /* no simctl on this host — fall through */ }
  return null;
}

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
    //    What it reaches beyond the app: the Photos editing extension cannot host
    //    XCTest, so its logic lives in LumaCore and is tested here — the
    //    cancel-confirmation decision (EditSession.hasUnsavedChanges), the
    //    payload round trip, and the shared render-and-write path
    //    (LumaPhotoEditor.renderedData/write). The encrypted iCloud-KVS edit mirror
    //    runs against an in-memory store and an explicit key, and the Photo Studio
    //    handoff against a temporary container, so neither needs entitlements.
    //
    //    STILL SKIPPED UNDER SOREN (CODE_SIGNING_ALLOWED=NO, no Photos access):
    //    PhotoOrientationRoundTripTests (2) and five PhotoLibraryManagerIntegration
    //    tests need Photos authorization; CullingTests' feature-print test needs
    //    Vision, which the Simulator lacks (it runs in `mac`). The pass count
    //    includes these as skips — read the skip count, not just the green.
    //
    //    TEST-STORE ISOLATION: under XCTest LumaStorage.root is a scratch folder
    //    (LumaStorage.isHostingTests). That matters most for `mac`, below.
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

    // ── The UI suite: XCUITest flows. Most launch with the app's deterministic
    //    `-LumaScreenshotMode -LumaScreenshotScene <scene>` mode, which drives the
    //    shipping views over bundled samples with no Photos prompt
    //    (ScreenshotSceneUITests, EditWorkflowTests, SaveFunctionalityTests):
    //    welcome wall, slider reset + undo/redo, aspect presets, adding a mask,
    //    culling's keeper, reset-all, section switching, settings persistence across
    //    relaunch, the guide. LumaUITests covers the real (non-scene) launch: welcome
    //    screen, workflow menu, Styles entry. The screenshot capture tool
    //    (Tools/capture_screenshots*.sh) is still NOT a suite: it is a capture
    //    tool, not a test.
    //
    //    Unsigned is fine — nothing here asserts on the App Group, Keychain or KVS.
    ui: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      destination: dedicatedSimulator('Luma UI iPhone 17 Pro Max', 'com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max')
        ?? 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      shutdownSimulator: true,
      extraArgs: ['-only-testing:LumaUITests', '-parallel-testing-enabled', 'NO'],
      description: 'LumaUITests on a dedicated iPhone 17 Pro Max simulator',
    },

    // ── The shipped Mac app (Mac Catalyst): the same LumaTests, on the Mac. This
    //    is where the Metal lens-distortion kernel is proven to load on Mac
    //    (LensCorrectionTests.testTheDistortionKernelLoads — the -fcikernel
    //    project-scope flag must reach the Catalyst Metal compile), where Vision
    //    actually runs (horizon detection, feature prints), and where the
    //    AppStoreRatingManager macOS branch compiles.
    //
    //    SAFETY: an unsigned Catalyst test host is NOT sandboxed. Without the
    //    XCTest redirect in LumaStorage it would resolve the shipping Mac app's real
    //    ~/Library/Group Containers/group.com.blainemiller.Luma (the owner's styles
    //    and presets — tests clear presets) and the real ~/Documents.
    //    TestStorageIsolationTests guards that redirect; keep it green.
    mac: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      platform: 'macos',
      destination: 'platform=macOS,variant=Mac Catalyst',
      extraArgs: ['-only-testing:LumaTests', '-parallel-testing-enabled', 'NO'],
      description: 'LumaTests on Mac Catalyst',
    },

    // ── iPad layout: the UI suite on a 13-inch iPad, where width-dependent layout
    //    bugs show (the EditCard first-row overhang in the README was one). Soren
    //    runs suites one after another, so this boots after the iPhone run, not
    //    alongside it. Tagged 'ui' (slow).
    ipad: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      destination: dedicatedSimulator('Luma UI iPad Pro 13-inch (M5)', 'com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB')
        ?? 'platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=latest',
      shutdownSimulator: true,
      extraArgs: ['-only-testing:LumaUITests', '-parallel-testing-enabled', 'NO'],
      tags: ['ui'],
      description: 'LumaUITests on a dedicated iPad Pro 13-inch (M5) simulator',
    },
  },

  // No `l10n` suite: `levi audit Luma` (non-deep) is clean (exit 0, no gaps) as of
  // 2026-10-05. The README's `levi audit Luma --deep` remains the real check and
  // is a manual, build-heavy step.

  // No migration surface: styles are Photos-library asset ids plus an iCloud-KVS
  // metadata dictionary, with no versioned schema to upgrade. The one migration-ish
  // path — StyleTitleGenerator's idempotent one-time naming of pre-1.5.0 styles — is
  // covered inside the `unit` suite rather than by a separate harness.

  release: { requireGreen: ['unit', 'ui', 'mac', 'ipad'] },
};
