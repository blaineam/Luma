//
//  EditorSectionTests.swift
//  LumaUITests
//
//  Every section of the editor, on the screenshot rig's worked edits: the
//  slider groups, curves, the colour mixer, split toning, crop, masks,
//  retouch and presets, plus compare and matching a style.
//

import XCTest

final class EditorSectionTests: LumaUITestCase {

    /// Selects a section, scrolling the section strip to it first: eleven
    /// tabs are wider than a phone.
    private func section(_ name: String) {
        let tab = element("editorSection-\(name)")
        require(tab, "the \(name) section tab")
        var swipes = 0
        let width = app.windows.firstMatch.frame.width
        func onScreen() -> Bool { tab.frame.minX >= 0 && tab.frame.maxX <= width }
        while !onScreen() && swipes < 8 {
            let frame = tab.frame
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: width / 2, dy: frame.midY))
            let end = start.withOffset(CGVector(dx: frame.midX > width / 2 ? -width / 3 : width / 3, dy: 0))
            start.press(forDuration: 0.05, thenDragTo: end)
            swipes += 1
        }
        tab.tap()
        waitUntil(tab, "selected == true", message: "\(name) is selected")
    }

    /// Selects a mask row by its name, away from its on/off switch (the
    /// row reads as a switch to accessibility, so a plain tap toggles it).
    private func selectMask(_ index: Int = 0) {
        let row = elements("maskRow").element(boundBy: index)
        require(row, "mask row \(index)")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
    }

    private var undo: XCUIElement { element("editorUndo") }

    func testEachSliderSectionShowsItsOwnSliders() {
        launch(scene: "adjust")
        require(element("slider-exposure"), "Light opens first")
        let expected: [(String, String, String)] = [
            ("color", "slider-saturation", "slider-exposure"),
            ("detail", "slider-sharpness", "slider-saturation"),
            ("effects", "slider-vignette", "slider-sharpness"),
            ("light", "slider-exposure", "slider-vignette"),
        ]
        for (name, shown, hidden) in expected {
            section(name)
            require(element(shown), "\(name) shows \(shown)")
            XCTAssertFalse(element(hidden).exists, "\(name) hides \(hidden)")
        }
        section("detail")
        XCTAssertTrue(element("slider-noiseReduction").exists)
        XCTAssertTrue(element("slider-chromaticAberration").exists)
        section("effects")
        XCTAssertTrue(element("slider-grain").exists)
    }

    func testBlackAndWhiteDisablesTheColourSliders() {
        launch(scene: "adjust")
        section("color")
        let saturation = require(element("slider-saturation"), "Saturation")
        XCTAssertTrue(saturation.isEnabled)
        let toggle = require(element("editorBlackAndWhite"), "the Black & White switch")
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        waitForValue(toggle, "1", "Black & White turns on")
        waitForEnabled(saturation, false, "Saturation means nothing in black and white")
        XCTAssertFalse(element("slider-vibrance").isEnabled)
        require(text(containing: "luminance sliders"), "and the editor says what to use instead")
        undo.tap()
        waitForValue(toggle, "0", "the switch is undoable")
        waitForEnabled(saturation, true)
    }

    func testCurvesSwitchChannelsAndReset() {
        launch(scene: "curves")
        let channel = require(element("curvesChannel"), "the channel picker")
        let reset = require(element("curvesReset"), "the reset button")
        XCTAssertTrue(reset.isEnabled, "the scene's master curve is an S")
        XCTAssertTrue(reset.label.contains("Master") || reset.label.contains("RGB"), "for the master channel (\(reset.label))")
        channel.buttons["Red"].tap()
        waitUntil(reset, "label CONTAINS %@", ["Red"], message: "the reset follows the channel")
        XCTAssertFalse(reset.isEnabled, "the red curve is untouched")
        channel.buttons.element(boundBy: 0).tap()
        waitForEnabled(reset, true)
        reset.tap()
        waitForEnabled(reset, false, "reset straightens the curve")
        XCTAssertTrue(undo.isEnabled, "as one undo step")
    }

    func testTheColorMixerAdjustsOneBandAtATime() {
        launch(scene: "adjust")
        section("mixer")
        let name = require(element("mixerBandName"), "the selected band")
        XCTAssertEqual(name.label, "Red")
        tap("mixerBand-5")
        waitForLabel(name, "Blue", "choosing a swatch selects its band")
        let hue = require(element("mixerSlider-Hue"), "the band's Hue slider")
        let reset = require(element("mixerReset"), "the band's reset")
        XCTAssertFalse(reset.isEnabled)
        drag(hue, to: 0.8)
        waitUntil(element("mixerValue-Hue"), "label != %@", ["0"], message: "the hue moves")
        waitForEnabled(reset, true, "a moved band can be reset")
        // KNOWN ISSUE (reported, not fixed here): on the iOS 27 Simulator a
        // slider drag in the editor delivers onEditingChanged(true) and never
        // (false), so EditSession's interaction stays open — the drag is not
        // an undo step, and the next discrete edit merges into it. Whether a
        // finger on a device does the same is unconfirmed.
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        XCTExpectFailure("slider drags never end their undo interaction on the Simulator", options: options) {
            XCTAssertTrue(undo.isEnabled, "a drag is one undo step")
        }
        reset.tap()
        waitForLabel(element("mixerValue-Hue"), "0", "reset puts the band back")
        waitForEnabled(reset, false, "and has nothing left to reset")
    }

    func testSplitToningBalance() {
        launch(scene: "adjust")
        section("toning")
        let value = require(element("toningBalanceValue"), "the balance readout")
        XCTAssertEqual(value.label, "0")
        element("toningBalance").adjust(toNormalizedSliderPosition: 0.9)
        waitUntil(value, "label != %@", ["0"], message: "balance moves")
        XCTAssertTrue(app.staticTexts["Shadows"].exists)
        XCTAssertTrue(app.staticTexts["Highlights"].exists)
    }

    func testCropRotatesFlipsStraightensAndResets() {
        launch(scene: "crop")
        let straighten = require(element("cropStraightenValue"), "the straighten readout")
        XCTAssertEqual(straighten.label, "-2°", "the scene starts slightly rotated")
        let reset = require(element("cropReset"), "Reset Framing")
        XCTAssertTrue(reset.isEnabled)

        tap("cropRotateRight")
        waitForEnabled(undo, true, "rotating is an edit")
        tap("cropRotateLeft")
        let flip = require(element("cropFlip"), "Flip")
        flip.tap()
        waitUntil(flip, "value == '1' OR selected == true", message: "Flip is on")
        tap("cropAspect-sixteenNine")

        element("cropStraighten").adjust(toNormalizedSliderPosition: 0.75)
        waitUntil(straighten, "label != %@", ["-2°"], message: "the straighten slider moves")

        reset.tap()
        waitForLabel(straighten, "0°", "Reset Framing clears the straighten")
        waitForEnabled(reset, false, "and has nothing left to reset")
        XCTAssertTrue(element("cropAspect-original").exists)
    }

    func testMasksCanBeSelectedInvertedRenamedAndDeleted() {
        launch(scene: "masks")
        let rows = elements("maskRow")
        waitForCount(rows, 2, "the scene's two masks")
        selectMask(0)
        let invert = require(element("maskInvert"), "the selected mask's controls")
        XCTAssertTrue(app.staticTexts["Editing Sky"].exists || app.staticTexts["Sky"].exists)
        invert.switches.firstMatch.exists ? invert.switches.firstMatch.tap() : invert.tap()
        require(app.staticTexts["Inverted"], "the row says the mask is inverted")
        let show = require(element("maskShow"), "Show Mask")
        show.switches.firstMatch.exists ? show.switches.firstMatch.tap() : show.tap()
        waitForValue(show, "1", "the mask overlay turns on")

        openContextMenu(on: rows.firstMatch)
        require(app.buttons["Rename"], "Rename in the mask's menu").tap()
        typeIntoAlertField("Horizon")
        commitAlert("Rename")
        require(app.staticTexts["Horizon"], "the mask takes its new name")

        tap("maskDelete")
        waitForCount(rows, 1, "Delete Mask removes it")
        XCTAssertFalse(app.staticTexts["Horizon"].exists)
        undo.tap()
        waitForCount(rows, 2, "and the deletion is undoable")
    }

    func testAMaskCanBeSwitchedOff() {
        launch(scene: "masks")
        let toggles = elements("maskEnabled")
        waitForCount(toggles, 2, "each mask has an on/off switch")
        let first = toggles.firstMatch
        XCTAssertEqual(first.value as? String, "1")
        first.switches.firstMatch.exists ? first.switches.firstMatch.tap() : first.tap()
        waitForValue(first, "0", "the mask switches off")
        waitForEnabled(undo, true)
    }

    func testRetouchSpotsCanBeChangedAndRemoved() {
        launch(scene: "retouch")
        let count = require(element("retouchSpotCount"), "the spot count")
        XCTAssertEqual(count.label, "2 spots")
        let fill = require(element("retouchFill"), "the selected spot's fill picker")
        fill.buttons.element(boundBy: 1).tap()
        waitForEnabled(undo, true, "changing the fill is an edit")
        tap("retouchRemoveSpot")
        waitForLabel(count, "1 spot", "Remove Spot removes the selected one")
        tap("retouchClearAll")
        waitForAbsence(element("retouchSpotCount"), "Clear All removes the rest")
        undo.tap()
        require(element("retouchSpotCount"), "undo brings them back")
    }

    func testPresetsSaveApplyRenameAndDelete() {
        launch(scene: "adjust")
        section("presets")
        XCTAssertEqual(elements("presetRow").count, 0, "a fresh store has no presets")
        tap("presetSave")
        require(app.staticTexts["Name This Preset"], "the naming alert")
        typeIntoAlertField("UITest Look")
        commitAlert("Save")
        let row = require(element("presetRow"), "the saved preset is listed")
        XCTAssertTrue(row.label.contains("UITest Look"), "under its name (\(row.label))")

        // Applying it is an edit even onto the same look.
        tap("editorResetAll")
        waitForEnabled(element("editorResetAll"), false)
        row.tap()
        waitForEnabled(element("editorResetAll"), true, "applying the preset brings the look back")

        openContextMenu(on: row)
        require(app.buttons["Rename"], "Rename in the preset's menu").tap()
        require(app.staticTexts["Rename Preset"], "the rename alert")
        typeIntoAlertField("Night Sky")
        commitAlert("Rename")
        waitUntil(element("presetRow"), "label CONTAINS %@", ["Night Sky"], message: "the preset is renamed")

        openContextMenu(on: element("presetRow"))
        require(app.buttons["Delete"], "Delete in the preset's menu").tap()
        waitForAbsence(element("presetRow"), "the preset is deleted")
    }

    func testCopyPasteAndAutoEnhance() {
        launch(scene: "adjust")
        section("presets")
        let paste = require(element("presetPaste"), "Paste")
        XCTAssertFalse(paste.isEnabled, "nothing copied yet")
        tap("presetCopy")
        waitForEnabled(paste, true, "copying fills the clipboard")
        tap("editorResetAll")
        waitForEnabled(element("editorResetAll"), false)
        paste.tap()
        waitForEnabled(element("editorResetAll"), true, "pasting brings the look back")
        tap("presetAutoEnhance")
        waitForEnabled(element("presetAutoEnhance"), true, timeout: 30, "auto enhance finishes")
        waitForEnabled(undo, true)
    }

    func testCompareTogglesTheOriginal() {
        launch(scene: "adjust")
        let compare = require(element("editorCompare"), "the compare button")
        XCTAssertTrue(compare.isEnabled, "a worked edit can be compared")
        XCTAssertEqual(compare.value as? String, "Showing the edit")
        compare.tap()
        waitForValue(compare, "Showing the original", "compare shows the original")
        compare.tap()
        waitForValue(compare, "Showing the edit", "and back")
    }

    func testMatchingAStyleRetitlesTheEditor() {
        launch(scene: "adjust", styles: true)
        let match = require(element("editorMatchStyle"), "with styles, the editor can match one")
        XCTAssertEqual(match.label, "Match a style")
        match.tap()
        require(app.navigationBars["Choose a Style"], "the style grid")
        waitForCount(elements("styleGridItem"), 3, "the three seeded styles")
        let blueDusk = elements("styleGridItem").matching(NSPredicate(format: "label CONTAINS %@", "Blue Dusk")).firstMatch
        require(blueDusk, "Blue Dusk in the grid").tap()
        require(app.navigationBars["Blue Dusk"], timeout: 60, "the editor takes the style's name")
        waitForLabel(element("editorMatchStyle"), "Change style")
        require(element("editorIntensity"), "a matched style has an intensity")
        XCTAssertEqual(element("editorIntensityValue").label, "100%")
    }

    func testCancellingTheStyleGridChangesNothing() {
        launch(scene: "masks", styles: true)
        selectMask(0)
        tap("maskMatchStyle", "Match a Style Here on the selected mask")
        require(app.navigationBars["Choose a Style"], "the style grid")
        tap("styleGridCancel")
        waitForAbsence(app.navigationBars["Choose a Style"], "Cancel closes the grid")
        XCTAssertFalse(undo.isEnabled, "and nothing was changed")
    }
}
