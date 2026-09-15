//
//  LumaAdjustmentsTests.swift
//  LumaTests
//
//  The adjustment model: ranges, scaling toward identity, and the curve
//  interpolant everything else is built on.
//

import XCTest
@testable import Luma

final class LumaAdjustmentsTests: XCTestCase {

    func testIdentityHasNoChangedSliders() {
        XCTAssertTrue(LumaAdjustments.identity.isIdentity)
        XCTAssertEqual(LumaAdjustments.identity.changedSliderCount, 0)
    }

    func testSanitizeClampsEveryScalarIntoRange() {
        var a = LumaAdjustments()
        a.exposure = 42
        a.shadows = -17
        a.sharpness = 5
        a.noiseReduction = -3
        a.contrast = .nan
        a.vignette = .infinity

        let clean = a.sanitized()
        XCTAssertEqual(clean.exposure, 1)
        XCTAssertEqual(clean.shadows, -1)
        XCTAssertEqual(clean.sharpness, 1)
        XCTAssertEqual(clean.noiseReduction, 0, "unipolar sliders floor at zero")
        XCTAssertEqual(clean.contrast, 0, "a NaN must never reach the renderer")
        XCTAssertEqual(clean.vignette, 0, "a non-finite value becomes neutral, not maximal")
    }

    func testSanitizeWrapsSplitToningHues() {
        var a = LumaAdjustments()
        a.splitToning.shadowHue = 400
        a.splitToning.highlightHue = -30
        a.splitToning.shadowStrength = 9

        let clean = a.sanitized()
        XCTAssertEqual(clean.splitToning.shadowHue, 40, accuracy: 0.001)
        XCTAssertEqual(clean.splitToning.highlightHue, 330, accuracy: 0.001)
        XCTAssertEqual(clean.splitToning.shadowStrength, 1)
    }

    func testScalingToZeroYieldsTheIdentity() {
        var a = LumaAdjustments()
        a.exposure = 0.8
        a.saturation = -0.4
        a.curves.master = ToneCurvePoints(values: [0.1, 0.3, 0.6, 0.8, 0.95])
        a.colorMixer[.blue] = ColorMixerBand(hue: 0.5, saturation: -0.3, luminance: 0.2)
        a.splitToning.shadowStrength = 0.6

        let none = a.scaled(by: 0)
        XCTAssertEqual(none.exposure, 0)
        XCTAssertEqual(none.saturation, 0)
        XCTAssertTrue(none.curves.isIdentity)
        XCTAssertTrue(none.colorMixer.isIdentity)
        XCTAssertTrue(none.splitToning.isIdentity)
    }

    func testScalingIsProportional() {
        var a = LumaAdjustments()
        a.exposure = 0.8
        a.highlights = -0.6
        let half = a.scaled(by: 0.5)
        XCTAssertEqual(half.exposure, 0.4, accuracy: 1e-6)
        XCTAssertEqual(half.highlights, -0.3, accuracy: 1e-6)
    }

    func testScaledByOneIsUnchanged() {
        var a = LumaAdjustments()
        a.exposure = 0.3
        a.curves.red = ToneCurvePoints(values: [0, 0.3, 0.5, 0.7, 1])
        XCTAssertEqual(a.scaled(by: 1), a)
    }

    // MARK: - Tone curve

    func testIdentityCurveIsTheIdentityFunction() {
        let curve = ToneCurvePoints()
        for step in 0...20 {
            let x = Float(step) / 20
            XCTAssertEqual(curve.value(at: x), x, accuracy: 0.002)
        }
    }

    func testCurveIsMonotonicForMonotonicControlPoints() {
        let curve = ToneCurvePoints(values: [0, 0.05, 0.5, 0.95, 1])
        var previous = curve.value(at: 0)
        for step in 1...100 {
            let value = curve.value(at: Float(step) / 100)
            XCTAssertGreaterThanOrEqual(value + 1e-5, previous, "a curve that folds back would posterize")
            previous = value
        }
    }

    func testCurvePassesThroughItsControlPoints() {
        let values: [Float] = [0.1, 0.2, 0.55, 0.7, 0.9]
        let curve = ToneCurvePoints(values: values)
        for (index, expected) in values.enumerated() {
            XCTAssertEqual(curve.value(at: Float(index) * 0.25), expected, accuracy: 1e-4)
        }
    }

    func testCurveRejectsWrongPointCounts() {
        XCTAssertEqual(ToneCurvePoints(values: [0, 1]).values, ToneCurvePoints.identityValues)
    }

    func testCodableRoundTrip() throws {
        var a = LumaAdjustments()
        a.exposure = 0.42
        a.warmth = -0.2
        a.curves.blue = ToneCurvePoints(values: [0.05, 0.25, 0.5, 0.75, 1])
        a.colorMixer[.orange] = ColorMixerBand(hue: -0.2, saturation: 0.4, luminance: 0.1)
        a.splitToning.highlightHue = 42
        a.splitToning.highlightStrength = 0.3

        let data = try JSONEncoder().encode(a)
        let decoded = try JSONDecoder().decode(LumaAdjustments.self, from: data)
        XCTAssertEqual(decoded, a)
    }

    func testSliderTableCoversEveryGroupAndIsUnique() {
        let ids = LumaAdjustments.sliders.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "slider ids are used as identity in the UI")
        for group in LumaAdjustments.Group.allCases {
            XCTAssertFalse(LumaAdjustments.sliders(in: group).isEmpty)
        }
    }

    func testChangedSliderCountTracksEdits() {
        var a = LumaAdjustments()
        a.exposure = 0.2
        a.vibrance = -0.4
        XCTAssertEqual(a.changedSliderCount, 2)
    }
}
