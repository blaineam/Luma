//
//  LumaUITests.swift
//  LumaUITests
//
//  UI Tests for Luma photo editing app
//

import XCTest

final class LumaUITests: XCTestCase {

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
        // These launch the real, non-screenshot path. (They used to pass
        // "UI-Testing", which the app has never read.) Scene-driven flows
        // live in ScreenshotSceneUITests.
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: - App Launch Tests

    func testAppLaunches() {
        app.launch()

        XCTAssertTrue(app.state == .runningForeground)
    }

    func testAppShowsMainInterface() {
        app.launch()

        // Wait for the app to fully load
        let exists = app.wait(for: .runningForeground, timeout: 5)
        XCTAssertTrue(exists)
    }

    // MARK: - Welcome View Tests

    func testWelcomeViewIsDisplayed() {
        app.launch()

        XCTAssertTrue(app.staticTexts["A photographer's toolkit"].waitForExistence(timeout: 15),
                      "a launch with nothing in progress lands on the welcome screen")
        XCTAssertTrue(app.buttons["Add Photos"].exists, "with its primary action")
    }

    // MARK: - Styles Entry Tests

    // Styles is no longer a toolbar button of its own: the redesign moved it
    // into the workflow menu, labelled "Add Styles" before a library exists
    // and "My Styles" after. These open the menu and look there.

    private func openWorkflowMenu() -> Bool {
        let menu = app.buttons["workflowMenu"]
        guard menu.waitForExistence(timeout: 5) else { return false }
        menu.tap()
        return true
    }

    private var stylesItem: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Styles")).firstMatch
    }

    func testStylesButtonExists() {
        app.launch()

        XCTAssertTrue(openWorkflowMenu(), "Workflow menu should exist")
        XCTAssertTrue(stylesItem.waitForExistence(timeout: 5), "Styles item should exist")
    }

    func testStylesButtonIsTappable() {
        app.launch()

        guard openWorkflowMenu(), stylesItem.waitForExistence(timeout: 5) else {
            XCTFail("Styles item not found")
            return
        }

        XCTAssertTrue(stylesItem.isHittable, "Styles item should be tappable")
    }

    func testTappingStylesButtonShowsResponse() {
        app.launch()

        guard openWorkflowMenu(), stylesItem.waitForExistence(timeout: 5) else {
            XCTFail("Styles item not found")
            return
        }

        stylesItem.tap()

        // With no library yet this asks for photos: either the Photos
        // permission prompt (SpringBoard) or, once access is settled, a
        // picker or the Styles screen with a Cancel/Done to leave it.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let responded = NSPredicate { _, _ in
            springboard.alerts.firstMatch.exists
                || self.app.buttons["Cancel"].exists
                || self.app.buttons["Done"].exists
                || self.app.alerts.firstMatch.exists
        }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: responded, object: nil)],
                                        timeout: 10), .completed,
                       "tapping Styles opens something to choose styles with")
    }

    // MARK: - Navigation Tests

    func testTheWorkflowMenuOffersEveryStage() {
        app.launch()

        XCTAssertTrue(openWorkflowMenu(), "Workflow menu should exist")
        XCTAssertTrue(stylesItem.waitForExistence(timeout: 5), "styles")
        XCTAssertTrue(app.buttons["Cull a Shoot"].exists, "culling")
    }

    // MARK: - Configuration Tests

    /// Settings only makes sense once there is a style
    /// library; the menu must agree with itself about whether there is one.
    func testSettingsAppearOnlyWithAStyleLibrary() {
        app.launch()

        XCTAssertTrue(openWorkflowMenu())
        XCTAssertTrue(stylesItem.waitForExistence(timeout: 5))
        let hasLibrary = stylesItem.label.hasPrefix("My")
        XCTAssertEqual(app.buttons["Settings"].exists, hasLibrary,
                       "Settings is offered exactly when there are styles (\(stylesItem.label))")
    }

    // MARK: - Accessibility Tests

    func testMainButtonsAreAccessible() {
        app.launch()

        let menu = app.buttons["workflowMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertEqual(menu.label, "Luma menu", "an icon-only button needs a spoken name")
        XCTAssertTrue(menu.isEnabled)
        XCTAssertTrue(menu.isHittable)
    }

    // MARK: - Screenshot Tests

    func testTakeAppLaunchScreenshot() {
        app.launch()

        XCTAssertTrue(app.buttons["workflowMenu"].waitForExistence(timeout: 15), "the UI has come up")

        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "App Launch"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - State Persistence Tests

    // There is no Home button to press on the Mac, and XCUIDevice.press does
    // not exist there — which stopped the whole test bundle compiling for
    // Mac Catalyst.
    #if !targetEnvironment(macCatalyst)
    func testAppPreservesStateAfterBackgrounding() {
        app.launch()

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
    }
    #endif
}
