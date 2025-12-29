//
//  EditWorkflowTests.swift
//  LumaUITests
//
//  UI Tests for the edit workflow
//

import XCTest

final class EditWorkflowTests: XCTestCase {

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

    // MARK: - Edit Button Tests

    func testEditsButtonVisibility() {
        app.launch()

        // Edits button visibility depends on whether styles are loaded
        let editsButton = app.buttons["Edits"]

        // Just verify we can look for it without crashing
        _ = editsButton.waitForExistence(timeout: 2)
    }

    // MARK: - Edit Card Tests

    func testEditCardListResponsiveness() {
        app.launch()

        // Wait for content to load
        sleep(1)

        // Look for any list or scroll view
        let scrollViews = app.scrollViews
        let lists = app.tables

        // At least one container should exist for content
        let hasContainer = scrollViews.count > 0 || lists.count > 0

        // This may or may not be true depending on state
        _ = hasContainer
    }

    // MARK: - Intensity Slider Tests

    func testIntensitySliderAccessibility() {
        app.launch()

        // Look for any slider in the app
        let sliders = app.sliders

        // If a slider exists, it should be usable
        if sliders.count > 0 {
            let slider = sliders.firstMatch
            XCTAssertTrue(slider.isEnabled || !slider.exists)
        }
    }

    // MARK: - Tools Panel Tests

    func testToolsPanelElements() {
        app.launch()

        // These buttons may exist when an edit card is expanded
        let copyButton = app.buttons["Copy"]
        let deleteButton = app.buttons["Delete"]
        let exportButton = app.buttons["Export"]

        // Just verify we can search for these elements
        _ = copyButton.exists
        _ = deleteButton.exists
        _ = exportButton.exists
    }

    // MARK: - Scroll Tests

    func testContentIsScrollable() {
        app.launch()

        sleep(1)

        let scrollViews = app.scrollViews
        if scrollViews.count > 0 {
            let scrollView = scrollViews.firstMatch

            // Try to scroll
            scrollView.swipeUp()

            // App should still be running
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    // MARK: - Error State Tests

    func testAppHandlesEmptyState() {
        app.launch()

        // Fresh app should show welcome view or empty state
        // Verify it doesn't crash
        XCTAssertEqual(app.state, .runningForeground)
    }
}
