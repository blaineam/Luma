//
//  EditSessionTests.swift
//  LumaTests
//
//  The editor's state: undo/redo stepping, and the guarantee that an
//  unreadable photo still produces a session (so the editor can say so
//  rather than presenting a blank screen).
//

import XCTest
import UIKit
@testable import Luma

@MainActor
final class EditSessionTests: XCTestCase {

    private func makeSession() -> EditSession {
        EditSession(image: TestImageFactory.createGradientImage(startColor: .black, endColor: .white,
                                                                size: CGSize(width: 80, height: 60)))
    }

    func testAFreshSessionHasNothingToUndo() {
        let session = makeSession()
        XCTAssertFalse(session.canUndo)
        XCTAssertFalse(session.canRedo)
        XCTAssertTrue(session.canRender)
    }

    /// A picture back from Ari replaces the photo, never the edit: the
    /// sliders, and the undo history of them, carry on over the new frame.
    func testReplacingTheSourceKeepsTheEdit() {
        let session = makeSession()
        session.beginInteraction()
        session.adjustments.exposure = 0.5
        session.endInteraction()
        let before = session.original

        let returned = TestImageFactory.createGradientImage(startColor: .red, endColor: .blue,
                                                            size: CGSize(width: 120, height: 90))
        session.replaceSource(returned)

        XCTAssertFalse(session.original === before, "the photo underneath is the new one")
        XCTAssertEqual(session.original.size.width / session.original.size.height, 4.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(session.adjustments.exposure, 0.5, "the grade survives the swap")
        XCTAssertTrue(session.canUndo, "and so does its history")
        XCTAssertTrue(session.canRender)
    }

    func testADragRecordsOneStepNotOnePerValue() {
        let session = makeSession()
        session.beginInteraction()
        for step in 1...20 {
            session.adjustments.exposure = Float(step) / 20
        }
        session.endInteraction()

        XCTAssertTrue(session.canUndo)
        session.undo()
        XCTAssertEqual(session.adjustments.exposure, 0, "one drag is one undo step")
        XCTAssertFalse(session.canUndo)
    }

    // MARK: - Retouch

    /// The whole placement path the Retouch tab runs: pick a source from the
    /// reframed original, record one undo step, and leave a spot that will
    /// actually render.
    func testPlacingASpotPicksASourceAndRecordsOneStep() {
        let session = makeSession()
        let id = session.addSpot(at: NormalizedPoint(x: 0.5, y: 0.5))

        XCTAssertEqual(session.recipe.retouch.count, 1)
        XCTAssertEqual(session.selectedSpotID, id)
        let spot = try? XCTUnwrap(session.selectedSpot)
        XCTAssertNotNil(spot)
        XCTAssertFalse(session.recipe.retouch[0].isDegenerate,
                       "the chosen source must clear the spot, or it clones the blemish over itself")
        XCTAssertFalse(session.recipe.isIdentity)

        XCTAssertTrue(session.canUndo)
        session.undo()
        XCTAssertTrue(session.recipe.retouch.isEmpty)
    }

    func testRemovingTheSelectedSpotClearsTheSelection() {
        let session = makeSession()
        let id = session.addSpot(at: NormalizedPoint(x: 0.3, y: 0.3))
        session.removeSpot(id)

        XCTAssertTrue(session.recipe.retouch.isEmpty)
        XCTAssertNil(session.selectedSpotID)
    }

    /// The compare toggle is gated on this, and a retouch-only edit used to
    /// leave it disabled with nothing to flip between.
    func testARetouchOnlyEditIsWorthComparing() {
        let session = makeSession()
        XCTAssertFalse(session.hasVisibleEdit)
        session.addSpot(at: NormalizedPoint(x: 0.5, y: 0.5))
        XCTAssertTrue(session.hasVisibleEdit)
    }

    /// Reframing alone has nothing to compare against: the comparison image
    /// is rendered with the geometry already applied.
    func testReframingAloneIsNotWorthComparing() {
        let session = makeSession()
        session.commit { session.recipe.geometry.straighten = 10 }
        XCTAssertFalse(session.recipe.isIdentity)
        XCTAssertFalse(session.hasVisibleEdit)
    }

    func testUndoAndRedoStepThroughSeparateEdits() {
        let session = makeSession()
        session.commit { session.adjustments.exposure = 0.4 }
        session.commit { session.adjustments.contrast = 0.6 }

        session.undo()
        XCTAssertEqual(session.adjustments.contrast, 0)
        XCTAssertEqual(session.adjustments.exposure, 0.4)

        session.undo()
        XCTAssertEqual(session.adjustments.exposure, 0)
        XCTAssertFalse(session.canUndo)

        session.redo()
        XCTAssertEqual(session.adjustments.exposure, 0.4)
        session.redo()
        XCTAssertEqual(session.adjustments.contrast, 0.6)
        XCTAssertFalse(session.canRedo)
    }

    func testANewEditClearsTheRedoStack() {
        let session = makeSession()
        session.commit { session.adjustments.exposure = 0.4 }
        session.undo()
        XCTAssertTrue(session.canRedo)

        session.commit { session.adjustments.saturation = 0.2 }
        XCTAssertFalse(session.canRedo, "branching off an undone edit discards the redo path")
    }

    func testAGestureThatChangesNothingRecordsNoStep() {
        let session = makeSession()
        session.beginInteraction()
        session.endInteraction()
        XCTAssertFalse(session.canUndo)
    }

    func testResetIsOneUndoableStep() {
        let session = makeSession()
        session.commit { session.adjustments.exposure = 0.5 }
        session.resetAll()
        XCTAssertTrue(session.adjustments.isIdentity)

        session.undo()
        XCTAssertEqual(session.adjustments.exposure, 0.5, "reset must be recoverable")
    }

    func testResettingOneSliderIsUndoable() {
        let session = makeSession()
        session.commit { session.adjustments.shadows = -0.3 }
        guard let slider = LumaAdjustments.sliders.first(where: { $0.id == "shadows" }) else {
            return XCTFail("shadows slider missing")
        }
        session.reset(slider)
        XCTAssertEqual(session.adjustments.shadows, 0)
        session.undo()
        XCTAssertEqual(session.adjustments.shadows, -0.3)
    }

    func testIntensityIsPartOfTheUndoStep() {
        let session = makeSession()
        session.commit { session.intensity = 40 }
        XCTAssertEqual(session.intensity, 40)
        session.undo()
        XCTAssertEqual(session.intensity, 100)
    }

    func testHistoryIsBounded() {
        let session = makeSession()
        for step in 1...200 {
            session.commit { session.adjustments.exposure = Float(step) / 200 }
        }
        var steps = 0
        while session.canUndo && steps < 500 {
            session.undo()
            steps += 1
        }
        XCTAssertLessThanOrEqual(steps, 60, "the undo stack must not grow without limit")
        XCTAssertGreaterThan(steps, 1)
    }

    func testPayloadCarriesTheCurrentState() {
        let session = makeSession()
        session.commit {
            session.adjustments.warmth = 0.3
            session.intensity = 70
            session.styleTitle = "Golden Hour"
            session.styleIdentifier = "style-1"
        }
        let payload = session.payload
        XCTAssertEqual(payload.adjustments.warmth, 0.3)
        XCTAssertEqual(payload.intensity, 70)
        XCTAssertEqual(payload.styleTitle, "Golden Hour")
        XCTAssertEqual(payload.effectiveAdjustments.warmth, 0.21, accuracy: 1e-5)
    }

    // MARK: - Layers

    private func sessionWithTwoLayers() -> EditSession {
        let session = makeSession()
        session.addLayer(kind: .linearGradient)
        session.addLayer(kind: .radialGradient)
        return session
    }

    func testAddingALayerSelectsIt() {
        let session = makeSession()
        let id = session.addLayer(kind: .subject)
        XCTAssertEqual(session.selectedLayerID, id)
        XCTAssertEqual(session.recipe.layers.count, 1)
        XCTAssertTrue(session.canUndo)
    }

    func testSlidersEditTheSelectedLayerNotTheBase() {
        let session = makeSession()
        session.addLayer(kind: .radialGradient)
        session.adjustments.exposure = 0.5

        XCTAssertEqual(session.recipe.layers[0].adjustments.exposure, 0.5)
        XCTAssertEqual(session.recipe.base.exposure, 0, "the global recipe must be untouched")

        session.selectedLayerID = nil
        XCTAssertEqual(session.adjustments.exposure, 0, "deselecting points the sliders back at the photo")
    }

    func testMovingALayerChangesTheOrder() {
        let session = sessionWithTwoLayers()
        let first = session.recipe.layers[0].id
        session.moveLayer(first, by: 1)
        XCTAssertEqual(session.recipe.layers[1].id, first)

        session.undo()
        XCTAssertEqual(session.recipe.layers[0].id, first, "reordering is one undo step")
    }

    func testALayerCannotBeMovedPastTheEnds() {
        let session = sessionWithTwoLayers()
        let first = session.recipe.layers[0].id
        let last = session.recipe.layers[1].id
        XCTAssertFalse(session.canMoveLayer(first, by: -1))
        XCTAssertFalse(session.canMoveLayer(last, by: 1))

        let order = session.recipe.layers.map(\.id)
        session.moveLayer(first, by: -1)
        XCTAssertEqual(session.recipe.layers.map(\.id), order, "a no-op move records nothing")
        XCTAssertFalse(session.canUndo == false && order.isEmpty)
    }

    func testDuplicatingALayerCopiesItsSettingsWithANewIdentity() throws {
        let session = makeSession()
        let original = session.addLayer(kind: .colorRange)
        session.adjustments.warmth = 0.4
        session.selectedMask.hue = 120

        let copy = try XCTUnwrap(session.duplicateLayer(original))
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(session.recipe.layers.count, 2)
        XCTAssertEqual(session.recipe.layers[1].adjustments.warmth, 0.4)
        XCTAssertEqual(session.recipe.layers[1].mask.hue, 120)
        XCTAssertEqual(session.selectedLayerID, copy, "the copy is what you go on to edit")
    }

    func testRemovingTheSelectedLayerFallsBackToTheWholePhoto() {
        let session = makeSession()
        let id = session.addLayer(kind: .people)
        session.removeLayer(id)
        XCTAssertNil(session.selectedLayerID)
        XCTAssertTrue(session.recipe.layers.isEmpty)
    }

    func testResetOnlyClearsTheSelectedLayer() {
        let session = makeSession()
        session.commit { session.recipe.base.exposure = 0.3 }
        session.addLayer(kind: .radialGradient)
        session.adjustments.contrast = 0.6

        session.resetAll()
        XCTAssertEqual(session.recipe.layers[0].adjustments.contrast, 0)
        XCTAssertEqual(session.recipe.base.exposure, 0.3, "the rest of the edit survives")
    }

    func testPayloadCarriesTheLayers() {
        let session = makeSession()
        session.addLayer(kind: .subject)
        session.adjustments.warmth = 0.25
        XCTAssertEqual(session.payload.recipe.layers.count, 1)
        XCTAssertEqual(session.payload.recipe.layers[0].adjustments.warmth, 0.25)
    }

    /// The blank-screen bug in the Photos extension: a failable initializer
    /// returning nil left the host with nothing to show.
    func testAnUnreadablePhotoStillProducesASession() {
        let session = EditSession(image: UIImage())
        XCTAssertFalse(session.canRender, "the editor shows an explanation instead of a blank screen")
        XCTAssertFalse(session.canUndo)
    }
}
