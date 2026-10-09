//
//  DevelopFlowTests.swift
//  LumaUITests
//
//  The develop flow end to end: pick photos, watch them match and develop
//  against the seeded styles (the real processing loop, matcher, solver and
//  renderer), then save them all.
//

import XCTest

final class DevelopFlowTests: LumaUITestCase {

    private var cards: XCUIElementQuery { elements("editCardAdjust") }

    /// Picks two photos and waits for both to develop.
    private func developTwo() {
        tap("welcomeAddPhotos")
        require(element("uitestPickerChoose"), "with styles, Add Photos asks for the photos to develop")
        pick(2)
        let stage = require(element("stageSubtitle"), "the toolbar's progress line")
        waitForLabel(stage, "2 photos ready", timeout: 90, "both photos match a style and develop")
        waitForCount(cards, 2, "each card offers Adjust once developed")
        XCTAssertGreaterThanOrEqual(elements("editCardStyleName").count, 2, "and names the style it matched")
        let names = elements("editCardStyleName").allElementsBoundByIndex.map(\.label)
        for name in names {
            XCTAssertTrue(["Golden Hour", "Blue Dusk", "Forest Shade"].contains(name),
                          "matched against a seeded style (got \(name))")
        }
    }

    func testPickedPhotosDevelopAndSave() {
        launch(styles: true)
        XCTAssertFalse(element("primarySave").exists, "nothing to save yet")
        developTwo()
        let save = require(element("primarySave"), "Save once everything is developed")
        XCTAssertEqual(save.label, "Save")
        save.tap()
        require(text(containing: "saved to your Photos Library in the Luma Edits Album"), "the success message")
        dismissAlert()
        require(element("welcomeAddPhotos"), "the board is cleared back to the welcome screen")
        XCTAssertFalse(element("stageSubtitle").exists)
    }

    func testAFailedSaveSaysHowManyFailedAndWhy() {
        launch(styles: true, extra: ["-LumaUITestSaveFails"])
        developTwo()
        tap("primarySave")
        require(text(containing: "2 / 2 of your style edits were unable to be saved"), "the failure count")
        XCTAssertTrue(text(containing: "UI test").exists, "with the first reason given")
        dismissAlert()
    }

    func testAddingMorePhotosToTheBoard() {
        launch(styles: true)
        developTwo()
        // The board's own + adds to it rather than replacing it.
        let save = element("primarySave")
        XCTAssertTrue(save.exists)
        chooseFromWorkflowMenu("menuAddPhotos")
        require(element("uitestPickerChoose"), "the picker again")
        pick(1)
        waitForLabel(element("stageSubtitle"), "3 photos ready", timeout: 90, "the third photo joins the two")
    }
}
