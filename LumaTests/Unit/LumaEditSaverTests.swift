//
//  LumaEditSaverTests.swift
//  LumaTests
//
//  The recipe mirror LumaEditSaver writes beside every saved edit, and the
//  reader the previous-edits wall uses to get the sliders back. The write
//  shape and the read are tested together, because a mirror written in one
//  shape and read in another fails silently: the wall just shows identity
//  sliders on every reopened edit.
//

import XCTest
@testable import Luma

final class LumaEditSaverTests: XCTestCase {

    private func richRecipe() -> LumaRecipe {
        var base = LumaAdjustments()
        base.exposure = 0.4
        base.contrast = -0.2
        base.vibrance = 0.3
        var geometry = LumaGeometry()
        geometry.straighten = 3
        var layer = MaskedLayer(mask: LumaMask(kind: .radialGradient))
        layer.name = "Face"
        layer.adjustments.exposure = 0.25
        let spot = HealSpot(center: NormalizedPoint(x: 0.3, y: 0.6), radius: 0.05)
        return LumaRecipe(geometry: geometry, base: base, layers: [layer], retouch: [spot])
    }

    // MARK: - Write shape

    func testTheMirrorCarriesTheLinksTheWallReadsAndTheWholeRecipe() throws {
        let payload = LumaEditPayload(recipe: richRecipe(), styleIdentifier: "CLOUD-STYLE",
                                      styleTitle: "Sunset", intensity: 65)
        let metadata = LumaEditSaver.metadata(for: payload, originalAssetId: "CLOUD-ORIGINAL")

        XCTAssertEqual(metadata["LumaStyleAssetId"] as? String, "CLOUD-STYLE")
        XCTAssertEqual(metadata["LumaIntensity"] as? String, "65.0")
        XCTAssertEqual(metadata["LumaOriginalAssetId"] as? String, "CLOUD-ORIGINAL")
        let json = try XCTUnwrap(metadata[LumaEditSaver.recipeMetadataKey] as? String)
        XCTAssertTrue(json.contains("layers"), "version 3 mirrors the masked layers")
        // The dictionary must be property-list storable: KVS stores nothing else.
        XCTAssertTrue(PropertyListSerialization.propertyList(metadata, isValidFor: .binary))
    }

    func testMissingLinksAreStoredAsEmptyStrings() {
        let metadata = LumaEditSaver.metadata(for: LumaEditPayload(recipe: .identity), originalAssetId: nil)
        XCTAssertEqual(metadata["LumaStyleAssetId"] as? String, "")
        XCTAssertEqual(metadata["LumaOriginalAssetId"] as? String, "")
    }

    // MARK: - Round trip

    func testAVersion3RecipeWithLayersAndRetouchRoundTrips() throws {
        let recipe = richRecipe()
        let metadata = LumaEditSaver.metadata(for: LumaEditPayload(recipe: recipe), originalAssetId: nil)
        let decoded = try XCTUnwrap(LumaEditSaver.recipe(from: metadata))
        XCTAssertEqual(decoded, recipe.sanitized())
        XCTAssertEqual(decoded.layers.count, 1)
        XCTAssertEqual(decoded.layers.first?.name, "Face")
        XCTAssertEqual(decoded.retouch.count, 1)
        XCTAssertEqual(decoded.geometry.straighten, 3, accuracy: 0.0001)
    }

    /// Survives the encrypted store too, not just the in-memory dictionary.
    func testTheMirrorSurvivesEncryptionAndStillDecodes() throws {
        let key = CryptoKitKey.make()
        let manager = PhotoLibraryManager(metadataStore: InMemoryKeyValueStore(), encryptionKey: { key })
        let recipe = richRecipe()
        let metadata = LumaEditSaver.metadata(for: LumaEditPayload(recipe: recipe, intensity: 40), originalAssetId: nil)
        let back = try XCTUnwrap(manager.decryptMetadata(try XCTUnwrap(manager.encryptMetadata(metadata))))
        XCTAssertEqual(LumaEditSaver.recipe(from: back), recipe.sanitized())
    }

