//
//  LumaUITests.swift
//  LumaUITests
//
//  The ordinary (non-scene) launch, in UI-test mode: an empty scratch
//  library, so the welcome screen and the "Add Styles" stage are what a
//  first launch shows. Scene-driven flows live in ScreenshotSceneUITests.
//
//  These were eleven one-assertion launches; they are folded into a few
//  flows (one launch each) with every original assertion kept, because each
//  launch costs seconds and the suite has a time budget.
//

import XCTest

final class LumaUITests: LumaUITestCase {

    private func openWorkflowMenu() -> Bool {
        let menu = app.buttons["workflowMenu"]
        guard menu.waitForExistence(timeout: 5) else { return false }
        menu.tap()
        return true
    }

    private var stylesItem: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Styles")).firstMatch
    }

    /// Launch, the main interface, the welcome screen, the accessible menu
    /// button, and a launch screenshot.
    func testTheAppLaunchesOntoTheWelcomeScreen() {
        launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.state == .runningForeground)

        XCTAssertTrue(app.staticTexts["A photographer's toolkit"].waitForExistence(timeout: 15),
                      "a launch with nothing in progress lands on the welcome screen")
        XCTAssertTrue(app.buttons["Add Photos"].exists, "with its primary action")

        let menu = app.buttons["workflowMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "the UI has come up")
        XCTAssertEqual(menu.label, "Luma menu", "an icon-only button needs a spoken name")
        XCTAssertTrue(menu.isEnabled)
        XCTAssertTrue(menu.isHittable)

        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "App Launch"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // Styles is no longer a toolbar button of its own: the redesign moved it
    // into the workflow menu, labelled "Add Styles" before a library exists
    // and "My Styles" after.

    /// Every stage is in the menu; Settings is offered exactly when there is
    /// a style library; and choosing Styles responds.
    func testTheWorkflowMenuOffersEveryStage() {
        launch()

        XCTAssertTrue(openWorkflowMenu(), "Workflow menu should exist")
        XCTAssertTrue(stylesItem.waitForExistence(timeout: 5), "Styles item should exist")
        XCTAssertTrue(stylesItem.isHittable, "Styles item should be tappable")
        XCTAssertTrue(app.buttons["Cull a Shoot"].exists, "culling")
        let hasLibrary = stylesItem.label.hasPrefix("My")
        XCTAssertFalse(hasLibrary, "a fresh launch has no library")
        XCTAssertEqual(app.buttons["Settings"].exists, hasLibrary,
                       "Settings is offered exactly when there are styles (\(stylesItem.label))")

        stylesItem.tap()

        // With no library yet this asks for photos: the picker, with a
        // Cancel to leave it.
        let responded = NSPredicate { _, _ in
            self.app.buttons["Cancel"].exists || self.app.buttons["Done"].exists
                || self.app.alerts.firstMatch.exists
        }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: responded, object: nil)],
                                        timeout: 10), .completed,
                       "tapping Styles opens something to choose styles with")
        XCTAssertTrue(element("uitestPickerChoose").exists, "the style picker")
    }

    // There is no Home button to press on the Mac, and XCUIDevice.press does
    // not exist there — which stopped the whole test bundle compiling for
    // Mac Catalyst.
    #if !targetEnvironment(macCatalyst)
    func testAppPreservesStateAfterBackgrounding() {
        launch()

        // Background the app
        XCUIDevice.shared.press(.home)

        // Bring it back
        app.activate()

        // Should return to the foreground. activate() returns before the
        // transition completes, so wait for the state instead of asserting
        // it immediately (the immediate read raced and flaked).
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 10),
            "App should return to the foreground after activation (state: \(app.state.rawValue))"
        )
        XCTAssertTrue(element("welcomeAddPhotos").waitForExistence(timeout: 5), "on the same screen")
    }
    #endif
}
