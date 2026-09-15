//
//  LumaToneMapTests.swift
//  LumaTests
//
//  The tonal transfer function — the piece the preview, the saved render
//  and the solver all have to agree on.
//

import XCTest
@testable import Luma

final class LumaToneMapTests: XCTestCase {

    private let identityCurve = ToneCurvePoints()

    private func map(_ value: Float, _ configure: (inout LumaAdjustments) -> Void) -> Float {
        var a = LumaAdjustments()
        configure(&a)
        return LumaToneMap.map(value, with: a, channelCurve: identityCurve)
    }

    func testIdentityAdjustmentsLeaveValuesAlone() {
        for step in 0...20 {
            let x = Float(step) / 20
            XCTAssertEqual(map(x) { _ in }, x, accuracy: 1e-5)
        }
    }

    func testSRGBTransferRoundTrips() {
        for step in 0...20 {
            let x = Float(step) / 20
            let roundTripped = LumaToneMap.linearToSRGB(LumaToneMap.srgbToLinear(x))
            XCTAssertEqual(roundTripped, x, accuracy: 1e-4)
        }
    }

    func testExposureIsOneStopPerThirdOfTheSlider() {
        // +1/3 of the slider is +1 EV: mid-grey should double in linear light.
        let mapped = map(0.5) { $0.exposure = 1.0 / 3.0 }
        let expected = LumaToneMap.linearToSRGB(LumaToneMap.srgbToLinear(0.5) * 2)
        XCTAssertEqual(mapped, expected, accuracy: 1e-4)
    }

    func testEveryTonalSliderKeepsTheFunctionMonotonic() {
        let configurations: [(String, (inout LumaAdjustments) -> Void)] = [
            ("exposure+", { $0.exposure = 0.6 }),
            ("exposure-", { $0.exposure = -0.6 }),
            ("contrast+", { $0.contrast = 1 }),
            ("contrast-", { $0.contrast = -1 }),
            ("blacks+", { $0.blackPoint = 1 }),
            ("blacks-", { $0.blackPoint = -1 }),
            ("whites+", { $0.whitePoint = 1 }),
            ("shadows+", { $0.shadows = 1 }),
            ("shadows-", { $0.shadows = -1 }),
            ("highlights-", { $0.highlights = -1 }),
            ("brilliance+", { $0.brilliance = 1 }),
            ("brightness+", { $0.brightness = 1 }),
            ("everything", {
                $0.exposure = 0.4; $0.contrast = 0.5; $0.shadows = 0.7
                $0.highlights = -0.6; $0.blackPoint = 0.3; $0.whitePoint = 0.2
                $0.brilliance = 0.5; $0.brightness = -0.3
            }),
        ]
        for (name, configure) in configurations {
            var previous = map(0, configure)
            for step in 1...128 {
                let value = map(Float(step) / 128, configure)
                XCTAssertGreaterThanOrEqual(value + 1e-4, previous, "\(name) made the tone response fold back")
                previous = value
            }
        }
    }

    func testOutputAlwaysStaysInRange() {
        var a = LumaAdjustments()
        a.exposure = 1
        a.contrast = 1
        a.brilliance = 1
        a.whitePoint = 1
        a.brightness = 1
        for step in 0...64 {
            let value = LumaToneMap.map(Float(step) / 64, with: a, channelCurve: identityCurve)
            XCTAssertGreaterThanOrEqual(value, 0)
            XCTAssertLessThanOrEqual(value, 1)
        }
    }

    func testContrastWidensAndFlattensTheMidRange() {
        let widened = map(0.8) { $0.contrast = 1 } - map(0.2) { $0.contrast = 1 }
        let flattened = map(0.8) { $0.contrast = -1 } - map(0.2) { $0.contrast = -1 }
        XCTAssertGreaterThan(widened, 0.6 - 0.001)
        XCTAssertLessThan(flattened, 0.6)
    }

    func testShadowsLiftTheBottomWithoutMovingTheTop() {
        XCTAssertGreaterThan(map(0.1) { $0.shadows = 1 }, 0.1)
        XCTAssertEqual(map(0.95) { $0.shadows = 1 }, 0.95, accuracy: 0.03)
    }

    func testHighlightRecoveryPullsTheTopWithoutMovingTheBottom() {
        XCTAssertLessThan(map(0.9) { $0.highlights = -1 }, 0.9)
        XCTAssertEqual(map(0.05) { $0.highlights = -1 }, 0.05, accuracy: 0.03)
    }

    func testBlackPointDeepensBlacks() {
        XCTAssertLessThan(map(0.15) { $0.blackPoint = 0.5 }, 0.15)
        XCTAssertGreaterThan(map(0.0) { $0.blackPoint = -0.5 }, 0.0)
    }

    func testIsIdentityIgnoresNonTonalSliders() {
        var a = LumaAdjustments()
        a.saturation = 1
        a.warmth = -1
        a.sharpness = 1
        XCTAssertTrue(LumaToneMap.isIdentity(a), "colour and detail are separate passes")
        a.contrast = 0.1
        XCTAssertFalse(LumaToneMap.isIdentity(a))
    }

    func testCurvesDataMatchesTheTransferFunction() {
        var a = LumaAdjustments()
        a.exposure = 0.2
        a.contrast = 0.4
        a.curves.red = ToneCurvePoints(values: [0, 0.3, 0.5, 0.7, 1])

        let data = LumaToneMap.curvesData(for: a)
        XCTAssertEqual(data.count, LumaToneMap.tableSize * 3 * MemoryLayout<Float>.size)

        let table = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        for index in stride(from: 0, to: LumaToneMap.tableSize, by: 17) {
            let x = Float(index) / Float(LumaToneMap.tableSize - 1)
            XCTAssertEqual(table[index * 3 + 0], LumaToneMap.map(x, with: a, channelCurve: a.curves.red), accuracy: 1e-6)
            XCTAssertEqual(table[index * 3 + 1], LumaToneMap.map(x, with: a, channelCurve: a.curves.green), accuracy: 1e-6)
            XCTAssertEqual(table[index * 3 + 2], LumaToneMap.map(x, with: a, channelCurve: a.curves.blue), accuracy: 1e-6)
        }
    }
}
