//
//  LibraryFlowTests.swift
//  LumaUITests
//
//  The style library (My Styles), Settings reached the way a person reaches
//  it, reopening previous edits, and the Siri fallback that opens the
//  picker with a style already chosen.
//

import XCTest

final class LibraryFlowTests: LumaUITestCase {

    // MARK: - My Styles

    private func openMyStyles() {
        chooseFromWorkflowMenu("menuStyles")
        require(element("stylesDone"), "My Styles")
    }

    func testMyStylesListsTheLibraryAlphabetically() {
        launch(styles: true)
        openMyStyles()
        waitForLabel(element("stylesCount"), "3 styles")
        let titles = elements("styleTitle").allElementsBoundByIndex.map(\.text)
        XCTAssertEqual(titles, ["Blue Dusk", "Forest Shade", "Golden Hour"])
        tap("stylesDone")
        waitForAbsence(element("stylesDone"), "Done closes My Styles")
    }

    func testRenamingAStyleSticks() {
        launch(styles: true)
        openMyStyles()
        let rename = elements("styleRename").element(boundBy: 0)
        XCTAssertEqual(rename.text, "Rename Blue Dusk")
        rename.tap()
        require(staticText("Rename Style"), "the rename alert")
        typeIntoAlertField("Harbour Night")
        commitAlert("Save")
        require(staticText("Harbour Night"), "the new name shows at once")
        tap("stylesDone")

        openMyStyles()
        require(staticText("Harbour Night"), "and is still there when My Styles reopens")
        XCTAssertFalse(staticText("Blue Dusk").exists)
    }

    private func delete(_ title: String) {
        let row = app.staticTexts[title]
        require(row, "\(title) in the list")
        #if targetEnvironment(macCatalyst)
        openContextMenu(on: row, item: "styleDelete").tap()
        #else
        row.swipeLeft()
        require(app.buttons["Delete"], "the swipe's Delete").tap()
        #endif
        waitForAbsence(app.staticTexts[title], "\(title) is deleted")
    }

    func testDeletingEveryStyleLeavesTheEmptyState() {
        launch(styles: true)
        openMyStyles()
        delete("Forest Shade")
        waitForLabel(element("stylesCount"), "2 styles")
        delete("Blue Dusk")
        waitForLabel(element("stylesCount"), "1 style")
        delete("Golden Hour")
        require(staticText("No Styles Yet"), "the empty state")
        tap("stylesPickPhotos")
        require(element("uitestPickerChoose"), "Pick Photos opens the picker")
        tap("uitestPickerCancel")
        waitForAbsence(element("uitestPickerChoose"), "Cancel closes it")

        // The library is empty again, and the menu says so.
        tap("workflowMenu")
        waitForLabel(element("menuStyles"), "Add Styles")
    }

    func testRegeneratingANameKeepsATitle() {
        launch(styles: true)
        openMyStyles()
        let row = staticText("Golden Hour")
        require(row, "Golden Hour")
        openContextMenu(on: row, item: "styleRegenerate").tap()
        // Vision names it on the Mac; the Simulator has no classifier, and
        // the old name stays. Either way the row keeps a title.
        waitForCount(elements("styleTitle"), 3, "every style still has a title")
        for title in elements("styleTitle").allElementsBoundByIndex.map(\.text) {
            XCTAssertFalse(title.isEmpty)
        }
    }

    func testReplacingStylesFromMyStyles() {
        launch(styles: true)
        openMyStyles()
        tap("stylesOptions", "the style options menu")
        tap("stylesReplace", "Add or Replace Styles")
        require(element("uitestPickerChoose"), "the style picker")
        pick(1)
        waitForAbsence(element("uitestPickerChoose"), "the picker closes")
        openMyStyles()
        waitForLabel(element("stylesCount"), "1 style", "the pick replaces the library")
        XCTAssertTrue(staticText("Golden Hour").exists)
    }

    // MARK: - Settings

    private func openSettings() {
        chooseFromWorkflowMenu("menuSettings")
        require(element("settingsDone"), "Settings")
    }

