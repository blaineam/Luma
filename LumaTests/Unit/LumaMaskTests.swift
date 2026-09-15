//
//  LumaMaskTests.swift
//  LumaTests
//
//  The mask model and the recipe that carries masked layers — including
//  the compatibility that keeps every edit written before masks existed
//  re-editable.
//

import XCTest
import Photos
@testable import Luma

final class LumaMaskTests: XCTestCase {

    // MARK: - Mask model

    func testSanitizeClampsAndOrdersTheRange() {
        var mask = LumaMask(kind: .luminanceRange)
        mask.rangeLow = 0.8
        mask.rangeHigh = 0.2
        mask.rangeFeather = 9
        mask.radius = -5
        mask.hue = 400
        mask.minSaturation = 3

        let clean = mask.sanitized()
        XCTAssertEqual(clean.rangeLow, 0.2, accuracy: 1e-5, "an inverted range is swapped, not rejected")
        XCTAssertEqual(clean.rangeHigh, 0.8, accuracy: 1e-5)
        XCTAssertEqual(clean.rangeFeather, 0.5)
        XCTAssertEqual(clean.radius, 0.02)
        XCTAssertEqual(clean.hue, 40, accuracy: 1e-4)
        XCTAssertEqual(clean.minSaturation, 1)
    }

    func testEveryKindHasANameAndSymbol() {
        for kind in MaskKind.allCases {
            XCTAssertFalse(kind.localizedName.isEmpty)
            XCTAssertFalse(kind.symbolName.isEmpty)
        }
    }

    func testKindClassification() {
        XCTAssertTrue(MaskKind.subject.isContentAware)
        XCTAssertTrue(MaskKind.background.isContentAware)
        XCTAssertTrue(MaskKind.people.isContentAware)
        XCTAssertFalse(MaskKind.linearGradient.isContentAware)
        XCTAssertTrue(MaskKind.linearGradient.isGeometric)
        XCTAssertTrue(MaskKind.radialGradient.isGeometric)
        XCTAssertFalse(MaskKind.colorRange.isGeometric)
    }

    func testBackgroundIsTheSubjectMaskInverted() {
        XCTAssertEqual(LumaMask(kind: .background).visionSource, .subject)
        XCTAssertTrue(LumaMask(kind: .background).isInverted)
        XCTAssertEqual(LumaMask(kind: .subject).visionSource, .subject)
        XCTAssertEqual(LumaMask(kind: .people).visionSource, .people)
        XCTAssertNil(LumaMask(kind: .colorRange).visionSource)
    }

    // MARK: - Weights

    func testLuminanceWeightPeaksInsideTheBandAndFallsOutside() {
        var mask = LumaMask(kind: .luminanceRange)
        mask.rangeLow = 0.2
        mask.rangeHigh = 0.6
        mask.rangeFeather = 0.05

        XCTAssertGreaterThan(MaskRenderer.luminanceWeight(0.4, mask: mask), 0.95)
        XCTAssertLessThan(MaskRenderer.luminanceWeight(0.05, mask: mask), 0.05)
        XCTAssertLessThan(MaskRenderer.luminanceWeight(0.9, mask: mask), 0.05)
        // Halfway up the feather, roughly halfway in.
        XCTAssertEqual(MaskRenderer.luminanceWeight(0.2, mask: mask), 0.5, accuracy: 0.1)
    }

    func testColorWeightSelectsItsHueAndIgnoresGreys() {
        var mask = LumaMask(kind: .colorRange)
        mask.hue = 240   // blue
        mask.hueWidth = 40
        mask.minSaturation = 0.1

        XCTAssertGreaterThan(MaskRenderer.colorWeight(red: 0.1, green: 0.15, blue: 0.85, mask: mask), 0.8)
        XCTAssertLessThan(MaskRenderer.colorWeight(red: 0.85, green: 0.15, blue: 0.1, mask: mask), 0.05)
        XCTAssertEqual(MaskRenderer.colorWeight(red: 0.5, green: 0.5, blue: 0.5, mask: mask), 0,
                       "a grey has no hue to match")
    }

