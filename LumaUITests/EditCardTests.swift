//
//  EditCardTests.swift
//  LumaUITests
//
//  One developed card and everything it offers: intensity, the actions
//  menu (copy, save, export, remove) and the way into the editor and back.
//  Every test opens on the UI-test board: three finished cards whose photos
//  are on disk, so nothing reaches the Photos library.
//

import XCTest

final class EditCardTests: LumaUITestCase {

    private var adjustButtons: XCUIElementQuery { elements("editCardAdjust") }

    private func openBoard(extra: [String] = []) {
        launch(board: true, extra: extra)
        require(element("stageSubtitle"), "the board")
        // The toolbar counts the cards; a tall iPad card means the list only
        // builds the rows on screen, so the rows themselves are not counted.
        waitForLabel(element("stageSubtitle"), "3 photos ready", "three finished cards")
        require(adjustButtons.firstMatch, "a finished card offers Adjust")
    }

    private func openMoreMenu(card index: Int = 0) {
        let more = elements("editCardMore").element(boundBy: index)
        require(more, "card \(index)'s More actions menu")
        more.hit()
    }

    func testIntensityRedevelopsTheCard() {
        openBoard()
        let value = elements("editCardIntensityValue").firstMatch
        XCTAssertEqual(value.text, "70%", "cards open at the default intensity")
        let slider = elements("editCardIntensitySlider").firstMatch
        require(slider, "the card's intensity slider")
        slider.adjust(toNormalizedSliderPosition: 0.25)
        // The slider steps by ten; where the thumb lands is the slider's
        // business, that the card follows it is the card's.
        waitUntil(slider, "value != %@", ["70%"], message: "the slider moves")
        let chosen = (slider.sliderText(percent: true)) ?? ""
        waitForLabel(elements("editCardIntensityValue").firstMatch, chosen, "the card shows the new intensity")
        waitForLabel(element("stageSubtitle"), "3 photos ready", "and is finished again")
        // Reopening the editor shows the same intensity, and the recipe
        // underneath was not re-solved.
        elements("editCardAdjust").firstMatch.hit()
        waitForLabel(require(element("editorIntensityValue"), "the editor's intensity"), chosen)
        XCTAssertEqual(element("slider-exposure").sliderText(), "20", "the card's own recipe, not a new match")
        tap("editorCancel")
    }

    func testExportNamesWhatTheFormatsCannotCarry() {
        openBoard()
        // The second card carries a mask.
        openMoreMenu(card: 1)
        tap("editCardExport", "Export Adjustments in the menu")
        require(text(containing: "can't carry masks"), "the export sheet says the mask is left behind")
        XCTAssertTrue(app.buttons["Adobe Lightroom (XMP)"].exists)
        XCTAssertTrue(app.buttons["3D LUT (.cube)"].exists)
        XCTAssertTrue(app.buttons["JSON Parameters"].exists)
        dismissActionSheet()
        waitForAbsence(app.buttons["JSON Parameters"], "the sheet closes")

        openMoreMenu(card: 0)
        tap("editCardExport")
        require(staticText("Choose export format:"), "a plain recipe exports without caveats")
        dismissActionSheet()
        waitForAbsence(app.buttons["JSON Parameters"], "the sheet closes")
    }

    /// Copy and a successful Save change nothing on the board; Remove takes
    /// the card off it.
    func testTheCardMenuCopiesSavesAndRemoves() {
        openBoard()
        openMoreMenu()
        tap("editCardCopy", "Copy Photo in the menu")
        waitForAbsence(element("editCardCopy"), "the menu closes")
        XCTAssertEqual(element("stageSubtitle").text, "3 photos ready", "the board is as it was")

        openMoreMenu()
        tap("editCardSave", "Save to Photos in the menu")
        waitForAbsence(element("editCardSave"), "the menu closes")
        XCTAssertFalse(staticText("Couldn't Save").waitForExistence(timeout: 2), "no failure alert")
        XCTAssertEqual(element("stageSubtitle").text, "3 photos ready")

        openMoreMenu()
        tap("editCardRemove", "Remove in the menu")
        waitForLabel(element("stageSubtitle"), "2 photos ready", "one card fewer")
    }

    func testAFailedSaveIsReportedOnTheCard() {
        openBoard(extra: ["-LumaUITestSaveFails"])
        openMoreMenu()
        tap("editCardSave", "Save to Photos in the menu")
        require(staticText("Couldn't Save"), "the card says the save failed")
        XCTAssertTrue(text(containing: "UI test").exists, "and why")
        dismissAlert()
        XCTAssertEqual(element("stageSubtitle").text, "3 photos ready", "the card stays on the board")
    }

    func testAdjustOpensTheEditorOnTheCardsStyle() {
        openBoard()
        let style = elements("editCardStyleName").firstMatch.text
        XCTAssertEqual(style, "Golden Hour")
        adjustButtons.firstMatch.hit()
        require(element("editorDone"), "Adjust opens the editor")
        XCTAssertTrue(app.navigationBars[style].exists, "titled with the card's style")
        let exposure = require(element("slider-exposure"), "the Light section")
        XCTAssertEqual(exposure.sliderText(), "20", "on the card's own recipe")

        // Cancel leaves the card alone.
        tap("editorCancel")
        waitForAbsence(element("editorDone"), "Cancel closes the editor")
        XCTAssertEqual(element("stageSubtitle").text, "3 photos ready")

        // Done keeps a change: reset Exposure and save it.
        adjustButtons.firstMatch.hit()
        require(element("slider-exposure"), "the editor again")
        element("slider-exposure").coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).doubleHit()
        waitForValue(element("slider-exposure"), "0", "double tap resets Exposure")
        tap("editorDone")
        waitForAbsence(element("editorDone"), "Done closes the editor")
        waitForLabel(element("stageSubtitle"), "3 photos ready", "the card re-renders from the new recipe")

        adjustButtons.firstMatch.hit()
        require(element("slider-exposure"), "the editor a third time")
        waitForValue(element("slider-exposure"), "0", "the card kept the edit")
        tap("editorCancel")
    }
}
