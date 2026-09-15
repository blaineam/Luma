//
//  LensCorrectionTests.swift
//  LumaTests
//
//  Lens distortion, chromatic aberration and defringe.
//

import XCTest
import CoreImage
@testable import Luma

final class LensCorrectionTests: XCTestCase {

    private var renderer: LumaRenderer!
    private var context: CIContext!

    override func setUp() {
        super.setUp()
        context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) as Any])
        renderer = LumaRenderer(context: context)
    }

    override func tearDown() {
        renderer = nil
        context = nil
        super.tearDown()
    }

    private func sample(_ image: CIImage, x: Int, y: Int) -> (r: Float, g: Float, b: Float, a: Float) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixel.withUnsafeMutableBytes { raw in
            context.render(image, toBitmap: raw.baseAddress!, rowBytes: 4,
                           bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8, colorSpace: space)
        }
        return (Float(pixel[0]) / 255, Float(pixel[1]) / 255, Float(pixel[2]) / 255, Float(pixel[3]) / 255)
    }

    /// A grid: thin white lines on black, so a warp is visible as lines
    /// moving rather than as a change in overall brightness.
    private func grid(size: Int = 120) -> CIImage {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let onLine = x % 20 == 0 || y % 20 == 0
                let offset = (y * size + x) * 4
                let value: UInt8 = onLine ? 255 : 0
                pixels[offset] = value
                pixels[offset + 1] = value
                pixels[offset + 2] = value
                pixels[offset + 3] = 255
            }
        }
        return CIImage(bitmapData: Data(pixels), bytesPerRow: size * 4,
                       size: CGSize(width: size, height: size), format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    // MARK: - Distortion

    /// If the kernel does not load there is no distortion at all, and every
    /// assertion below would pass vacuously. This is the one that would not.
    func testTheDistortionKernelLoads() {
        XCTAssertTrue(LensDistortion.isAvailable,
                      "the Core Image kernel did not load: \(LensDistortion.loadFailure ?? "no reason recorded")")
    }

    func testDistortionIsIdentityAtZero() {
        var geometry = LumaGeometry()
        geometry.distortion = 0
        let input = grid()
        XCTAssertEqual(GeometryRenderer.apply(geometry, to: input).extent, input.extent)
    }

    func testDistortionKeepsTheFrameFilledAndItsSize() {
        for amount in [Float(-1), -0.5, 0.5, 1] {
            var geometry = LumaGeometry()
            geometry.distortion = amount
            let output = GeometryRenderer.apply(geometry, to: grid())
            XCTAssertEqual(output.extent.width, 120, accuracy: 1)
            XCTAssertEqual(output.extent.height, 120, accuracy: 1)
            for corner in [(1, 1), (118, 1), (1, 118), (118, 118)] {
                XCTAssertGreaterThan(sample(output, x: corner.0, y: corner.1).a, 0.99,
                                     "transparent corner at \(corner) with distortion \(amount)")
            }
        }
    }

    /// The centre is the fixed point of a radial correction — the r³ term is
    /// zero there, which is why a lens is straightest dead centre and why a
    /// correction must leave it exactly alone.
    func testDistortionLeavesTheCentreAlone() {
        let input = grid()
        var geometry = LumaGeometry()
        geometry.distortion = 1
        let output = GeometryRenderer.apply(geometry, to: input)
        XCTAssertEqual(sample(output, x: 60, y: 60).r, sample(input, x: 60, y: 60).r, accuracy: 0.05)
    }

    func testDistortionMovesTheOuterGridLines() {
        let input = grid()
        for amount in [Float(1), -1] {
            var geometry = LumaGeometry()
            geometry.distortion = amount
            let output = GeometryRenderer.apply(geometry, to: input)
            var moved = false
            for x in 85..<118 where abs(sample(output, x: x, y: 60).r - sample(input, x: x, y: 60).r) > 0.3 {
                moved = true
                break
            }
            XCTAssertTrue(moved, "distortion \(amount) did not move the outer grid lines")
        }
    }

    /// Positive and negative have to be opposite corrections, not two
    /// flavours of the same one.
    func testThePositiveAndNegativeDirectionsDisagree() {
        var positive = LumaGeometry()
        positive.distortion = 1
        var negative = LumaGeometry()
        negative.distortion = -1

        let a = GeometryRenderer.apply(positive, to: grid())
        let b = GeometryRenderer.apply(negative, to: grid())

        var differ = false
        for x in 80..<118 where abs(sample(a, x: x, y: 60).r - sample(b, x: x, y: 60).r) > 0.3 {
            differ = true
            break
        }
        XCTAssertTrue(differ, "the two directions produced the same picture")
    }

    func testDistortionIsPartOfTheFramingAndSurvivesIntensity() {
        var geometry = LumaGeometry()
        geometry.distortion = 0.5
        let recipe = LumaRecipe(geometry: geometry)
        XCTAssertEqual(recipe.scaled(by: 0.25).geometry.distortion, 0.5,
                       "a lens correction is a correction, not an effect to fade")
        XCTAssertFalse(recipe.isIdentity)
    }

    // MARK: - Chromatic aberration

    func testChromaticAberrationIsIdentityAtZero() {
        var a = LumaAdjustments()
        a.chromaticAberration = 0
        let input = grid()
        let output = renderer.apply(a, to: input)
        XCTAssertEqual(sample(output, x: 60, y: 60).r, sample(input, x: 60, y: 60).r, accuracy: 0.02)
    }

    func testChromaticAberrationSeparatesTheChannelsAtTheEdgeNotTheCentre() {
        var a = LumaAdjustments()
        a.chromaticAberration = 1
        let output = renderer.apply(a, to: grid())

        // Dead centre is the fixed point of a scale about the centre.
        let middle = sample(output, x: 60, y: 60)
        XCTAssertEqual(middle.r, middle.b, accuracy: 0.08, "the centre cannot shift under a centred rescale")

        // Somewhere near an outer edge the channels should now differ.
        var separated = false
        for x in 100..<119 where abs(sample(output, x: x, y: 60).r - sample(output, x: x, y: 60).b) > 0.15 {
            separated = true
            break
        }
        XCTAssertTrue(separated, "the correction has to actually move red against blue out at the edge")
    }

    func testChromaticAberrationKeepsTheFrameSize() {
        var a = LumaAdjustments()
        a.chromaticAberration = -1
        let input = grid()
        XCTAssertEqual(renderer.apply(a, to: input).extent, input.extent)
    }

    // MARK: - Defringe

    func testDefringeDesaturatesFringeColoursOnly() throws {
        XCTAssertNil(LumaColorCube.defringeCube(amount: 0), "no work, no cube")
        XCTAssertNotNil(LumaColorCube.defringeCube(amount: 0.5))

        let violet = CIImage(color: CIColor(red: 0.55, green: 0.2, blue: 0.9))
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let orange = CIImage(color: CIColor(red: 0.9, green: 0.5, blue: 0.1))
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))

        var a = LumaAdjustments()
        a.defringe = 1

        let violetAfter = sample(renderer.apply(a, to: violet), x: 8, y: 8)
        let violetSaturation = LumaColorCube.rgbToHSL(violetAfter.r, violetAfter.g, violetAfter.b).s
        XCTAssertLessThan(violetSaturation, 0.3, "violet is a fringe colour and should lose its saturation")

        let orangeAfter = sample(renderer.apply(a, to: orange), x: 8, y: 8)
        let orangeSaturation = LumaColorCube.rgbToHSL(orangeAfter.r, orangeAfter.g, orangeAfter.b).s
        XCTAssertGreaterThan(orangeSaturation, 0.6,
                             "a picture of something orange must not pay for a lens's behaviour at an edge")
    }

    func testTheNewSlidersRoundTripThroughACodedRecipe() throws {
        var a = LumaAdjustments()
        a.chromaticAberration = -0.4
        a.defringe = 0.7
        var geometry = LumaGeometry()
        geometry.distortion = 0.25
        let recipe = LumaRecipe(geometry: geometry, base: a)
        let decoded = try JSONDecoder().decode(LumaRecipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(decoded.base.chromaticAberration, -0.4, accuracy: 1e-5)
        XCTAssertEqual(decoded.base.defringe, 0.7, accuracy: 1e-5)
        XCTAssertEqual(decoded.geometry.distortion, 0.25, accuracy: 1e-5)
    }
}
