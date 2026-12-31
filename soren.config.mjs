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

    // ── The UI suite: XCUITest flows. Every test launches with `-LumaUITestMode`
    //    (DEBUG only; see LumaCore/Storage/UITestMode.swift): scratch store and
    //    defaults, seeded styles or a ready board on request, and stand-ins for the
    //    Photos picker, saving and cull filing — so the develop flow runs end to
    //    end (pick → match → develop → save) with no library. `-LumaScreenshotScene
    //    <scene>` still lands on the rig's editor/culling/settings scenes, which
    //    drive the shipping views over bundled samples with no Photos prompt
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

    // ── The UI suite on the shipped Mac app (Mac Catalyst).
    //
    //    SAFETY FIRST: the owner's real Luma is installed on this Mac, and its
    //    styles, presets and settings sit in ~/Library/Group Containers/
    //    group.com.blainemiller.Luma and its sandbox container. Every UI test
    //    launches with -LumaUITestMode (DEBUG only), which keeps the store under
    //    $TMPDIR/LumaUITestStorage and the settings in the com.blainemiller.Luma.uitest
    //    suite, never resolves an App Group container, and stands in for Photos
    //    (UITestModeTests pins this). The build is also signed ad hoc WITHOUT
    //    entitlements and WITHOUT the sandbox: the XCUITest runner has to be
    //    signed to launch at all, but an ad-hoc signature carrying the app's
    //    entitlements would either be refused (iCloud KVS needs a profile) or,
    //    sandboxed under the shipping bundle id, adopt the real app's container.
    //
    //    Mac differences the tests branch on: menus are menu-bar style, styles
    //    are deleted from the context menu (no swipe), and Vision runs. Taps go
    //    through hit(), which clicks (tap() never reached the SwiftUI controls),
    //    alert buttons are taken from the window (the Touch Bar carries an
    //    unclickable copy), texts are read from label, value or title, and
    //    ENABLE_HARDENED_RUNTIME=NO lets the ad-hoc runner load the ad-hoc test
    //    bundle (library validation otherwise refuses it).
    //
    //    NOT YET GREEN (2026-10-09): written and probed, not iterated to green.
    //    A Mac UI run drives the real pointer on the logged-in desktop, and the
    //    owner was using this Mac at the time, so it was stopped after the
    //    probes (welcome screen: 2 of 4 passing; the remaining gaps are Mac
    //    menu and alert lookups). Run it when the Mac is idle, and add it to
    //    release.requireGreen once green. Isolation was verified: the real
    //    group.com.blainemiller.Luma container and the sandboxed app's prefs kept
    //    their mtimes across the probe runs.
    'uimac-red': {
      type: 'xcodebuild-test', project: 'Luma.xcodeproj', scheme: 'Luma', platform: 'macos',
      destination: 'platform=macOS,variant=Mac Catalyst',
      extraArgs: [
        '-only-testing:LumaUITests/CullingFlowTests/testTheReviewerMovesThePick',
        '-only-testing:LumaUITests/DevelopFlowTests/testPickedPhotosDevelopAndSave',
        '-only-testing:LumaUITests/EditorSectionTests/testCompareTogglesTheOriginal',
        '-only-testing:LumaUITests/EditorSectionTests/testPresetsSaveApplyRenameAndDelete',
        '-only-testing:LumaUITests/EditorSectionTests/testTheColorMixerAdjustsOneBandAtATime',
        '-only-testing:LumaUITests/LibraryFlowTests/testDeletingEveryStyleLeavesTheEmptyState',
        '-only-testing:LumaUITests/LibraryFlowTests/testRegeneratingANameKeepsATitle',
        '-only-testing:LumaUITests/LibraryFlowTests/testReopeningPreviousEditsPutsThemOnTheBoard',
        '-only-testing:LumaUITests/LibraryFlowTests/testSettingsReachedFromTheMenu',
        '-only-testing:LumaUITests/ScreenshotSceneUITests/testAddingALinearGradientAddsAMask',
        '-only-testing:LumaUITests/ScreenshotSceneUITests/testResettingASliderIsUndoable',
        '-only-testing:LumaUITests/WelcomeFlowTests/testWithoutPhotosAccessEveryEntryExplainsWhy',
        '-parallel-testing-enabled', 'NO',
        'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGN_IDENTITY=-', 'CODE_SIGN_STYLE=Manual',
        'DEVELOPMENT_TEAM=', 'CODE_SIGN_ENTITLEMENTS=', 'ENABLE_APP_SANDBOX=NO', 'ENABLE_HARDENED_RUNTIME=NO',
      ],
      description: 'temp: the red alert tests', 
    },
    uimac: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      platform: 'macos',
      destination: 'platform=macOS,variant=Mac Catalyst',
      extraArgs: [
        '-only-testing:LumaUITests', '-parallel-testing-enabled', 'NO',
        'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGN_IDENTITY=-', 'CODE_SIGN_STYLE=Manual',
        'DEVELOPMENT_TEAM=', 'CODE_SIGN_ENTITLEMENTS=', 'ENABLE_APP_SANDBOX=NO', 'ENABLE_HARDENED_RUNTIME=NO',
      ],
      tags: ['ui'],
      description: 'LumaUITests on Mac Catalyst (UI-test mode, ad hoc, unsandboxed, no entitlements)',
    },

    // ── The headline coverage figure: the unit and UI tests in ONE run, so
    //    xccov merges what each reaches. Neither suite alone sees the whole
    //    app — the UI tests drive the views, the unit tests the pipeline and
    //    the logic the UI cannot reach (Photos-library paths, intents).
    //
    //    The figure covers two targets: Luma.app and the LumaPhotoEditing
    //    extension. LumaCore is compiled into BOTH, so its lines count twice
    //    (covered by the app run, attributed to the extension by file), and the
    //    extension's own PhotoEditingViewController can only run hosted by
    //    Photos.app, never under XCTest. The per-target numbers are in the
    //    run record; the extension is deliberately NOT excluded.
    coverage: {
      type: 'xcodebuild-test',
      project: 'Luma.xcodeproj',
      scheme: 'Luma',
      destination: dedicatedSimulator('Luma UI iPhone 17 Pro Max', 'com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max')
        ?? 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      shutdownSimulator: true,
      extraArgs: ['-only-testing:LumaTests', '-only-testing:LumaUITests', '-parallel-testing-enabled', 'NO'],
      tags: ['ui'],
      description: 'LumaTests + LumaUITests together on the dedicated iPhone simulator (merged line coverage)',
    },
  },

  // No `l10n` suite: `levi audit Luma` (non-deep) is clean (exit 0, no gaps) as of
  // 2026-10-05. The README's `levi audit Luma --deep` remains the real check and
  // is a manual, build-heavy step.

  // No migration surface: styles are Photos-library asset ids plus an iCloud-KVS
  // metadata dictionary, with no versioned schema to upgrade. The one migration-ish
  // path — StyleTitleGenerator's idempotent one-time naming of pre-1.5.0 styles — is
  // covered inside the `unit` suite rather than by a separate harness.

  // `uimac` is not in the gate yet: see its NOT YET GREEN note above.
  release: { requireGreen: ['unit', 'ui', 'mac', 'ipad'] },
};
