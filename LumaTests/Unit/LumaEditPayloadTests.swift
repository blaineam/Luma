//
//  LumaEditPayloadTests.swift
//  LumaTests
//
//  The payload Photos stores with the asset. The format identifier in
//  particular is load-bearing: change it and every existing Luma edit stops
//  being re-editable, so it is pinned here on purpose.
//

import XCTest
import Photos
@testable import Luma

final class LumaEditPayloadTests: XCTestCase {

    private func sampleAdjustments() -> LumaAdjustments {
        var a = LumaAdjustments()
        a.exposure = 0.31
        a.shadows = -0.22
        a.warmth = 0.4
        a.curves.master = ToneCurvePoints(values: [0.02, 0.26, 0.52, 0.78, 0.99])
        a.colorMixer[.green] = ColorMixerBand(hue: 0.1, saturation: -0.3, luminance: 0.2)
        a.splitToning.shadowHue = 215
        a.splitToning.shadowStrength = 0.35
        return a
    }

    func testFormatIdentifierIsStable() {
        // Changing this string orphans every edit already in users' libraries.
        XCTAssertEqual(LumaEditPayload.formatIdentifier, "com.blainemiller.Luma.adjustments")
        XCTAssertTrue(LumaEditPayload.readableVersions.contains(LumaEditPayload.formatVersion))
    }

    func testRoundTripThroughAdjustmentData() throws {
        let payload = LumaEditPayload(adjustments: sampleAdjustments(),
                                      styleIdentifier: "style-123",
                                      styleTitle: "Golden Hour",
                                      intensity: 62)
        let data = try XCTUnwrap(payload.adjustmentData())
        XCTAssertEqual(data.formatIdentifier, LumaEditPayload.formatIdentifier)

        let decoded = try XCTUnwrap(LumaEditPayload.decode(data))
        XCTAssertEqual(decoded.adjustments, payload.adjustments)
        XCTAssertEqual(decoded.styleIdentifier, "style-123")
        XCTAssertEqual(decoded.styleTitle, "Golden Hour")
        XCTAssertEqual(decoded.intensity, 62, accuracy: 0.001)
    }

    func testForeignAdjustmentDataIsRejected() {
        let foreign = PHAdjustmentData(formatIdentifier: "com.example.OtherEditor",
                                       formatVersion: "1",
                                       data: Data("{}".utf8))
        XCTAssertFalse(LumaEditPayload.canDecode(foreign))
        XCTAssertNil(LumaEditPayload.decode(foreign))
        XCTAssertFalse(LumaEditPayload.canDecode(nil))
    }

    func testUnknownVersionIsRejected() {
        let future = PHAdjustmentData(formatIdentifier: LumaEditPayload.formatIdentifier,
                                      formatVersion: "999",
                                      data: Data("{}".utf8))
        XCTAssertFalse(LumaEditPayload.canDecode(future), "a newer payload must not be silently misread")
    }

    func testCorruptPayloadDecodesToNilRatherThanCrashing() {
        let corrupt = PHAdjustmentData(formatIdentifier: LumaEditPayload.formatIdentifier,
                                       formatVersion: LumaEditPayload.formatVersion,
                                       data: Data("not json".utf8))
        XCTAssertTrue(LumaEditPayload.canDecode(corrupt))
        XCTAssertNil(LumaEditPayload.decode(corrupt))
    }

    func testIntensityScalesTheEffectiveRecipe() {
        let payload = LumaEditPayload(adjustments: sampleAdjustments(), intensity: 50)
        XCTAssertEqual(payload.effectiveAdjustments.exposure, 0.155, accuracy: 1e-4)
        XCTAssertEqual(LumaEditPayload(adjustments: sampleAdjustments(), intensity: 0)
                        .effectiveAdjustments, .identity)
    }

    func testIntensityIsClamped() {
        XCTAssertEqual(LumaEditPayload(adjustments: .identity, intensity: 400).intensity, 100)
        XCTAssertEqual(LumaEditPayload(adjustments: .identity, intensity: -20).intensity, 0)
    }