    func testSettingsReachedFromTheMenu() {
        launch(styles: true)
        openSettings()
        tap("settingsCheckAccess")
        require(staticText("Luma can access your Photos Library."), "Check Access reports access")
        dismissAlert()

        let value = require(element("settingsDefaultIntensityValue"), "the default intensity")
        XCTAssertEqual(value.text, "70%")
        element("settingsDefaultIntensity").adjust(toNormalizedSliderPosition: 0.35)
        waitForText(value, toChangeFrom: "70%", "the default intensity moves")

        tap("settingsGuide")
        require(staticText("Build a shelf of styles"), "How Luma Works opens the guide")
        let back = app.navigationBars.buttons.matching(NSPredicate(format: "label == 'Settings' OR identifier == 'BackButton'")).firstMatch
        (back.exists ? back : app.navigationBars.buttons.element(boundBy: 0)).tap()
        require(element("settingsDone"), "back to Settings")

        XCTAssertTrue(scrollTo(staticText("Version")).exists, "the About section shows the version")
        tap("settingsDone")
        waitForAbsence(element("settingsDone"), "Done closes Settings")
    }

    func testANewDefaultIntensityIsWhatNewPhotosDevelopAt() {
        launch(styles: true)
        openSettings()
        element("settingsDefaultIntensity").adjust(toNormalizedSliderPosition: 0.45)
        waitForText(element("settingsDefaultIntensityValue"), toChangeFrom: "70%", "the default moves")
        let chosen = element("settingsDefaultIntensityValue").text
        tap("settingsDone")
        tap("welcomeAddPhotos")
        pick(1)
        waitForLabel(require(element("stageSubtitle"), "the board"), "1 photo ready", timeout: 90)
        waitForLabel(elements("editCardIntensityValue").firstMatch, chosen, "the card starts at the new default")
    }

    func testCheckAccessWithoutAccess() {
        launch(styles: true, extra: ["-LumaUITestPhotosDenied"])
        openSettings()
        tap("settingsCheckAccess")
        require(text(containing: "Luma is unable to access your Photos Library"), "Check Access reports the denial")
        dismissAlert()
    }

    func testUpdateStylesFromSettingsOpensThePicker() {
        launch(styles: true)
        openSettings()
        tap("settingsUpdateStyles")
        waitForAbsence(element("settingsDone"), "Settings steps aside")
        require(element("uitestPickerChoose"), "for the style picker")
        tap("uitestPickerCancel")
    }

    // MARK: - Previous edits

    func testReopeningPreviousEditsPutsThemOnTheBoard() {
        launch()
        tap("welcomeReopenPrevious")
        let edit = require(element("developedEdit"), "the previous-edits list")
        XCTAssertGreaterThanOrEqual(app.cells.count, 2, "lists the previous work")
        app.cells.element(boundBy: 0).tap()
        app.cells.element(boundBy: 1).tap()
        edit.tap()
        let stage = require(element("stageSubtitle"), "the board")
        waitForLabel(stage, "2 photos ready", "the two chosen edits, ready to adjust")
        require(elements("editCardAdjust").firstMatch, "the reopened edits can be adjusted")
    }

    func testCancellingThePreviousEditsListChangesNothing() {
        launch()
        tap("welcomeReopenPrevious")
        tap("developedCancel")
        waitForAbsence(element("developedCancel"), "Cancel closes the list")
        XCTAssertTrue(element("welcomeAddPhotos").exists)
        XCTAssertFalse(element("stageSubtitle").exists, "nothing was added")
    }

    // MARK: - Siri fallback

    func testTheIntentFallbackDevelopsWithTheChosenStyle() {
        launch(styles: true, extra: ["-LumaUITestRequestEditPicker", "uitest-style-2"])
        require(element("uitestPickerChoose"), "the app opens straight on the photo picker")
        pick(1)
        let stage = require(element("stageSubtitle"), "the board")
        waitForLabel(stage, "1 photo ready", timeout: 90)
        waitForLabel(elements("editCardStyleName").firstMatch, "Blue Dusk", "developed with the style Siri was given")
    }

    func testTheIntentFallbackWithoutAccessExplains() {
        launch(styles: true, extra: ["-LumaUITestRequestEditPicker", "uitest-style-2", "-LumaUITestPhotosDenied"])
        require(text(containing: "Luma is unable to access your Photos Library"), "the access alert instead of a picker")
        dismissAlert()
        XCTAssertFalse(element("uitestPickerChoose").exists)
    }
}
