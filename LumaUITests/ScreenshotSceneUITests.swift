//
//  ScreenshotSceneUITests.swift
//  LumaUITests
//
//  Real UI flows, driven through the app's deterministic launch mode.
//
//  `-LumaScreenshotMode -LumaScreenshotScene <scene>` lands the app on a
//  given screen with bundled sample photos and never touches the Photos
//  library, so there is no permission prompt and nothing depends on what is
//  in the simulator's library. The scenes run the shipping views — the real
//  editor on a real recipe, the real culling analysis on a generated burst —
//  so these exercise the same code a person does.
//

import XCTest

final class ScreenshotSceneUITests: XCTestCase {

    private var app: XCUIApplication!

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

    /// Fails with the accessibility tree attached, so a missing element can
    /// be diagnosed from the result bundle rather than re-run.
    private func require(_ element: XCUIElement, timeout: TimeInterval = 15,
                         _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        if !element.waitForExistence(timeout: timeout) {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "Accessibility tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(message, file: file, line: line)
        }
    }

    private func waitFor(_ element: XCUIElement, toBeEnabled enabled: Bool, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "isEnabled == %@", NSNumber(value: enabled))
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    // MARK: - Welcome

    func testTheWelcomeWallShowsFinishedSampleWork() {
        launch("welcome")
        require(app.buttons["Add Photos"], "the welcome screen's primary action")
        let cards = app.descendants(matching: .any).matching(identifier: "welcomeWallCard")
        require(cards.firstMatch, "the wall of previous work")
        XCTAssertGreaterThanOrEqual(cards.count, 6, "the wall is padded to at least six finished cards")
        XCTAssertTrue(app.buttons["Reopen a Previous Edit"].exists,
                      "with previous work on the wall, reopening it is offered")
    }

    // MARK: - Editor: Adjust

    private var undo: XCUIElement { app.buttons["Undo"] }

    private var exposure: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Exposure")).firstMatch
    }

    /// The adjust scene opens on a worked develop (Exposure well above
    /// zero). Double-tapping a slider resets it — the gesture editors share —
    /// and that reset is one undo step.
    func testResettingASliderIsUndoable() {
        launch("adjust")
        require(exposure, "the Exposure slider in the Light section")
        require(undo, "the Undo button")
        XCTAssertFalse(undo.isEnabled, "nothing to undo on open")

        let before = exposure.value as? String
        XCTAssertNotEqual(before, "0", "the scene's develop has moved Exposure")
        // On the label row: the slider track itself takes the touches.
        exposure.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).doubleTap()

        let reset = NSPredicate(format: "value == %@", "0")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: reset, object: exposure)],
                                        timeout: 10), .completed, "a double tap resets the slider to zero")
        XCTAssertTrue(waitFor(undo, toBeEnabled: true), "the reset records an undo step")

        undo.tap()
        let restored = NSPredicate(format: "value == %@", before ?? "")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: restored, object: exposure)],
                                        timeout: 10), .completed, "Undo restores the original value")
        XCTAssertTrue(waitFor(undo, toBeEnabled: false), "and there is nothing left to undo")
        XCTAssertTrue(app.buttons["Redo"].isEnabled, "while Redo can put the reset back")
    }

    // MARK: - Editor: Crop

    func testChoosingAnAspectPresetChangesTheFraming() {
        launch("crop")
        let square = app.buttons["Square"]
        require(square, "the aspect presets in the Crop section")
        require(undo, "the Undo button")
        XCTAssertFalse(undo.isEnabled)

        square.tap()
        XCTAssertTrue(waitFor(undo, toBeEnabled: true), "choosing Square reframes the photo")

        // Back to the scene's own framing.
        undo.tap()
        XCTAssertTrue(waitFor(undo, toBeEnabled: false))
        XCTAssertTrue(app.buttons["Reset Framing"].exists)
    }

    // MARK: - Editor: Masks

    func testAddingALinearGradientAddsAMask() {
        launch("masks")
        // The scene's recipe carries two masks.
        require(app.staticTexts["Sky"], "the scene's Sky mask")
        require(app.staticTexts["Rock Face"], "the scene's Rock Face mask")
        let gradientsBefore = app.staticTexts.matching(NSPredicate(format: "label == %@", "Linear Gradient")).count

        let add = app.buttons["Add Mask"]
        require(add, "the Add Mask menu")
        add.tap()
        let linear = app.buttons["Linear Gradient"]
        require(linear, "Linear Gradient in the Add Mask menu")
        linear.tap()

        let gradients = app.staticTexts.matching(NSPredicate(format: "label == %@", "Linear Gradient"))
        let added = NSPredicate(format: "count > %d", gradientsBefore)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: added, object: gradients)],
                                        timeout: 10), .completed, "a new mask row appears")
        XCTAssertTrue(app.staticTexts["Sky"].exists, "the existing masks stay")
        XCTAssertTrue(undo.isEnabled, "adding a mask is undoable")
    }

    // MARK: - Culling

    func testCullingGroupsABurstAndSuggestsAKeeper() {
        launch("culling")
        let keeper = app.descendants(matching: .any).matching(identifier: "cullKeeper").firstMatch
        require(keeper, timeout: 60, "a suggested keeper in the analysed burst")
        let groups = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "similar photos"))
        XCTAssertGreaterThan(groups.count, 0, "the burst is grouped")
        let candidates = app.descendants(matching: .any).matching(identifier: "cullCandidate")
        XCTAssertGreaterThan(candidates.count, 0, "with the other frames offered alongside the keeper")
        XCTAssertTrue(app.buttons["Apply"].exists, "and the result can be filed")
    }

    // MARK: - Settings

    private var intensityValue: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "%")).firstMatch
    }

    func testTheDefaultIntensityPersistsAcrossLaunches() {
        launch("settings")
        let slider = app.sliders.firstMatch
        require(slider, "the Default Intensity slider")
        require(intensityValue, "the intensity readout")
        let original = slider.normalizedSliderPosition
        addTeardownBlock { [app] in
            // Put the simulator's setting back the way it was.
            guard let app else { return }
            app.launchArguments = ["-LumaScreenshotMode", "-LumaScreenshotScene", "settings"]
            app.launch()
            let slider = app.sliders.firstMatch
            if slider.waitForExistence(timeout: 10) { slider.adjust(toNormalizedSliderPosition: original) }
            app.terminate()
        }

        let target: CGFloat = original > 0.5 ? 0.1 : 0.9
        slider.adjust(toNormalizedSliderPosition: target)
        let chosen = intensityValue.label
        XCTAssertNotEqual(chosen, "", "a value is shown")

        app.terminate()
        launch("settings")
        require(app.sliders.firstMatch, "the slider after relaunch")
        XCTAssertEqual(intensityValue.label, chosen, "the chosen default intensity survives a relaunch")
        XCTAssertEqual(app.sliders.firstMatch.normalizedSliderPosition, target, accuracy: 0.11)
    }

    // MARK: - Guide

    func testTheGuideWalksThroughTheWorkflowInOrder() {
        launch("guide")
        let first = app.staticTexts["Build a shelf of styles"]
        require(first, "the guide's first step")
        let cull = app.staticTexts["Cull the shoot"]
        let develop = app.staticTexts["Develop"]
        require(cull, "the culling step")
        require(develop, "the develop step")
        XCTAssertLessThan(first.frame.minY, cull.frame.minY, "styles come before culling")
        XCTAssertLessThan(cull.frame.minY, develop.frame.minY, "and culling before developing")
    }
}