    func testDecodedPayloadIsSanitized() throws {
        var wild = LumaAdjustments()
        wild.exposure = 8
        let payload = LumaEditPayload(adjustments: wild)
        let decoded = try XCTUnwrap(LumaEditPayload.decode(payload.adjustmentData()))
        XCTAssertEqual(decoded.adjustments.exposure, 1)
    }

    func testMetadataMirrorRoundTrips() throws {
        let payload = LumaEditPayload(adjustments: sampleAdjustments(), intensity: 80)
        let encoded = try JSONEncoder().encode(payload.recipe)
        let metadata: [String: Any] = [LumaEditSaver.recipeMetadataKey: String(data: encoded, encoding: .utf8)!]

        XCTAssertEqual(LumaEditSaver.recipe(from: metadata), payload.recipe)
        XCTAssertNil(LumaEditSaver.recipe(from: [:]))
        XCTAssertNil(LumaEditSaver.recipe(from: [LumaEditSaver.recipeMetadataKey: "garbage"]))
    }

    /// The mirror written before masks existed stored bare adjustments.
    func testMetadataMirrorReadsTheOlderFormat() throws {
        let encoded = try JSONEncoder().encode(sampleAdjustments())
        let metadata: [String: Any] = [LumaEditSaver.adjustmentsMetadataKey: String(data: encoded, encoding: .utf8)!]
        let recipe = try XCTUnwrap(LumaEditSaver.recipe(from: metadata))
        XCTAssertEqual(recipe.base, sampleAdjustments())
        XCTAssertTrue(recipe.layers.isEmpty)
    }

    // MARK: - Hostile payloads (adjustment data rides along with shared photos)

    private func adjustmentData(_ recipe: LumaRecipe) throws -> PHAdjustmentData {
        let payload = LumaEditPayload(recipe: recipe)
        return try XCTUnwrap(payload.adjustmentData())
    }

    func testPayloadWithAbsurdLayerCountIsIgnored() throws {
        var recipe = LumaRecipe(); recipe.base.exposure = 0.2
        recipe.layers = Array(repeating: MaskedLayer(mask: LumaMask(kind: .linearGradient)),
                              count: LumaRecipe.storedLayerLimit + 1)
        XCTAssertNil(LumaEditPayload.decode(try adjustmentData(recipe)))
    }

    func testPayloadWithAbsurdRetouchCountIsIgnored() throws {
        var recipe = LumaRecipe(); recipe.base.exposure = 0.2
        recipe.retouch = Array(repeating: HealSpot(center: NormalizedPoint(x: 0.5, y: 0.5)),
                               count: LumaRecipe.storedRetouchLimit + 1)
        XCTAssertNil(LumaEditPayload.decode(try adjustmentData(recipe)))
    }

    func testOrdinaryMaskedEditStillDecodes() throws {
        var recipe = LumaRecipe(); recipe.base.exposure = 0.2
        var layer = MaskedLayer(mask: LumaMask(kind: .linearGradient))
        layer.adjustments.exposure = 0.3
        recipe.layers = Array(repeating: layer, count: 40)
        XCTAssertEqual(LumaEditPayload.decode(try adjustmentData(recipe))?.recipe.layers.count, 40)
    }

    func testOversizedPayloadIsIgnored() {
        let data = PHAdjustmentData(formatIdentifier: LumaEditPayload.formatIdentifier,
                                    formatVersion: LumaEditPayload.formatVersion,
                                    data: Data(count: LumaEditPayload.maximumPayloadBytes + 1))
        XCTAssertNil(LumaEditPayload.decode(data))
    }

    func testStyleLabelsAreBounded() throws {
        let payload = LumaEditPayload(recipe: LumaRecipe(base: sampleAdjustments()),
                                      styleIdentifier: String(repeating: "a", count: 5000),
                                      styleTitle: String(repeating: "t", count: 5000))
        let decoded = try XCTUnwrap(LumaEditPayload.decode(try XCTUnwrap(payload.adjustmentData())))
        XCTAssertEqual(decoded.styleTitle?.count, LumaEditPayload.maximumLabelLength)
        XCTAssertEqual(decoded.styleIdentifier?.count, LumaEditPayload.maximumLabelLength)
    }
}