    // MARK: - Version 2

    func testAVersion2BareAdjustmentsMirrorStillDecodes() throws {
        var adjustments = LumaAdjustments()
        adjustments.exposure = 0.5
        adjustments.warmth = -0.25
        let json = try XCTUnwrap(String(data: try JSONEncoder().encode(adjustments), encoding: .utf8))
        let decoded = try XCTUnwrap(LumaEditSaver.recipe(from: [LumaEditSaver.adjustmentsMetadataKey: json]))
        XCTAssertEqual(decoded, LumaRecipe(base: adjustments))
        XCTAssertTrue(decoded.layers.isEmpty)
    }

    func testVersion3WinsWhenBothMirrorsArePresent() throws {
        var old = LumaAdjustments()
        old.exposure = -0.9
        let oldJSON = try XCTUnwrap(String(data: try JSONEncoder().encode(old), encoding: .utf8))
        var metadata = LumaEditSaver.metadata(for: LumaEditPayload(recipe: richRecipe()), originalAssetId: nil)
        metadata[LumaEditSaver.adjustmentsMetadataKey] = oldJSON

        let decoded = try XCTUnwrap(LumaEditSaver.recipe(from: metadata))
        XCTAssertEqual(decoded.base.exposure, 0.4, accuracy: 0.0001)
        XCTAssertEqual(decoded.layers.count, 1)
    }

    func testAnUnreadableVersion3FallsBackToVersion2() throws {
        var adjustments = LumaAdjustments()
        adjustments.contrast = 0.3
        let json = try XCTUnwrap(String(data: try JSONEncoder().encode(adjustments), encoding: .utf8))
        let decoded = LumaEditSaver.recipe(from: [LumaEditSaver.recipeMetadataKey: "{broken",
                                                  LumaEditSaver.adjustmentsMetadataKey: json])
        XCTAssertEqual(decoded, LumaRecipe(base: adjustments))
    }

    // MARK: - Hostile input

    func testOutOfRangeValuesComeBackSanitized() throws {
        let decoded = try XCTUnwrap(LumaEditSaver.recipe(from: [
            LumaEditSaver.recipeMetadataKey: #"{"base":{"exposure":40,"contrast":-12,"vignette":7}}"#
        ]))
        XCTAssertLessThanOrEqual(decoded.base.exposure, 1)
        XCTAssertGreaterThanOrEqual(decoded.base.contrast, -1)
        XCTAssertLessThanOrEqual(decoded.base.vignette, 1)
        XCTAssertEqual(decoded, decoded.sanitized(), "what comes back is already sanitized")

        let legacy = try XCTUnwrap(LumaEditSaver.recipe(from: [
            LumaEditSaver.adjustmentsMetadataKey: #"{"exposure":-30}"#
        ]))
        XCTAssertGreaterThanOrEqual(legacy.base.exposure, -1)
    }

    func testGarbageOrMissingKeysGiveNil() {
        XCTAssertNil(LumaEditSaver.recipe(from: [:]))
        XCTAssertNil(LumaEditSaver.recipe(from: ["LumaStyleAssetId": "x", "LumaIntensity": "70"]))
        XCTAssertNil(LumaEditSaver.recipe(from: [LumaEditSaver.recipeMetadataKey: "not json"]))
        XCTAssertNil(LumaEditSaver.recipe(from: [LumaEditSaver.recipeMetadataKey: 42]))
        XCTAssertNil(LumaEditSaver.recipe(from: [LumaEditSaver.adjustmentsMetadataKey: "[1,2,3]"]))
    }
}

import CryptoKit

/// A fresh AES key, without dragging CryptoKit into every test's imports.
enum CryptoKitKey {
    static func make() -> SymmetricKey { SymmetricKey(size: .bits256) }
}
