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

    /// The blank-screen bug in the Photos extension: a failable initializer
    /// returning nil left the host with nothing to show.
    func testAnUnreadablePhotoStillProducesASession() {
        let session = EditSession(image: UIImage())
        XCTAssertFalse(session.canRender, "the editor shows an explanation instead of a blank screen")
        XCTAssertFalse(session.canUndo)
    }
}
