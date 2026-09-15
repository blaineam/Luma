//
//  RegionStyleMatchTests.swift
//  LumaTests
//
//  Matching a style inside a mask: the signature has to describe only the
//  masked pixels, and the fit has to land there and nowhere else.
//

import XCTest
import UIKit
@testable import Luma

final class RegionStyleMatchTests: XCTestCase {

    // MARK: - Weighted signatures

    /// 100 pixels: the first half black, the second half white.
    private func splitBuffer() -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 100 * 4)
        for i in 0..<100 {
            let value: UInt8 = i < 50 ? 0 : 255
            pixels[i * 4 + 0] = value
            pixels[i * 4 + 1] = value
            pixels[i * 4 + 2] = value
            pixels[i * 4 + 3] = 255
        }
        return pixels
    }

    func testUniformWeightsMatchTheUnweightedSignature() throws {
        let pixels = splitBuffer()
        let plain = try XCTUnwrap(ImageSignature.make(rgba: pixels, pixelCount: 100))
        let weighted = try XCTUnwrap(ImageSignature.make(rgba: pixels, pixelCount: 100,
                                                         weights: [Float](repeating: 1, count: 100)))
        XCTAssertEqual(plain.meanLuminance, weighted.meanLuminance, accuracy: 1e-5)
        XCTAssertEqual(plain.luminanceHistogram, weighted.luminanceHistogram)
    }

    func testWeightsRestrictTheSignatureToTheMaskedPixels() throws {
        let pixels = splitBuffer()
        var darkOnly = [Float](repeating: 0, count: 100)
        for i in 0..<50 { darkOnly[i] = 1 }
        var brightOnly = [Float](repeating: 0, count: 100)
        for i in 50..<100 { brightOnly[i] = 1 }

        let dark = try XCTUnwrap(ImageSignature.make(rgba: pixels, pixelCount: 100, weights: darkOnly))
        let bright = try XCTUnwrap(ImageSignature.make(rgba: pixels, pixelCount: 100, weights: brightOnly))

        XCTAssertEqual(dark.meanLuminance, 0, accuracy: 0.02)
        XCTAssertEqual(bright.meanLuminance, 1, accuracy: 0.02)
        XCTAssertEqual(dark.luminanceHistogram.reduce(0, +), 1, accuracy: 1e-3,
                       "a weighted histogram is still normalized")
    }

    func testPartialWeightsCountPartially() throws {
        let pixels = splitBuffer()
        var weights = [Float](repeating: 0, count: 100)
        for i in 0..<50 { weights[i] = 1 }       // all the black
        for i in 50..<100 { weights[i] = 0.5 }   // half the white
        let signature = try XCTUnwrap(ImageSignature.make(rgba: pixels, pixelCount: 100, weights: weights))
        // 50 black at 1.0 and 50 white at 0.5 → a third of the mass is white.
        XCTAssertEqual(signature.meanLuminance, 1.0 / 3.0, accuracy: 0.03)
    }

    func testAnEmptyMaskProducesNoSignature() {
        XCTAssertNil(ImageSignature.make(rgba: splitBuffer(), pixelCount: 100,
                                         weights: [Float](repeating: 0, count: 100)),
                     "statistics drawn from nothing are worse than none")
    }

    func testATinyMaskProducesNoSignature() {
        var weights = [Float](repeating: 0, count: 100)
        weights[0] = 1
        weights[1] = 1
        XCTAssertNil(ImageSignature.make(rgba: splitBuffer(), pixelCount: 100, weights: weights))
    }

    // MARK: - Region solving

    /// Left half one hue, right half another — so a colour mask can isolate
    /// exactly one side and the test can check the other never moved.
    private func twoToneImage(left: UIColor, right: UIColor,
                              size: CGSize = CGSize(width: 160, height: 120)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            left.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
            right.setFill()
            context.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        }
    }

    private func colorRegion(hue: Float) -> LumaMask {
        var mask = LumaMask(kind: .colorRange)
        mask.hue = hue
        mask.hueWidth = 45
        mask.minSaturation = 0.1
        return mask
    }

    func testMatchingInsideAColourRegionFixesThatRegion() throws {
        let vivid = twoToneImage(left: UIColor(hue: 0, saturation: 0.75, brightness: 0.7, alpha: 1),
                                 right: UIColor(hue: 0.62, saturation: 0.75, brightness: 0.7, alpha: 1))
        // Same photo, but the blue side has gone flat.
        let faded = twoToneImage(left: UIColor(hue: 0, saturation: 0.75, brightness: 0.7, alpha: 1),
                                 right: UIColor(hue: 0.62, saturation: 0.2, brightness: 0.7, alpha: 1))

        let blues = try XCTUnwrap(StyleSolver.solve(reference: vivid, target: faded, region: colorRegion(hue: 223)))
        XCTAssertGreaterThan(blues.saturation, 0.1, "the region that lost saturation should be told to add it back")
    }

    func testMatchingAnUntouchedRegionAsksForAlmostNothing() throws {
        let vivid = twoToneImage(left: UIColor(hue: 0, saturation: 0.75, brightness: 0.7, alpha: 1),
                                 right: UIColor(hue: 0.62, saturation: 0.75, brightness: 0.7, alpha: 1))
        let faded = twoToneImage(left: UIColor(hue: 0, saturation: 0.75, brightness: 0.7, alpha: 1),
                                 right: UIColor(hue: 0.62, saturation: 0.2, brightness: 0.7, alpha: 1))

        let reds = try XCTUnwrap(StyleSolver.solve(reference: vivid, target: faded, region: colorRegion(hue: 0)))
        XCTAssertEqual(reds.saturation, 0, accuracy: 0.2, "the side that did not change needs no correction")
        XCTAssertEqual(reds.exposure, 0, accuracy: 0.2)
    }

    func testALuminanceRegionMatchesOnlyItsBand() throws {
        let reference = twoToneImage(left: .init(white: 0.15, alpha: 1), right: .init(white: 0.8, alpha: 1))
        let target = twoToneImage(left: .init(white: 0.05, alpha: 1), right: .init(white: 0.8, alpha: 1))

        var shadows = LumaMask(kind: .luminanceRange)
        shadows.rangeLow = 0
        shadows.rangeHigh = 0.35
        shadows.rangeFeather = 0.08

        let fit = try XCTUnwrap(StyleSolver.solve(reference: reference, target: target, region: shadows))
        XCTAssertGreaterThan(fit.exposure + fit.shadows + fit.blackPoint * -1, 0.05,
                             "a crushed shadow region should be told to open up")
    }

    func testAContentAwareRegionWithNothingToFindReturnsNil() {
        let flat = twoToneImage(left: .gray, right: .gray)
        XCTAssertNil(StyleSolver.solve(reference: flat, target: flat, region: LumaMask(kind: .subject)),
                     "no subject means no region to match, not a fit to nothing")
    }

    func testAColourRegionThatMatchesNoPixelsReturnsNil() {
        let redAndBlue = twoToneImage(left: UIColor(hue: 0, saturation: 0.8, brightness: 0.7, alpha: 1),
                                      right: UIColor(hue: 0.62, saturation: 0.8, brightness: 0.7, alpha: 1))
        // Green is in neither half.
        XCTAssertNil(StyleSolver.solve(reference: redAndBlue, target: redAndBlue, region: colorRegion(hue: 120)))
    }

    func testAGradientRegionMatchesAgainstTheWholeReference() throws {
        let reference = twoToneImage(left: .init(white: 0.7, alpha: 1), right: .init(white: 0.7, alpha: 1))
        let target = twoToneImage(left: .init(white: 0.3, alpha: 1), right: .init(white: 0.3, alpha: 1))

        var gradient = LumaMask(kind: .linearGradient)
        gradient.start = NormalizedPoint(x: 0.5, y: 0)
        gradient.end = NormalizedPoint(x: 0.5, y: 1)

        // A gradient has no meaning on someone else's photo, so the
        // reference side is measured whole — the fit still has to work.
        let fit = try XCTUnwrap(StyleSolver.solve(reference: reference, target: target, region: gradient))
        XCTAssertGreaterThan(fit.exposure, 0.05)
    }

    func testTheGlobalSolveIsUnchangedByAllOfThis() {
        let image = twoToneImage(left: .init(white: 0.2, alpha: 1), right: .init(white: 0.75, alpha: 1))
        let solved = StyleSolver.solve(reference: image, target: image)
        XCTAssertEqual(solved.exposure, 0, accuracy: 0.12)
        XCTAssertEqual(solved.saturation, 0, accuracy: 0.15)
    }

    func testProbeRefusesAMaskItCannotMeasure() {
        let flat = twoToneImage(left: .gray, right: .gray)
        XCTAssertNil(SolverProbe(image: flat, mask: LumaMask(kind: .subject)))
        XCTAssertNotNil(SolverProbe(image: flat), "no mask still works")
    }
}
