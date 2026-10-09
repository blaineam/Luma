//
//  CullingFlowTests.swift
//  LumaUITests
//
//  Culling: the analysed burst, where the results go, filing them, the
//  full-size reviewer, and taking the picks into the editor. The burst is
//  the app's own sample (the same analyzer and grouping as a real one), and
//  filing goes to a stand-in library rather than Photos.
//

import XCTest

final class CullingFlowTests: LumaUITestCase {

    private func waitForAnalysis() {
        require(elements("cullKeeper").firstMatch, timeout: 90, "a suggested keeper in the analysed burst")
        require(app.staticTexts["2 sets to review"], "two sets, one per subject")
    }

    private func openOptions() {
        require(app.staticTexts["Where results go"], "the where-results-go group").tap()
        require(element("cullOption-tagKeepers"), "the options are shown")
    }

    private func flip(_ identifier: String) {
        let toggle = require(element(identifier), identifier)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
    }

    func testWhereResultsGoIsRememberedAcrossLaunches() {
        launch(scene: "culling")
        waitForAnalysis()
        let summary = require(element("cullOptionsSummary"), "the where-results-go summary")
        XCTAssertFalse(summary.label.contains("favourited"), "favouriting is off by default (\(summary.label))")
        openOptions()
        flip("cullOption-favouriteKeepers")
        waitUntil(summary, "label CONTAINS %@", ["picks are favourited"], message: "the summary follows the switch")
        // Saved on Apply.
        tap("cullApply")
        require(app.staticTexts["Culled"], "the Culled alert")
        XCTAssertTrue(text(containing: "picks are in").exists, "says where the picks went")
        XCTAssertTrue(text(containing: "were also favourited").exists, "and that they were favourited")
        XCTAssertTrue(text(containing: "Nothing was deleted.").exists, "and that nothing was deleted")
        dismissAlert()

        relaunch(scene: "culling")
        waitForAnalysis()
        waitUntil(element("cullOptionsSummary"), "label CONTAINS %@", ["picks are favourited"],
                  message: "the choice survives a relaunch")
    }

    func testTurningEverythingOffDisablesApply() {
        launch(scene: "culling")
        waitForAnalysis()
        openOptions()
        flip("cullOption-tagKeepers")
        flip("cullOption-tagRejects")
        waitUntil(element("cullOptionsSummary"), "label CONTAINS %@", ["Nothing will be changed"],
                  message: "with every option off, nothing changes")
        waitForEnabled(element("cullApply"), false, "and Apply has nothing to do")
        flip("cullOption-separateAlbumPerSession")
        flip("cullOption-tagRejects")
        waitForEnabled(element("cullApply"), true)
    }

    func testTheReviewerMovesThePick() {
        launch(scene: "culling")
        waitForAnalysis()
        elements("cullReview").firstMatch.tap()
        let keep = require(element("cullReviewKeep"), "the reviewer's Keep button")
        XCTAssertEqual(keep.label, "Kept", "it opens on the current keeper")
        XCTAssertFalse(keep.isEnabled)
        require(app.staticTexts["Luma's pick"], "labelled as Luma's pick")
        XCTAssertTrue(text(containing: "Compared with the other").exists, "with what was measured")

        // Another frame, then keep it.
        app.swipeLeft()
        waitForLabel(keep, "Keep This One", "a different frame is not the keeper")
        keep.tap()
        waitForLabel(keep, "Kept", "now it is")
        require(app.staticTexts["Your pick"], "and marked as your own pick")

        tap("cullReviewDetail")
        waitForAbsence(text(containing: "Compared with the other"), "the measurements can be hidden")
        tap("cullReviewDone")
        waitForAbsence(element("cullReviewKeep"), "Done closes the reviewer")
        require(elements("cullKeeper").firstMatch, "back on the sets")
    }

    func testCullingFromThePickerAndEditingThePicks() {
        launch(styles: true)
        chooseFromWorkflowMenu("menuCull")
        require(element("uitestPickerChoose"), "the photos to cull")
        pick(3)
        waitForAnalysis()
        tap("cullMore", "the cull's menu")
        tap("cullEditPicks", "Edit the Picks")
        let stage = require(element("stageSubtitle"), "the picks land on the board")
        waitForLabel(stage, "2 photos ready", timeout: 90, "one pick per set, developed")
        XCTAssertEqual(elements("editCardAdjust").count, 2)
    }

    func testEditingOneFrameFromTheReviewer() {
        launch(styles: true)
        chooseFromWorkflowMenu("menuCull")
        pick(2)
        waitForAnalysis()
        elements("cullReview").firstMatch.tap()
        tap("cullReviewEdit", "the reviewer's Edit button")
        waitForLabel(require(element("stageSubtitle"), "the frame lands on the board"),
                     "1 photo ready", timeout: 90, "and develops")
    }

    func testClosingTheCullReturnsToTheWelcomeScreen() {
        launch(styles: true)
        chooseFromWorkflowMenu("menuCull")
        pick(1)
        waitForAnalysis()
        tap("cullClose")
        waitForAbsence(element("cullClose"), "Close dismisses the cull")
        require(element("welcomeAddPhotos"), "back where it started")
    }
}
