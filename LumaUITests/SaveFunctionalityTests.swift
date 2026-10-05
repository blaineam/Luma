//
//  SaveFunctionalityTests.swift
//  LumaUITests
//
//  Settings that decide how edits are saved, and the save action's
//  visibility. Driven through the deterministic screenshot launch mode, so
//  nothing depends on the simulator's Photos library or permission state.
//
//  The previous version of this file asserted nothing — `XCTAssertTrue(true)`,
//  `_ = toggles.count`, and checks wrapped in "if it exists" — so it passed
//  whether or not any of this worked.
//

import XCTest

final class SaveFunctionalityTests: XCTestCase {

    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        #if !targetEnvironment(macCatalyst)
        // The Simulator's orientation outlives a test run. Another suite's
        // launch tests (runsForEachTargetApplicationUIConfiguration) left the
        // shared device in landscape, where these portrait layouts put the
        // toolbar and the crop presets off-screen (11 failures, 2026-10-05).
        XCUIDevice.shared.orientation = .portrait
        #endif
        app = XCUIApplication()
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    private func launch(_ scene: String) {
        app.launchArguments = ["-LumaScreenshotMode", "-LumaScreenshotScene", scene]
        app.launch()
    }

    // MARK: - Save button

    /// Nothing to save on the welcome screen, so no Save action.
    func testThereIsNoSaveActionBeforeAnythingIsDeveloped() {
        launch("welcome")
        XCTAssertTrue(app.buttons["Add Photos"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Save"].exists)
    }

    // MARK: - Settings

    func testSettingsOfferTheSaveChoices() {
        launch("settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15), "the Settings screen")
        XCTAssertTrue(app.switches["Update Original Photos"].exists
                      || app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Update Original Photos")).firstMatch.exists,
                      "the in-place vs copy choice")
        XCTAssertTrue(app.staticTexts["Default Intensity"].exists)
        XCTAssertEqual(app.sliders.count, 1, "one slider: the default intensity")
    }

    func testUpdateOriginalsTogglesAndPersists() {
        launch("settings")
        let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Update Original Photos")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        let before = toggle.value as? String
        addTeardownBlock { [app] in
            guard let app else { return }
            app.launchArguments = ["-LumaScreenshotMode", "-LumaScreenshotScene", "settings"]
            app.launch()
            let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Update Original Photos")).firstMatch
            if toggle.waitForExistence(timeout: 10), (toggle.value as? String) != before {
                toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
            }
            app.terminate()
        }

        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        let flipped = NSPredicate(format: "value != %@", before ?? "")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: flipped, object: toggle)],
                                        timeout: 5), .completed, "the switch flips")
        let after = toggle.value as? String

        app.terminate()
        launch("settings")
        let relaunched = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Update Original Photos")).firstMatch
        XCTAssertTrue(relaunched.waitForExistence(timeout: 15))
        XCTAssertEqual(relaunched.value as? String, after, "the choice survives a relaunch")
    }
}
