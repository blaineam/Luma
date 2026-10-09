//
//  PresetAndEnhanceTests.swift
//  LumaTests
//
//  Saved looks, the clipboard, black and white, and the automatic pass.
//

import XCTest
import Combine
import UIKit
@testable import Luma

final class PresetAndEnhanceTests: XCTestCase {

    override func setUp() {
        super.setUp()
        RecipeClipboard.clear()
        for preset in PresetStore.all() { PresetStore.delete(preset.id) }
    }

    override func tearDown() {
        RecipeClipboard.clear()
        for preset in PresetStore.all() { PresetStore.delete(preset.id) }
        super.tearDown()
    }

    private func sampleRecipe() -> LumaRecipe {
        var base = LumaAdjustments()
        base.exposure = 0.3
        base.warmth = -0.2
        base.blackAndWhite = true
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
        return LumaRecipe(geometry: geometry, base: base)
    }

    // MARK: - Presets

    func testSavingAndReadingBackAPreset() throws {
        let saved = try XCTUnwrap(PresetStore.save(name: "Golden Hour", recipe: sampleRecipe()))
        let all = PresetStore.all()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.id, saved.id)
        XCTAssertEqual(try XCTUnwrap(all.first).recipe.base.exposure, 0.3, accuracy: 1e-5)
        XCTAssertEqual(all.first?.recipe.base.blackAndWhite, true)
    }

    func testSavingOverANameReplacesIt() {
        PresetStore.save(name: "Look", recipe: sampleRecipe())
        var second = LumaAdjustments()
        second.contrast = 0.5
        PresetStore.save(name: "look", recipe: LumaRecipe(base: second))

        let all = PresetStore.all()
        XCTAssertEqual(all.count, 1, "two presets with the same name cannot be told apart afterwards")
        XCTAssertEqual(all.first?.recipe.base.contrast ?? 0, 0.5, accuracy: 1e-5)
    }

    func testEmptyNamesAreRejected() {
        XCTAssertNil(PresetStore.save(name: "   ", recipe: sampleRecipe()))
        XCTAssertTrue(PresetStore.all().isEmpty)
    }

    func testRenameAndDelete() throws {
        let saved = try XCTUnwrap(PresetStore.save(name: "First", recipe: sampleRecipe()))
        PresetStore.rename(saved.id, to: "Second")
        XCTAssertEqual(PresetStore.all().first?.name, "Second")
        PresetStore.delete(saved.id)
        XCTAssertTrue(PresetStore.all().isEmpty)
    }

    func testPresetsComeBackSortedByName() {
        PresetStore.save(name: "Zebra", recipe: LumaRecipe())
        PresetStore.save(name: "apple", recipe: LumaRecipe())
        XCTAssertEqual(PresetStore.all().map(\.name), ["apple", "Zebra"])
    }

    // MARK: - Clipboard

    func testClipboardRoundTrip() throws {
        XCTAssertFalse(RecipeClipboard.hasContent)
        RecipeClipboard.copy(sampleRecipe())
        XCTAssertTrue(RecipeClipboard.hasContent)

        let pasted = try XCTUnwrap(RecipeClipboard.paste())
        XCTAssertEqual(pasted.base.exposure, 0.3, accuracy: 1e-5)
        XCTAssertEqual(pasted.base.blackAndWhite, true)
    }

    @MainActor
    func testCopyingLeavesTheFramingBehind() throws {
        let image = TestImageFactory.createGradientImage(startColor: .black, endColor: .white,
                                                         size: CGSize(width: 80, height: 60))
        let session = EditSession(image: image, recipe: sampleRecipe())
        session.copyRecipe()

        let pasted = try XCTUnwrap(RecipeClipboard.paste())
        XCTAssertEqual(pasted.geometry, LumaGeometry(),
                       "a crop belongs to the photo it was drawn on")
        XCTAssertEqual(pasted.base.exposure, 0.3, accuracy: 1e-5)
    }

    /// Paste is enabled from `canPaste`, which reads a file SwiftUI cannot
    /// watch — so Copy has to tell the editor to look again, or Paste stays
    /// greyed out after a copy.
    @MainActor
    func testCopyingTellsTheEditorPasteIsAvailable() {
        RecipeClipboard.clear()
        let image = TestImageFactory.createGradientImage(startColor: .black, endColor: .white,
                                                         size: CGSize(width: 80, height: 60))
        let session = EditSession(image: image, recipe: sampleRecipe())
        XCTAssertFalse(session.canPaste)
        var changes = 0
        let watcher = session.objectWillChange.sink { changes += 1 }
        defer { watcher.cancel() }
        session.copyRecipe()
        XCTAssertGreaterThan(changes, 0, "the editor is told to redraw")
        XCTAssertTrue(session.canPaste)
    }

    @MainActor
    func testPastingKeepsThisPhotosOwnFraming() {
        let image = TestImageFactory.createGradientImage(startColor: .black, endColor: .white,
                                                         size: CGSize(width: 80, height: 60))
        var mine = LumaGeometry()
        mine.setCropRect(CGRect(x: 0, y: 0, width: 0.4, height: 0.4))
        let session = EditSession(image: image, recipe: LumaRecipe(geometry: mine))

        RecipeClipboard.copy(sampleRecipe())
        session.pasteRecipe()

        XCTAssertEqual(session.recipe.geometry, mine, "pasting a look must not reframe the photo")
        XCTAssertEqual(session.recipe.base.exposure, 0.3, accuracy: 1e-5)
        XCTAssertTrue(session.canUndo, "and it is one undo step")
    }

    // MARK: - Black and white

    func testBlackAndWhiteSurvivesTheIntensitySlider() {
        var a = LumaAdjustments()
        a.blackAndWhite = true
        a.exposure = 0.8
        let half = a.scaled(by: 0.5)
        XCTAssertTrue(half.blackAndWhite, "half a monochrome conversion is a different look, not a weaker one")
        XCTAssertEqual(half.exposure, 0.4, accuracy: 1e-5)
    }

    func testBlackAndWhiteBuildsAColourCubeOnItsOwn() {
        var a = LumaAdjustments()
        XCTAssertNil(LumaColorCube.data(for: a))
        a.blackAndWhite = true
        XCTAssertNotNil(LumaColorCube.data(for: a), "monochrome is colour work even with the mixer untouched")
    }

    func testTheMixerDecidesHowEachColourTurnsOut() {
        var mixer = ColorMixer()
        mixer[.red] = ColorMixerBand(luminance: 1)
        let brightened = LumaColorCube.transform(r: 0.8, g: 0.15, b: 0.15, mixer: mixer,
                                                 toning: SplitToning(), monochrome: true)
        let plain = LumaColorCube.transform(r: 0.8, g: 0.15, b: 0.15, mixer: ColorMixer(),
                                            toning: SplitToning(), monochrome: true)

        XCTAssertEqual(brightened.0, brightened.1, accuracy: 1e-4, "monochrome means grey")
        XCTAssertEqual(brightened.1, brightened.2, accuracy: 1e-4)
        XCTAssertGreaterThan(brightened.0, plain.0,
                             "lifting red in the mixer makes reds a lighter grey, like a red filter would")
    }

    func testABlackAndWhiteRecipeStillDecodesOlderPayloads() throws {
        // Written before `blackAndWhite` existed.
        let json = Data(#"{"exposure":0.5,"contrast":0.1}"#.utf8)
        let decoded = try JSONDecoder().decode(LumaAdjustments.self, from: json)
        XCTAssertEqual(decoded.exposure, 0.5, accuracy: 1e-5)
        XCTAssertEqual(decoded.contrast, 0.1, accuracy: 1e-5)
        XCTAssertFalse(decoded.blackAndWhite)
        XCTAssertEqual(decoded.curves, ToneCurves(), "missing sub-objects fall back to their defaults")
    }

    // MARK: - Auto enhance

    /// A flat, dark, low-contrast photo is what auto enhance is for.
    private func murkyImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 160, height: 120)).image { context in
            for i in 0..<8 {
                UIColor(hue: 0.08, saturation: 0.1, brightness: 0.18 + CGFloat(i) * 0.02, alpha: 1).setFill()
                context.fill(CGRect(x: CGFloat(i) * 20, y: 0, width: 20, height: 120))
            }
        }
    }

    func testAutoEnhanceOpensUpAMurkyPhoto() throws {
        let enhanced = try XCTUnwrap(StyleSolver.autoEnhance(for: murkyImage()))
        XCTAssertGreaterThan(enhanced.exposure + enhanced.whitePoint, 0.1,
                             "a dark, flat photo should be told to open up")
        XCTAssertEqual(enhanced, enhanced.sanitized())
    }

    func testAutoEnhanceLeavesTheExpressiveControlsAlone() throws {
        let enhanced = try XCTUnwrap(StyleSolver.autoEnhance(for: murkyImage()))
        XCTAssertTrue(enhanced.curves.isIdentity, "an automatic pass should not overwrite curves")
        XCTAssertTrue(enhanced.colorMixer.isIdentity)
        XCTAssertTrue(enhanced.splitToning.isIdentity)
        XCTAssertFalse(enhanced.blackAndWhite)
    }

    func testAutoEnhanceNeutralisesACast() throws {
        let warm = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 90)).image { context in
            UIColor(red: 0.75, green: 0.55, blue: 0.3, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 90))
        }
        let enhanced = try XCTUnwrap(StyleSolver.autoEnhance(for: warm))
        XCTAssertLessThan(enhanced.warmth, 0, "a warm cast should be cooled, not kept")
    }

    @MainActor
    func testAutoEnhanceIsOneUndoStep() {
        let session = EditSession(image: murkyImage())
        let expectation = expectation(description: "enhanced")
        session.autoEnhance()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { expectation.fulfill() }
        wait(for: [expectation], timeout: 10)

        XCTAssertFalse(session.isEnhancing)
        XCTAssertTrue(session.canUndo)
        session.undo()
        XCTAssertTrue(session.recipe.base.isIdentity)
    }
}
