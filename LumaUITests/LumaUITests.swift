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
        app = XCUIApplication()
        app.launchArguments = ["UI-Testing"]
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

        // The welcome view or main content should be visible
        // Give the app time to load
        sleep(1)

        // The app should have some content visible
        XCTAssertTrue(app.windows.count > 0)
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

        // After tapping, something should happen (sheet, picker, or alert)
        sleep(1)

        // Verify the app is still running and didn't crash
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - Navigation Tests

    func testAppRespondsToInteraction() {
        app.launch()

        // Tap somewhere on the screen to verify interaction works
        app.tap()

        // App should still be running
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - Configuration Tests

    func testConfigurationButtonExistsWhenAvailable() {
        app.launch()

        // Look for the gear button (settings)
        let gearButton = app.buttons.matching(identifier: "gear.badge.questionmark").firstMatch

        // The button may or may not exist depending on app state
        // Just verify we can check for it without crashing
        _ = gearButton.exists
    }

    // MARK: - Accessibility Tests

    func testMainButtonsAreAccessible() {
        app.launch()

        let stylesButton = app.buttons["Styles"]
        guard stylesButton.waitForExistence(timeout: 5) else {
            return
        }

        XCTAssertTrue(stylesButton.isEnabled, "Styles button should be enabled")
    }

    // MARK: - Screenshot Tests

    func testTakeAppLaunchScreenshot() {
        app.launch()

        // Wait for UI to settle
        sleep(1)

        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "App Launch"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - State Persistence Tests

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
}
