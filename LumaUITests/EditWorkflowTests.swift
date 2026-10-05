//
//  EditWorkflowTests.swift
//  LumaUITests
//
//  The develop-and-refine workflow: the card list, its progress line, and
//  the editor's sections and intensity. Driven through the deterministic
//  screenshot launch mode (bundled samples, no Photos library), so every
//  assertion is unconditional — the previous version guarded each one with
//  "if it exists" and so passed whether or not the feature worked.
//

import XCTest

final class EditWorkflowTests: XCTestCase {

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

    private func attachTree() {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "Accessibility tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    private func waitForEnabled(_ element: XCUIElement, _ enabled: Bool, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "isEnabled == %@", NSNumber(value: enabled))
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
                                timeout: timeout) == .completed
    }

    // MARK: - Card list

    /// The editor scene loads the sample batch: finished cards and ones
    /// still developing, and the toolbar says how far along it is.
    func testTheCardListShowsDevelopingProgress() {
        launch("editor")
        let progress = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Developing")).firstMatch
        guard progress.waitForExistence(timeout: 15) else {
            attachTree()
            return XCTFail("the toolbar's progress line")
        }
        // "Developing 12 of 18": some developed, not all.
        let numbers = progress.label.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        XCTAssertEqual(numbers.count, 2, "reads 'Developing n of m' (got '\(progress.label)')")
        if numbers.count == 2 {
            XCTAssertGreaterThan(numbers[0], 0)
            XCTAssertLessThan(numbers[0], numbers[1])
        }
        XCTAssertGreaterThan(app.cells.count, 0, "the cards are listed")
    }

    // MARK: - Editor sections

    func testSwitchingSectionsShowsThatSectionsSliders() {
        launch("adjust")
        let exposure = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Exposure")).firstMatch
        guard exposure.waitForExistence(timeout: 15) else {
            attachTree()
            return XCTFail("the Light section's Exposure slider")
        }
        let detail = app.buttons["Detail"]
        guard detail.waitForExistence(timeout: 5) else {
            attachTree()
            return XCTFail("the Detail section button")
        }
        detail.tap()
        let sharpness = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Sharpness")).firstMatch
        XCTAssertTrue(sharpness.waitForExistence(timeout: 5), "Detail shows Sharpness")
        XCTAssertFalse(exposure.exists, "and no longer the Light sliders")
    }

    // MARK: - Reset

    func testResetAllIsUndoable() {
        launch("adjust")
        let reset = app.buttons["Reset all adjustments"]
        let undo = app.buttons["Undo"]
        guard reset.waitForExistence(timeout: 15) else {
            attachTree()
            return XCTFail("the Reset button")
        }
        XCTAssertTrue(reset.isEnabled, "the scene opens on a worked edit")
        reset.tap()
        XCTAssertTrue(waitForEnabled(reset, false), "after a reset there is nothing left to reset")
        XCTAssertTrue(undo.isEnabled, "and the reset can be undone")
        undo.tap()
        XCTAssertTrue(waitForEnabled(reset, true), "undo brings the edit back")
    }
}
