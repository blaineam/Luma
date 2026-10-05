//
//  RendererEffectsTests.swift
//  LumaTests
//
//  The spatial stages of the renderer — vignette, grain, noise reduction,
//  sharpness, definition — measured on real renders, plus image loading's
//  orientation contract (RAW develops arrive upright, everything else does
//  not, and a caller that confuses the two rotates photos twice).
//

import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import Luma

final class RendererEffectsTests: XCTestCase {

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

    // MARK: - Helpers

    private let size = 128

    private func flat(_ value: Double) -> CIImage {
        CIImage(color: CIColor(red: value, green: value, blue: value))
            .cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    }

    /// A mid-grey field with seeded per-pixel noise, built deterministically
    /// so the measurement does not wobble between runs.
    private func noisy(amplitude: Double = 0.03) -> CIImage {
        var generator = SplitMix(seed: 42)
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for i in 0..<(size * size) {
            let n = (Double(generator.next() % 10_000) / 10_000 - 0.5) * 2 * amplitude
            let v = UInt8(max(0, min(255, (0.5 + n) * 255)))
            bytes[i * 4] = v; bytes[i * 4 + 1] = v; bytes[i * 4 + 2] = v
        }
        return CIImage(bitmapData: Data(bytes), bytesPerRow: size * 4,
                       size: CGSize(width: size, height: size), format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// A hard vertical edge, black to white.
    private func edge() -> CIImage {
        let left = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: size / 2, height: size))
        let right = CIImage(color: CIColor(red: 0.8, green: 0.8, blue: 0.8))
            .cropped(to: CGRect(x: size / 2, y: 0, width: size / 2, height: size))
        return right.composited(over: left)
    }

    /// Luma values (0…1) of the whole image, row-major from the bottom.
    private func lumas(_ image: CIImage) -> [Double] {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixels.withUnsafeMutableBytes { raw in
            context.render(image, toBitmap: raw.baseAddress!, rowBytes: size * 4,
                           bounds: CGRect(x: 0, y: 0, width: size, height: size),
                           format: .RGBA8, colorSpace: space)
        }
        return stride(from: 0, to: pixels.count, by: 4).map {
            (0.2126 * Double(pixels[$0]) + 0.7152 * Double(pixels[$0 + 1]) + 0.0722 * Double(pixels[$0 + 2])) / 255
        }
    }

