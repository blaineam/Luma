//
//  StyleSolverTests.swift
//  LumaTests
//
//  The point of the solver is that a style match comes back as parameters.
//  These tests check the two things that actually matter: it recovers a
//  known transform, and it always moves the photo closer to the reference.
//

import XCTest
import UIKit
@testable import Luma

final class StyleSolverTests: XCTestCase {

    /// A synthetic photo with a spread of tones and hues, so the signature
    /// has something in every band to work with.
    private func sampleImage(size: CGSize = CGSize(width: 192, height: 192)) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let columns = 8
            let rows = 8
            let width = size.width / CGFloat(columns)
            let height = size.height / CGFloat(rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    let hue = CGFloat(column) / CGFloat(columns)
                    let brightness = 0.12 + 0.85 * CGFloat(row) / CGFloat(rows - 1)
                    UIColor(hue: hue, saturation: 0.55, brightness: brightness, alpha: 1).setFill()
                    cg.fill(CGRect(x: CGFloat(column) * width, y: CGFloat(row) * height,
                                   width: width, height: height))
                }
            }
        }
    }

    private func render(_ configure: (inout LumaAdjustments) -> Void, on image: UIImage) -> UIImage {
        var a = LumaAdjustments()
        configure(&a)
        return LumaRenderer.shared.render(a, on: image) ?? image
    }

    private func distanceToReference(_ candidate: UIImage, _ reference: UIImage) -> Float {
        guard let candidateSignature = ImageSignature.make(from: candidate),
              let referenceSignature = ImageSignature.make(from: reference) else {
            XCTFail("signatures could not be built")
            return .infinity
        }
        return StyleSolver.distance(candidateSignature, referenceSignature)
    }

    // MARK: - Signature

    func testSignatureHistogramsAreNormalized() throws {
        let signature = try XCTUnwrap(ImageSignature.make(from: sampleImage()))
        XCTAssertEqual(signature.luminanceHistogram.reduce(0, +), 1, accuracy: 1e-3)
        XCTAssertEqual(signature.redHistogram.reduce(0, +), 1, accuracy: 1e-3)
        XCTAssertEqual(signature.bands.count, HueBand.allCases.count)
    }

    func testSignaturePercentilesAreOrdered() throws {
        let signature = try XCTUnwrap(ImageSignature.make(from: sampleImage()))
        var previous: Float = -1
        for p in [Float(0.02), 0.2, 0.5, 0.8, 0.98] {
            let value = signature.luminancePercentile(p)
            XCTAssertGreaterThanOrEqual(value, previous)
            previous = value
        }
    }

    func testSignatureTracksBrightness() throws {
        let image = sampleImage()
        let dark = try XCTUnwrap(ImageSignature.make(from: render({ $0.exposure = -0.4 }, on: image)))
        let bright = try XCTUnwrap(ImageSignature.make(from: render({ $0.exposure = 0.4 }, on: image)))
        XCTAssertLessThan(dark.meanLuminance, bright.meanLuminance)
    }

    func testHistogramMatchingIsIdentityForIdenticalHistograms() throws {
        let signature = try XCTUnwrap(ImageSignature.make(from: sampleImage()))
        for x in [Float(0.25), 0.5, 0.75] {
            let matched = ImageSignature.histogramMatch(x,
                                                        source: signature.luminanceHistogram,
                                                        reference: signature.luminanceHistogram)
            XCTAssertEqual(matched, x, accuracy: 0.06)
        }
    }

    // MARK: - Tonal seed

    func testTonalSeedRecoversAnExposureChange() throws {
        let image = sampleImage()
        let darkened = render({ $0.exposure = -0.3 }, on: image)
        let reference = try XCTUnwrap(ImageSignature.make(from: image))
        let target = try XCTUnwrap(ImageSignature.make(from: darkened))

        let seed = StyleSolver.tonalSeed(reference: reference, target: target)
        XCTAssertGreaterThan(seed.exposure, 0.1, "a darkened target should be told to brighten")
    }

    func testTonalSeedIsNearlyIdentityForIdenticalImages() throws {
        let signature = try XCTUnwrap(ImageSignature.make(from: sampleImage()))
        let seed = StyleSolver.tonalSeed(reference: signature, target: signature)
        XCTAssertEqual(seed.exposure, 0, accuracy: 0.05)
        XCTAssertEqual(seed.contrast, 0, accuracy: 0.12)
        XCTAssertEqual(seed.blackPoint, 0, accuracy: 0.12)
    }

    // MARK: - Colour seed

    func testColourSeedCountersAWarmCast() throws {
        let image = sampleImage()
        let warmed = render({ $0.warmth = 0.6 }, on: image)
        let reference = try XCTUnwrap(ImageSignature.make(from: image))
        let target = try XCTUnwrap(ImageSignature.make(from: warmed))

        var seed = LumaAdjustments()
        _ = StyleSolver.colorSeed(&seed, reference: reference, target: target)
        XCTAssertLessThan(seed.warmth, -0.1, "a target that is too warm must be cooled")
    }

    func testColourSeedCountersDesaturation() throws {
        let image = sampleImage()
        let flat = render({ $0.saturation = -0.5 }, on: image)
        let reference = try XCTUnwrap(ImageSignature.make(from: image))
        let target = try XCTUnwrap(ImageSignature.make(from: flat))

        var seed = LumaAdjustments()
        _ = StyleSolver.colorSeed(&seed, reference: reference, target: target)
        XCTAssertGreaterThan(seed.saturation, 0.1)
    }

    // MARK: - Full solve

    /// Regression: with two near-achromatic images the chroma ratio was
    /// zero over a floored denominator, which read as "desaturate
    /// completely" — and nothing downstream corrected it, because the
    /// refinement scores chroma difference and between two greys there is
    /// none. A black-and-white match came back with Saturation at −100.
    func testMatchingBlackAndWhiteDoesNotSlamSaturation() {
        let grey = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 120)).image { context in
            UIColor(white: 0.2, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 120))
            UIColor(white: 0.75, alpha: 1).setFill()
            context.fill(CGRect(x: 80, y: 0, width: 80, height: 120))
        }
        let solved = StyleSolver.solve(reference: grey, target: grey)
        XCTAssertEqual(solved.saturation, 0, accuracy: 0.15)
        XCTAssertEqual(solved.vibrance, 0, accuracy: 0.15)
    }

    func testDesaturatingAColourfulTargetIsStillFitted() {
        let image = sampleImage()
        let grey = render({ $0.saturation = -1 }, on: image)
        // The reference has colour, the target does not: asking for more
        // saturation is right, and must survive the achromatic guard.
        let solved = StyleSolver.solve(reference: image, target: grey)
        XCTAssertGreaterThan(solved.saturation, 0.2)
    }

    func testSolvingIdenticalImagesBarelyMovesAnything() {
        let image = sampleImage()
        let solved = StyleSolver.solve(reference: image, target: image)
        XCTAssertEqual(solved.exposure, 0, accuracy: 0.12)
        XCTAssertEqual(solved.saturation, 0, accuracy: 0.15)
        XCTAssertEqual(solved.warmth, 0, accuracy: 0.15)
    }

    /// The contract of the whole feature: applying the solved recipe leaves
    /// the photo closer to the reference than it started.
    func testSolvingMovesTheTargetTowardTheReference() {
        let image = sampleImage()
        let target = render({
            $0.exposure = -0.35
            $0.warmth = 0.5
            $0.saturation = -0.4
            $0.contrast = -0.3
        }, on: image)

        let before = distanceToReference(target, image)
        let solved = StyleSolver.solve(reference: image, target: target)
        let developed = LumaRenderer.shared.render(solved, on: target) ?? target
        let after = distanceToReference(developed, image)

        XCTAssertLessThan(after, before, "the solved recipe must improve the match, not just change it")
        XCTAssertLessThan(after, before * 0.6, "and it should close most of the gap")
    }

    func testSolvedRecipeIsInRangeAndUsable() {
        let image = sampleImage()
        let target = render({ $0.exposure = 0.4; $0.tint = -0.4 }, on: image)
        let solved = StyleSolver.solve(reference: image, target: target)

        XCTAssertEqual(solved, solved.sanitized(), "the solver must never emit out-of-range values")
        for slider in LumaAdjustments.sliders {
            let value = solved[keyPath: slider.keyPath]
            XCTAssertTrue(value.isFinite)
            XCTAssertTrue(slider.range.contains(value), "\(slider.id) left its range at \(value)")
        }
        XCTAssertTrue(solved.curves.master.values.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testSolvedCurvesStayMonotonic() {
        let image = sampleImage()
        let target = render({ $0.contrast = 0.7; $0.blackPoint = 0.5 }, on: image)
        let solved = StyleSolver.solve(reference: image, target: target)

        for curve in [solved.curves.master, solved.curves.red, solved.curves.green, solved.curves.blue] {
            var previous = curve.value(at: 0)
            for step in 1...40 {
                let value = curve.value(at: Float(step) / 40)
                XCTAssertGreaterThanOrEqual(value + 1e-4, previous)
                previous = value
            }
        }
    }

    func testDistanceIsZeroForIdenticalSignatures() throws {
        let signature = try XCTUnwrap(ImageSignature.make(from: sampleImage()))
        XCTAssertEqual(StyleSolver.distance(signature, signature), 0, accuracy: 1e-5)
    }

    // MARK: - Extreme references

    /// Mostly night sky, with a small lit subject — Earthrise, in effect.
    private func mostlyBlackReference(size: CGSize = CGSize(width: 192, height: 192)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.35, green: 0.5, blue: 0.75, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 60, y: 40, width: 48, height: 48))
            UIColor(white: 0.55, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 150, width: size.width, height: 42))
        }
    }

    private func pinnedCount(_ a: LumaAdjustments) -> Int {
        [a.exposure, a.brilliance, a.highlights, a.shadows, a.contrast, a.brightness,
         a.blackPoint, a.whitePoint, a.vibrance, a.warmth, a.tint, a.saturation]
            .filter { abs($0) >= StyleSolver.pinnedMagnitude }.count
    }

    func testAMostlyBlackReferenceDoesNotPinTheSliders() {
        let result = StyleSolver.solve(reference: mostlyBlackReference(), target: sampleImage())
        XCTAssertLessThanOrEqual(pinnedCount(result), 1,
                                 "a reference that is mostly void must not drive the sliders to their ends")
        XCTAssertGreaterThan(result.exposure, -0.8, "the photo is not plunged into the reference's black")
    }

    func testTwoPinnedSlidersArePulledBackTogether() {
        var a = LumaAdjustments()
        a.exposure = -1
        a.highlights = 1
        a.warmth = 0.5
        let tempered = StyleSolver.tempered(a)
        XCTAssertEqual(tempered.exposure, -StyleSolver.temperedCeiling, accuracy: 0.001)
        XCTAssertEqual(tempered.highlights, StyleSolver.temperedCeiling, accuracy: 0.001)
        XCTAssertEqual(tempered.warmth, 0.5 * StyleSolver.temperedCeiling, accuracy: 0.001,
                       "the balance between sliders is kept")
    }

    func testOneStrongSliderIsLeftAlone() {
        var a = LumaAdjustments()
        a.contrast = 1
        a.shadows = 0.4
        XCTAssertEqual(StyleSolver.tempered(a), a)
    }

    func testABlackAndWhiteMatchKeepsItsDesaturation() {
        var a = LumaAdjustments()
        a.saturation = -1
        a.blackPoint = -1
        a.contrast = -0.6
        XCTAssertEqual(StyleSolver.tempered(a), a, "full desaturation is a correct answer, not a pinned slider")
    }
}
