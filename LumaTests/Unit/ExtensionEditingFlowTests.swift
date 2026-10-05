//
//  ExtensionEditingFlowTests.swift
//  LumaTests
//
//  The Photos editing extension, through the pieces it delegates to.
//
//  An app extension cannot host XCTest, and `PhotoEditingViewController`
//  is compiled only into the extension, so its logic lives in LumaCore and
//  is tested here: the cancel-confirmation decision
//  (`EditSession.hasUnsavedChanges(since:)`) and the payload round trip
//  `startContentEditing` → editor → `finishContentEditing` performs.
//

import XCTest
import Photos
@testable import Luma

@MainActor
final class ExtensionEditingFlowTests: XCTestCase {

    private let photo = TestImageFactory.createGradientImage(startColor: .darkGray, endColor: .lightGray,
                                                             size: CGSize(width: 96, height: 64))

    /// What `startContentEditing` builds from whatever payload Photos hands over.
    private func open(_ payload: LumaEditPayload?) -> EditSession {
        EditSession(image: photo,
                    recipe: payload?.recipe ?? .identity,
                    intensity: payload?.intensity ?? 100,
                    styleIdentifier: payload?.styleIdentifier,
                    styleTitle: payload?.styleTitle)
    }

    private func storedPayload() -> LumaEditPayload {
        var base = LumaAdjustments()
        base.exposure = 0.3
        base.saturation = -0.2
        var layer = MaskedLayer(mask: LumaMask(kind: .linearGradient))
        layer.adjustments.exposure = -0.4
        return LumaEditPayload(recipe: LumaRecipe(base: base, layers: [layer]),
                               styleIdentifier: "CLOUD-STYLE", styleTitle: "Dusk", intensity: 70)
    }

    // MARK: - Cancel confirmation

    func testAnUntouchedFreshPhotoDoesNotAsk() {
        XCTAssertFalse(open(nil).hasUnsavedChanges(since: nil))
    }

    func testAnUntouchedIdentityPayloadDoesNotAsk() {
        let identity = LumaEditPayload(recipe: .identity)
        XCTAssertFalse(open(identity).hasUnsavedChanges(since: identity))
        // An identity payload is the same as no payload at all.
        XCTAssertFalse(open(identity).hasUnsavedChanges(since: nil))
    }

    func testReopeningAStoredEditUnchangedDoesNotAsk() {
        let stored = storedPayload()
        XCTAssertFalse(open(stored).hasUnsavedChanges(since: stored))
    }

    func testMovingASliderAsks() {
        let session = open(nil)
        session.adjustments.exposure = 0.2
        XCTAssertTrue(session.hasUnsavedChanges(since: nil))

        let stored = storedPayload()
        let reopened = open(stored)
        reopened.adjustments.contrast = 0.1
        XCTAssertTrue(reopened.hasUnsavedChanges(since: stored))
    }

    func testChangingOnlyTheIntensityAsks() {
        let stored = storedPayload()
        let session = open(stored)
        session.intensity = 40
        XCTAssertTrue(session.hasUnsavedChanges(since: stored), "intensity is part of the edit")

        let fresh = open(nil)
        fresh.intensity = 50
        XCTAssertTrue(fresh.hasUnsavedChanges(since: nil))
    }

    func testRemovingAMaskedLayerAsks() throws {
        let stored = storedPayload()
        let session = open(stored)
        let layer = try XCTUnwrap(session.recipe.layers.first)
        session.removeLayer(layer.id)
        XCTAssertTrue(session.hasUnsavedChanges(since: stored))
    }

    func testUndoingBackToTheOpeningStateStopsAsking() {
        let session = open(nil)
        session.beginInteraction()
        session.adjustments.exposure = 0.4
        session.endInteraction()
        XCTAssertTrue(session.hasUnsavedChanges(since: nil))
        session.undo()
        XCTAssertFalse(session.hasUnsavedChanges(since: nil))
    }

    /// Only the edit counts. Changing which style is credited is not work
    /// that would be lost.
    func testStyleLinksAloneDoNotAsk() {
        let stored = storedPayload()
        let session = open(stored)
        session.styleTitle = "Renamed"
        XCTAssertFalse(session.hasUnsavedChanges(since: stored))
    }

    // MARK: - The payload round trip

    /// startContentEditing decodes Photos' adjustment data into a session;
    /// finishContentEditing encodes the session's payload back. Photos only
    /// reopens the edit with the sliders if `canHandle` says yes to what
    /// finish wrote.
    func testWhatFinishWritesStartReadsBack() throws {
        let stored = storedPayload()
        let incoming = try XCTUnwrap(stored.adjustmentData())
        XCTAssertTrue(LumaEditPayload.canDecode(incoming), "canHandle(_:) says yes to Luma's own data")

        let decoded = try XCTUnwrap(LumaEditPayload.decode(incoming))
        let session = open(decoded)
        session.adjustments.vibrance = 0.35
        session.intensity = 85

        let outgoing = try XCTUnwrap(session.payload.adjustmentData())
        XCTAssertEqual(outgoing.formatIdentifier, LumaEditPayload.formatIdentifier)
        XCTAssertEqual(outgoing.formatVersion, LumaEditPayload.formatVersion)
        XCTAssertTrue(LumaEditPayload.canDecode(outgoing))

        let reopened = try XCTUnwrap(LumaEditPayload.decode(outgoing))
        XCTAssertEqual(reopened.recipe, session.recipe.sanitized())
        XCTAssertEqual(reopened.intensity, 85)
        XCTAssertEqual(reopened.styleIdentifier, "CLOUD-STYLE")
        XCTAssertEqual(reopened.styleTitle, "Dusk")
        XCTAssertEqual(reopened.recipe.layers.count, 1, "masked layers survive the extension")

        // And reopening what was just saved is not "unsaved work".
        XCTAssertFalse(open(reopened).hasUnsavedChanges(since: reopened))
    }

    func testTheExtensionDeclinesSomebodyElsesAdjustments() {
        let photosOwn = PHAdjustmentData(formatIdentifier: "com.apple.photo", formatVersion: "1.5", data: Data([1, 2]))
        XCTAssertFalse(LumaEditPayload.canDecode(photosOwn))
        XCTAssertNil(LumaEditPayload.decode(photosOwn))
        let future = PHAdjustmentData(formatIdentifier: LumaEditPayload.formatIdentifier, formatVersion: "99",
                                      data: Data("{}".utf8))
        XCTAssertFalse(LumaEditPayload.canDecode(future), "a newer format this build cannot read is declined")
    }

    /// A payload that says it is Luma's but cannot be read opens as a fresh
    /// edit instead of crashing the extension.
    func testACorruptLumaPayloadOpensAsAFreshEdit() {
        let corrupt = PHAdjustmentData(formatIdentifier: LumaEditPayload.formatIdentifier,
                                       formatVersion: LumaEditPayload.formatVersion,
                                       data: Data("{not json".utf8))
        let payload = LumaEditPayload.decode(corrupt)
        XCTAssertNil(payload)
        let session = open(payload)
        XCTAssertTrue(session.recipe.isIdentity)
        XCTAssertFalse(session.hasUnsavedChanges(since: payload))
    }
}
