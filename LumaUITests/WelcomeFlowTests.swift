//
//  WelcomeFlowTests.swift
//  LumaUITests
//
//  The first screen: the wall of finished work, the empty state, building a
//  style library from nothing, and what happens without Photos access.
//

import XCTest

final class WelcomeFlowTests: LumaUITestCase {

    func testTheWallShowsSamplesAndOffersToReopenThem() {
        launch()
        require(element("welcomeAddPhotos"), "the welcome screen's primary action")
        XCTAssertEqual(element("welcomeAddPhotos").text, "Add Photos")
        let cards = elements("welcomeWallCard")
        require(cards.firstMatch, "the wall of previous work")
        XCTAssertGreaterThanOrEqual(cards.count, 6, "the wall is padded to at least six finished cards")
        XCTAssertTrue(element("welcomeReopenPrevious").exists, "previous work can be reopened")
        XCTAssertFalse(element("welcomeEmptyState").exists, "and the empty state is not shown")
    }

    func testAFirstLaunchWithNothingDevelopedSaysSo() {
        launch(extra: ["-LumaUITestEmptyWall"])
        require(element("welcomeEmptyState"), "the empty state")
        XCTAssertTrue(staticText("Nothing developed yet").exists)
        XCTAssertTrue(text(containing: "Pick photos whose look you love").exists, "with what to do about it")
        XCTAssertFalse(element("welcomeReopenPrevious").exists, "there is nothing to reopen")
        XCTAssertEqual(elements("welcomeWallCard").count, 0)
    }

    /// With no styles, Add Photos starts with the styles: pick two, and the
    /// workflow menu now offers My Styles, Add Photos and Settings.
    func testAddingStylesFromNothingBuildsTheLibrary() {
        launch()
        tap("workflowMenu", "the workflow menu")
        waitForLabel(element("menuStyles"), "Add Styles", "before any style exists the menu offers to add some")
        XCTAssertFalse(element("menuSettings").exists, "Settings needs a library")
        XCTAssertFalse(element("menuAddPhotos").exists, "and so does adding photos")
        // Close the menu again.
        #if targetEnvironment(macCatalyst)
        app.typeKey(.escape, modifierFlags: [])
        #else
        // Outside the menu, on the wall (which ignores touches).
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).hit()
        #endif
        waitForAbsence(element("menuStyles"), "the menu closes")

        tap("welcomeAddPhotos")
        require(element("uitestPickerChoose"), "Add Photos with no styles asks for style photos")
        pick(2)
        waitForAbsence(element("uitestPickerChoose"), "the picker closes")

        tap("workflowMenu")
        waitForLabel(element("menuStyles"), "My Styles", "the library now exists")
        XCTAssertTrue(element("menuSettings").exists, "Settings is offered")
        XCTAssertTrue(element("menuAddPhotos").exists, "and so is adding photos")
        tap("menuStyles")
        require(element("stylesDone"), "My Styles")
        waitForLabel(element("stylesCount"), "2 styles")
        XCTAssertTrue(staticText("Golden Hour").exists, "picked styles carry their names")
        XCTAssertTrue(staticText("Blue Dusk").exists)
        tap("stylesDone")
        waitForAbsence(element("stylesDone"), "Done closes My Styles")
    }

    func testWithoutPhotosAccessEveryEntryExplainsWhy() {
        launch(styles: true, extra: ["-LumaUITestPhotosDenied"])
        tap("welcomeAddPhotos")
        require(text(containing: "Luma is unable to access your Photos Library"),
                "the access alert names the problem")
        XCTAssertFalse(element("uitestPickerChoose").exists, "no picker without access")
        dismissAlert()
        XCTAssertTrue(element("welcomeAddPhotos").exists, "back on the welcome screen")

        chooseFromWorkflowMenu("menuCull")
        require(text(containing: "Luma is unable to access your Photos Library"), "culling is refused too")
        dismissAlert()
    }

}