    func testColorWeightWrapsAroundRed() {
        var mask = LumaMask(kind: .colorRange)
        mask.hue = 0
        mask.hueWidth = 30
        mask.minSaturation = 0.1
        // 355° is 5° from the centre the short way round.
        let nearlyRed = LumaColorCube.hslToRGB(355, 0.8, 0.5)
        XCTAssertGreaterThan(MaskRenderer.colorWeight(red: nearlyRed.r, green: nearlyRed.g, blue: nearlyRed.b, mask: mask), 0.8)
    }

    // MARK: - Layers and recipes

    private func sampleRecipe() -> LumaRecipe {
        var base = LumaAdjustments()
        base.exposure = 0.4

        var skyAdjustments = LumaAdjustments()
        skyAdjustments.exposure = -0.5
        var sky = MaskedLayer(mask: LumaMask(kind: .linearGradient), adjustments: skyAdjustments)
        sky.name = "Sky"

        var subjectAdjustments = LumaAdjustments()
        subjectAdjustments.warmth = 0.3
        let subject = MaskedLayer(mask: LumaMask(kind: .subject), adjustments: subjectAdjustments, opacity: 0.8)

        return LumaRecipe(base: base, layers: [sky, subject])
    }

    func testARecipeWithOnlyEmptyLayersIsStillIdentity() {
        let recipe = LumaRecipe(base: LumaAdjustments(), layers: [MaskedLayer(mask: LumaMask(kind: .subject))])
        XCTAssertTrue(recipe.isIdentity, "a mask with no adjustments changes nothing")
        XCTAssertTrue(recipe.activeLayers.isEmpty)
    }

    func testDisabledAndTransparentLayersAreSkipped() {
        var recipe = sampleRecipe()
        XCTAssertEqual(recipe.activeLayers.count, 2)
        recipe.layers[0].isEnabled = false
        recipe.layers[1].opacity = 0
        XCTAssertTrue(recipe.activeLayers.isEmpty)
    }

    func testScalingDimsTheLayersToo() {
        let recipe = sampleRecipe()
        let half = recipe.scaled(by: 0.5)
        XCTAssertEqual(half.base.exposure, 0.2, accuracy: 1e-5)
        XCTAssertEqual(half.layers[0].adjustments.exposure, -0.25, accuracy: 1e-5)
        XCTAssertEqual(half.layers[0].opacity, 1, "opacity is the mask, not the strength of the edit")
        XCTAssertTrue(recipe.scaled(by: 0).isIdentity)
    }

    func testLayerIdentityIsStableAcrossScaling() {
        let recipe = sampleRecipe()
        XCTAssertEqual(recipe.scaled(by: 0.5).layers.map(\.id), recipe.layers.map(\.id))
    }

    func testDisplayNameFallsBackToTheKind() {
        let recipe = sampleRecipe()
        XCTAssertEqual(recipe.layers[0].displayName, "Sky")
        XCTAssertEqual(recipe.layers[1].displayName, MaskKind.subject.localizedName)
    }

    func testCodableRoundTrip() throws {
        // One instance: layer ids are freshly generated per call.
        let recipe = sampleRecipe()
        let data = try JSONEncoder().encode(recipe)
        let decoded = try JSONDecoder().decode(LumaRecipe.self, from: data)
        XCTAssertEqual(decoded, recipe)
    }