    private func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
    private func variance(_ v: [Double]) -> Double {
        let m = mean(v)
        return v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count)
    }

    private func luma(_ values: [Double], x: Int, y: Int) -> Double { values[y * size + x] }

    private func apply(_ configure: (inout LumaAdjustments) -> Void, to image: CIImage) -> CIImage {
        var a = LumaAdjustments()
        configure(&a)
        return renderer.apply(a, to: image)
    }

    // MARK: - Effects

    func testVignetteDarkensTheCornersAndLeavesTheCentre() {
        let input = flat(0.6)
        let out = lumas(apply({ $0.vignette = 1 }, to: input))
        let centre = luma(out, x: size / 2, y: size / 2)
        let corners = [luma(out, x: 1, y: 1), luma(out, x: size - 2, y: 1),
                       luma(out, x: 1, y: size - 2), luma(out, x: size - 2, y: size - 2)]
        let original = luma(lumas(input), x: size / 2, y: size / 2)
        XCTAssertEqual(centre, original, accuracy: 0.05, "the centre is left alone")
        for corner in corners {
            XCTAssertLessThan(corner, centre - 0.05, "every corner is darker than the centre")
        }
    }

    func testVignetteKeepsTheFrameSize() {
        let out = apply({ $0.vignette = 1 }, to: flat(0.5))
        XCTAssertEqual(out.extent, CGRect(x: 0, y: 0, width: size, height: size))
    }

    func testGrainAddsTextureWithoutShiftingTheExposure() {
        let input = flat(0.5)
        let before = lumas(input)
        let after = lumas(apply({ $0.grain = 1 }, to: input))
        XCTAssertGreaterThan(variance(after), variance(before) + 0.0002, "grain adds pixel-to-pixel variation")
        XCTAssertEqual(mean(after), mean(before), accuracy: 0.04, "but does not brighten or darken the photo")
    }

    func testGrainIsStableForTheSameInput() {
        let input = flat(0.5)
        let first = lumas(apply({ $0.grain = 0.8 }, to: input))
        let second = lumas(apply({ $0.grain = 0.8 }, to: input))
        XCTAssertEqual(first, second, "the preview and the saved render must show the same grain")
    }

    func testNoiseReductionReducesNoise() {
        let input = noisy()
        let before = variance(lumas(input))
        let after = variance(lumas(apply({ $0.noiseReduction = 1 }, to: input)))
        XCTAssertLessThan(after, before * 0.9, "noise reduction must measurably smooth a noisy field")
    }

    func testSharpnessIncreasesEdgeContrast() {
        let input = edge()
        let mid = size / 2
        let plain = lumas(input)
        let sharp = lumas(apply({ $0.sharpness = 1 }, to: input))
        // Just either side of the edge: darker on the dark side, brighter on
        // the bright side — the overshoot that reads as crispness.
        let plainStep = luma(plain, x: mid + 1, y: mid) - luma(plain, x: mid - 2, y: mid)
        let sharpStep = luma(sharp, x: mid + 1, y: mid) - luma(sharp, x: mid - 2, y: mid)
        XCTAssertGreaterThan(sharpStep, plainStep + 0.01)
    }

    func testDefinitionIncreasesLocalContrastNearAnEdge() {
        let input = edge()
        let mid = size / 2
        let plain = lumas(input)
        let defined = lumas(apply({ $0.definition = 1 }, to: input))
        let plainStep = luma(plain, x: mid + 6, y: mid) - luma(plain, x: mid - 7, y: mid)
        let definedStep = luma(defined, x: mid + 6, y: mid) - luma(defined, x: mid - 7, y: mid)
        XCTAssertGreaterThan(definedStep, plainStep + 0.01)
    }

    func testDetailStagesDoNotGrowASoftBorder() {
        let input = flat(0.5)
        let out = lumas(apply({ $0.sharpness = 1; $0.definition = 1; $0.noiseReduction = 1 }, to: input))
        XCTAssertEqual(luma(out, x: 0, y: 0), 0.5, accuracy: 0.03,
                       "edges are clamped before sampling neighbours, so a flat frame stays flat to the corner")
        XCTAssertEqual(luma(out, x: size - 1, y: size - 1), 0.5, accuracy: 0.03)
    }

    // MARK: - Loading and orientation

    /// A 60×40 photo stored with EXIF orientation 6 (displays as 40×60).
    private func rotatedJPEG() throws -> URL {
        let image = TestImageFactory.pixelGradient(width: 60, height: 40, from: .red, to: .blue)
        let data = try XCTUnwrap(TestImageFactory.encodedData(image: image, type: .jpeg, exifOrientation: .right))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rotated-\(UUID().uuidString).jpg")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// What the save path does with a loaded image: orient it only if the
    /// loader has not already.
    private func displayed(_ loaded: LumaImageLoader.LoadedImage) -> CIImage {
        loaded.isUpright ? loaded.image : loaded.image.oriented(forExifOrientation: 6)
    }

    func testAnOrdinaryPhotoLoadsAsStoredAndIsOrientedOnce() throws {
        let url = try rotatedJPEG()
        let loaded = try XCTUnwrap(LumaImageLoader.load(contentsOf: url, typeIdentifier: UTType.jpeg.identifier))
        XCTAssertFalse(loaded.isUpright, "CIImage(contentsOf:) leaves orientation in the metadata")
        XCTAssertEqual(loaded.image.extent.size, CGSize(width: 60, height: 40))
        XCTAssertEqual(displayed(loaded).extent.size, CGSize(width: 40, height: 60))
    }

    /// Whichever path a file labelled RAW takes — a CIRAWFilter develop, or
    /// the fallback to the embedded image — the loader's `isUpright` must be
    /// true to what it returned. The ProRAW double-rotation bug was exactly
    /// this flag disagreeing with the pixels.
    func testARAWLabelledFileIsNeverRotatedTwice() throws {
        let url = try rotatedJPEG()
        let loaded = try XCTUnwrap(LumaImageLoader.load(contentsOf: url, typeIdentifier: "com.adobe.dng"))
        XCTAssertEqual(displayed(loaded).extent.size, CGSize(width: 40, height: 60),
                       "displayed portrait, as the photo is meant to be seen (isUpright=\(loaded.isUpright))")
    }

    func testAMissingFileLoadsNothing() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).dng")
        XCTAssertNil(LumaImageLoader.load(contentsOf: url, typeIdentifier: "com.adobe.dng"))
        XCTAssertNil(LumaImageLoader.load(contentsOf: url))
    }
}

/// A tiny deterministic PRNG for fixtures.
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
