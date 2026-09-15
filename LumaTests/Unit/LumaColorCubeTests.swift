//
//  LumaColorCubeTests.swift
//  LumaTests
//
//  The colour-mixer / split-toning cube.
//

import XCTest
@testable import Luma

final class LumaColorCubeTests: XCTestCase {

    func testBandWeightsFormAPartitionOfUnity() {
        for degrees in stride(from: 0, to: 360, by: 3) {
            let weights = LumaColorCube.bandWeights(forHueDegrees: Float(degrees))
            XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-4, "hue \(degrees) did not distribute cleanly")
            XCTAssertFalse(weights.contains { $0 < 0 })
        }
    }

    func testBandWeightsPeakOnTheirOwnCentre() {
        for band in HueBand.allCases {
            let weights = LumaColorCube.bandWeights(forHueDegrees: band.centerDegrees)
            XCTAssertEqual(weights[band.rawValue], 1, accuracy: 1e-4)
        }
    }

    func testHueWrapsAroundTheEnds() {
        let justBelowRed = LumaColorCube.bandWeights(forHueDegrees: 359)
        XCTAssertGreaterThan(justBelowRed[HueBand.red.rawValue], 0.9)
        XCTAssertGreaterThan(justBelowRed[HueBand.magenta.rawValue], 0)
    }

    func testHSLRoundTrips() {
        let samples: [(Float, Float, Float)] = [
            (0, 0, 0), (1, 1, 1), (0.5, 0.5, 0.5),
            (1, 0, 0), (0, 1, 0), (0, 0, 1),
            (0.9, 0.4, 0.1), (0.2, 0.55, 0.8), (0.33, 0.33, 0.66),
        ]
        for (r, g, b) in samples {
            let hsl = LumaColorCube.rgbToHSL(r, g, b)
            let back = LumaColorCube.hslToRGB(hsl.h, hsl.s, hsl.l)
            XCTAssertEqual(back.r, r, accuracy: 1e-4)
            XCTAssertEqual(back.g, g, accuracy: 1e-4)
            XCTAssertEqual(back.b, b, accuracy: 1e-4)
        }
    }

    func testNoCubeIsBuiltWhenThereIsNothingToDo() {
        XCTAssertNil(LumaColorCube.data(for: .identity))
        var a = LumaAdjustments()
        a.exposure = 1
        XCTAssertNil(LumaColorCube.data(for: a), "tonal work is not the cube's job")
    }

    func testCubeHasTheExpectedShape() {
        var a = LumaAdjustments()
        a.colorMixer[.blue] = ColorMixerBand(saturation: 0.5)
        let data = LumaColorCube.data(for: a)
        let n = LumaColorCube.dimension
        XCTAssertEqual(data?.count, n * n * n * 4 * MemoryLayout<Float>.size)
    }

    func testSaturatingOneBandLeavesOtherHuesAlone() {
        var mixer = ColorMixer()
        mixer[.blue] = ColorMixerBand(saturation: 0.8)

        let blue = LumaColorCube.transform(r: 0.15, g: 0.25, b: 0.8, mixer: mixer, toning: SplitToning())
        let blueSaturation = LumaColorCube.rgbToHSL(blue.0, blue.1, blue.2).s
        let originalBlueSaturation = LumaColorCube.rgbToHSL(0.15, 0.25, 0.8).s
        XCTAssertGreaterThan(blueSaturation, originalBlueSaturation)

        let red = LumaColorCube.transform(r: 0.8, g: 0.15, b: 0.15, mixer: mixer, toning: SplitToning())
        XCTAssertEqual(red.0, 0.8, accuracy: 0.01)
        XCTAssertEqual(red.1, 0.15, accuracy: 0.01)
        XCTAssertEqual(red.2, 0.15, accuracy: 0.01)
    }

    func testGreysAreImmuneToTheMixer() {
        var mixer = ColorMixer()
        for band in HueBand.allCases {
            mixer[band] = ColorMixerBand(hue: 1, saturation: 1, luminance: 1)
        }
        let grey = LumaColorCube.transform(r: 0.5, g: 0.5, b: 0.5, mixer: mixer, toning: SplitToning())
        XCTAssertEqual(grey.0, 0.5, accuracy: 1e-3)
        XCTAssertEqual(grey.1, 0.5, accuracy: 1e-3)
        XCTAssertEqual(grey.2, 0.5, accuracy: 1e-3)
    }

    func testSplitToningPushesShadowsAndHighlightsApart() {
        var toning = SplitToning()
        toning.shadowHue = 240      // blue shadows
        toning.shadowStrength = 1
        toning.highlightHue = 40    // warm highlights
        toning.highlightStrength = 1

        let shadow = LumaColorCube.transform(r: 0.08, g: 0.08, b: 0.08, mixer: ColorMixer(), toning: toning)
        XCTAssertGreaterThan(shadow.2, shadow.0, "shadows should pick up the blue")

        let highlight = LumaColorCube.transform(r: 0.92, g: 0.92, b: 0.92, mixer: ColorMixer(), toning: toning)
        XCTAssertGreaterThan(highlight.0, highlight.2, "highlights should pick up the warmth")
    }

    func testTransformStaysInRange() {
        var mixer = ColorMixer()
        for band in HueBand.allCases {
            mixer[band] = ColorMixerBand(hue: -1, saturation: 1, luminance: 1)
        }
        var toning = SplitToning()
        toning.shadowStrength = 1
        toning.highlightStrength = 1
        toning.highlightHue = 180

        for step in 0...8 {
            let v = Float(step) / 8
            let out = LumaColorCube.transform(r: v, g: 1 - v, b: 0.5, mixer: mixer, toning: toning)
            for channel in [out.0, out.1, out.2] {
                XCTAssertGreaterThanOrEqual(channel, 0)
                XCTAssertLessThanOrEqual(channel, 1)
            }
        }
    }
}