    func testARecipeWithNoLayersKeyStillDecodes() throws {
        let json = Data(#"{"base":{"exposure":0.25,"brilliance":0,"highlights":0,"shadows":0,"contrast":0,"brightness":0,"blackPoint":0,"whitePoint":0,"saturation":0,"vibrance":0,"warmth":0,"tint":0,"sharpness":0,"definition":0,"noiseReduction":0,"vignette":0,"grain":0,"curves":{"master":{"values":[0,0.25,0.5,0.75,1]},"red":{"values":[0,0.25,0.5,0.75,1]},"green":{"values":[0,0.25,0.5,0.75,1]},"blue":{"values":[0,0.25,0.5,0.75,1]}},"colorMixer":{"bands":[]},"splitToning":{"shadowHue":0,"shadowStrength":0,"highlightHue":0,"highlightStrength":0,"balance":0}}}"#.utf8)
        let decoded = try JSONDecoder().decode(LumaRecipe.self, from: json)
        XCTAssertEqual(decoded.base.exposure, 0.25, accuracy: 1e-5)
        XCTAssertTrue(decoded.layers.isEmpty)
    }

    // MARK: - Payload compatibility

    /// The version-2 payload, exactly as shipped: a bare `adjustments`
    /// object with no `recipe` key. Every edit already in a user's library
    /// looks like this, and all of them must stay re-editable.
    func testVersion2PayloadStillDecodes() throws {
        let legacy = """
        {"adjustments":{"exposure":0.5,"brilliance":0,"highlights":-0.25,"shadows":0,"contrast":0,"brightness":0,"blackPoint":0,"whitePoint":0,"saturation":0,"vibrance":0,"warmth":0.1,"tint":0,"sharpness":0,"definition":0,"noiseReduction":0,"vignette":0,"grain":0,"curves":{"master":{"values":[0,0.25,0.5,0.75,1]},"red":{"values":[0,0.25,0.5,0.75,1]},"green":{"values":[0,0.25,0.5,0.75,1]},"blue":{"values":[0,0.25,0.5,0.75,1]}},"colorMixer":{"bands":[]},"splitToning":{"shadowHue":0,"shadowStrength":0,"highlightHue":0,"highlightStrength":0,"balance":0}},"intensity":65,"styleTitle":"Golden Hour","createdAt":"2026-01-01T00:00:00Z"}
        """
        let data = PHAdjustmentData(formatIdentifier: LumaEditPayload.formatIdentifier,
                                    formatVersion: "2",
                                    data: Data(legacy.utf8))
        XCTAssertTrue(LumaEditPayload.canDecode(data))

        let payload = try XCTUnwrap(LumaEditPayload.decode(data))
        XCTAssertEqual(payload.recipe.base.exposure, 0.5, accuracy: 1e-5)
        XCTAssertEqual(payload.recipe.base.highlights, -0.25, accuracy: 1e-5)
        XCTAssertEqual(payload.intensity, 65, accuracy: 1e-5)
        XCTAssertEqual(payload.styleTitle, "Golden Hour")
        XCTAssertTrue(payload.recipe.layers.isEmpty)
    }

    func testCurrentPayloadCarriesLayers() throws {
        let payload = LumaEditPayload(recipe: sampleRecipe(), intensity: 90)
        let data = try XCTUnwrap(payload.adjustmentData())
        XCTAssertEqual(data.formatVersion, "3")

        let decoded = try XCTUnwrap(LumaEditPayload.decode(data))
        XCTAssertEqual(decoded.recipe.layers.count, 2)
        XCTAssertEqual(decoded.recipe.layers[0].name, "Sky")
        XCTAssertEqual(decoded.recipe.layers[1].mask.kind, .subject)
        XCTAssertEqual(decoded.recipe.layers[1].opacity, 0.8, accuracy: 1e-5)
    }

    func testEffectiveRecipeScalesEverything() {
        let payload = LumaEditPayload(recipe: sampleRecipe(), intensity: 50)
        XCTAssertEqual(payload.effectiveRecipe.base.exposure, 0.2, accuracy: 1e-5)
        XCTAssertEqual(payload.effectiveRecipe.layers[0].adjustments.exposure, -0.25, accuracy: 1e-5)
        XCTAssertEqual(payload.effectiveAdjustments, payload.effectiveRecipe.base)
    }
}
