//
//  LumaRendererTests.swift
//  LumaTests
//
//  The Core Image pipeline. These tests pin down the things that are easy
//  to get silently backwards — the direction each slider moves colour, and
//  the white-balance response the style solver calibrates against.
//

import XCTest
import CoreImage
import ImageIO
@testable import Luma

final class LumaRendererTests: XCTestCase {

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

    private func patch(_ red: Double, _ green: Double, _ blue: Double) -> CIImage {
        CIImage(color: CIColor(red: red, green: green, blue: blue))
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
    }

    private func sample(_ image: CIImage) -> (r: Float, g: Float, b: Float) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixel.withUnsafeMutableBytes { raw in
            context.render(image,
                           toBitmap: raw.baseAddress!,
                           rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8,
                           colorSpace: space)
        }
        return (Float(pixel[0]) / 255, Float(pixel[1]) / 255, Float(pixel[2]) / 255)
    }

    private func render(_ configure: (inout LumaAdjustments) -> Void, on image: CIImage) -> (r: Float, g: Float, b: Float) {
        var a = LumaAdjustments()
        configure(&a)
        return sample(renderer.apply(a, to: image))
    }

    // MARK: - Tests

    func testIdentityReturnsTheSameImageObject() {
        let input = patch(0.5, 0.5, 0.5)
        XCTAssertEqual(renderer.apply(.identity, to: input).extent, input.extent)
        let out = sample(renderer.apply(.identity, to: input))
        XCTAssertEqual(out.r, 0.5, accuracy: 0.01)
    }

    func testWarmthWarmsAndCools() {
        let warm = render({ $0.warmth = 1 }, on: patch(0.5, 0.5, 0.5))
        XCTAssertGreaterThan(warm.r, warm.b, "positive warmth must push red above blue")

        let cool = render({ $0.warmth = -1 }, on: patch(0.5, 0.5, 0.5))
        XCTAssertLessThan(cool.r, cool.b, "negative warmth must push blue above red")
    }

    func testTintFollowsTheMagentaGreenConvention() {
        let magenta = render({ $0.tint = 1 }, on: patch(0.5, 0.5, 0.5))
        XCTAssertLessThan(magenta.g, (magenta.r + magenta.b) / 2, "positive tint is magenta")

        let green = render({ $0.tint = -1 }, on: patch(0.5, 0.5, 0.5))
        XCTAssertGreaterThan(green.g, (green.r + green.b) / 2, "negative tint is green")
    }

    /// The solver converts a measured colour cast into slider values using
    /// two constants. If Core Image's response ever changes, this catches it
    /// here rather than as subtly wrong style matches.
    func testWhiteBalanceCalibrationConstantsStillHold() {
        let neutral = patch(0.5, 0.5, 0.5)

        let warm = render({ $0.warmth = 1 }, on: neutral)
        let measuredWarmth = log(warm.r / warm.b)
        XCTAssertEqual(measuredWarmth, StyleSolver.warmthResponse, accuracy: 0.08)

        let tinted = render({ $0.tint = 1 }, on: neutral)
        let measuredTint = log(tinted.g / (tinted.r * tinted.b).squareRoot())
        XCTAssertEqual(measuredTint, StyleSolver.tintResponse, accuracy: 0.05)
    }

    func testFullyDesaturatingProducesGrey() {
        let out = render({ $0.saturation = -1 }, on: patch(0.9, 0.2, 0.2))
        XCTAssertEqual(out.r, out.g, accuracy: 0.02)
        XCTAssertEqual(out.g, out.b, accuracy: 0.02)
    }

    func testExposureBrightensAndDarkens() {
        let brighter = render({ $0.exposure = 0.5 }, on: patch(0.35, 0.35, 0.35))
        XCTAssertGreaterThan(brighter.r, 0.35)
        let darker = render({ $0.exposure = -0.5 }, on: patch(0.35, 0.35, 0.35))
        XCTAssertLessThan(darker.r, 0.35)
    }

    func testVibranceLiftsMutedColoursMoreThanSaturatedOnes() {
        // Measured proportionally: an already-vivid colour has almost no
        // room left in absolute terms, so the protection vibrance offers
        // only shows up as a relative change.
        let mutedBefore = LumaColorCube.rgbToHSL(0.5, 0.45, 0.4).s
        let muted = render({ $0.vibrance = 1 }, on: patch(0.5, 0.45, 0.4))
        let mutedAfter = LumaColorCube.rgbToHSL(muted.r, muted.g, muted.b).s

        let vividBefore = LumaColorCube.rgbToHSL(0.95, 0.05, 0.05).s
        let vivid = render({ $0.vibrance = 1 }, on: patch(0.95, 0.05, 0.05))
        let vividAfter = LumaColorCube.rgbToHSL(vivid.r, vivid.g, vivid.b).s

        XCTAssertGreaterThan(mutedAfter, mutedBefore)
        XCTAssertGreaterThan(mutedAfter / mutedBefore, vividAfter / vividBefore)
    }

    func testSpatialEffectsDoNotGrowTheFrame() {
        var a = LumaAdjustments()
        a.sharpness = 1
        a.definition = 1
        a.noiseReduction = 1
        a.vignette = 0.5
        a.grain = 0.5
        let input = patch(0.5, 0.5, 0.5)
        XCTAssertEqual(renderer.apply(a, to: input).extent, input.extent)
    }

    func testRenderingAUIImagePreservesSize() {
        let source = TestImageFactory.createGradientImage(startColor: .black, endColor: .white,
                                                          size: CGSize(width: 64, height: 40))
        var a = LumaAdjustments()
        a.contrast = 0.5
        let rendered = renderer.render(a, on: source)
        XCTAssertNotNil(rendered)
        XCTAssertEqual(rendered?.size.width ?? 0, 64, accuracy: 1)
        XCTAssertEqual(rendered?.size.height ?? 0, 40, accuracy: 1)
    }

    func testJPEGEncodingProducesRealData() {
        var a = LumaAdjustments()
        a.saturation = 0.3
        let data = renderer.jpegData(a, from: patch(0.4, 0.6, 0.8))
        XCTAssertNotNil(data)
        XCTAssertGreaterThan(data?.count ?? 0, 100)
    }

    /// Regression: a `CIImage` loaded from a file keeps the file's metadata,
    /// and that metadata survives `oriented(forExifOrientation:)` — which
    /// rotates the pixels but leaves the EXIF tag saying "rotate me". The
    /// encoder then wrote the tag into the output and Photos rotated the
    /// already-upright photo a second time, so every saved edit came back 90°
    /// out.
    func testEncodingClearsAStaleOrientationTag() throws {
        let base = CIImage(color: CIColor(red: 0.4, green: 0.6, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 40, height: 20))
        let tagged = base.settingProperties([kCGImagePropertyOrientation as String: UInt32(6)])
        XCTAssertNotNil(tagged.properties[kCGImagePropertyOrientation as String])

        var adjustments = LumaAdjustments()
        adjustments.exposure = 0.2
        let data = try XCTUnwrap(renderer.jpegData(adjustments, from: tagged))

        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        XCTAssertEqual(orientation, 1, "a baked-in rotation must not also be described in metadata")
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 40)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 20)
    }

    func testEncodingLeavesAnUprightImageAlone() throws {
        let data = try XCTUnwrap(renderer.jpegData(.identity, from: patch(0.5, 0.5, 0.5)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        XCTAssertEqual(orientation, 1)
    }

    func testEncodeStampsTheOrientationItIsGiven() throws {
        let landscape = CIImage(color: CIColor(red: 0.4, green: 0.6, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 40, height: 20))
        let data = try XCTUnwrap(renderer.encode(landscape, orientation: .right))

        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? UInt32, CGImagePropertyOrientation.right.rawValue,
                       "a file going back into a Photos asset has to declare the orientation the asset expects")
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 40, "the pixels are not rotated by the tag")
    }

    /// Every EXIF orientation is its own inverse except the two quarter
    /// turns. Getting this wrong puts the saved photo 180° out instead of 90°.
    func testInverseOrientationRoundTripsEveryOrientation() {
        for orientation: Int32 in 1...8 {
            let inverse = LumaPhotoEditor.inverseOrientation(orientation)
            XCTAssertEqual(LumaPhotoEditor.inverseOrientation(inverse), orientation,
                           "orientation \(orientation) is not restored by its inverse")
        }
        XCTAssertEqual(LumaPhotoEditor.inverseOrientation(6), 8)
        XCTAssertEqual(LumaPhotoEditor.inverseOrientation(8), 6)
        XCTAssertEqual(LumaPhotoEditor.inverseOrientation(1), 1)
        XCTAssertEqual(LumaPhotoEditor.inverseOrientation(5), 5)
        XCTAssertEqual(LumaPhotoEditor.inverseOrientation(7), 7)
    }

    /// Rendering happens in display space — that is where a gradient was
    /// placed — and is rotated back into the original's stored layout before
    /// encoding. The round trip has to be exact, or the saved photo is
    /// reframed as well as rotated.
    func testDisplaySpaceRoundTripsBackToStoredLayout() {
        let stored = CIImage(color: CIColor(red: 0.9, green: 0.2, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 40, height: 20))

        for orientation: Int32 in 1...8 {
            let display = stored.oriented(forExifOrientation: orientation)
            let back = display.oriented(forExifOrientation: LumaPhotoEditor.inverseOrientation(orientation))
            XCTAssertEqual(back.extent, stored.extent,
                           "orientation \(orientation) did not round trip back to the stored extent")
        }
    }

    /// Regression for PHPhotosError 3302 (invalidResource). A `CIImage`
    /// carries its source file's whole property dictionary and the encoders
    /// write it out, so a crop or a turn leaves EXIF dimension tags
    /// describing a photo that no longer exists — and Photos rejects a
    /// resource that disagrees with itself.
    func testEncodingCarriesNoInheritedMetadata() throws {
        let source = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 60, height: 40))
            .settingProperties([
                kCGImagePropertyPixelWidth as String: 4032,
                kCGImagePropertyPixelHeight as String: 3024,
                kCGImagePropertyOrientation as String: UInt32(6),
                kCGImagePropertyExifDictionary as String: ["LensMake": "Luma"],
                kCGImagePropertyGPSDictionary as String: ["Latitude": 51.5],
            ])

        let data = try XCTUnwrap(renderer.encode(source, orientation: .up))
        let readBack = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(readBack, 0, nil) as? [CFString: Any])

        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 60,
                       "the file must describe the pixels it actually contains")
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 40)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary], "inherited GPS has no business in a render")
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? UInt32 ?? 1, 1)
    }

    func testRAWIdentifiersAreRecognized() {
        XCTAssertTrue(LumaImageLoader.isRAW(typeIdentifier: "com.canon.cr3-raw-image"))
        XCTAssertTrue(LumaImageLoader.isRAW(typeIdentifier: "com.apple.proraw"))
        XCTAssertTrue(LumaImageLoader.isRAW(typeIdentifier: "com.newvendor.xyz-raw-image"))
        XCTAssertFalse(LumaImageLoader.isRAW(typeIdentifier: "public.jpeg"))
        XCTAssertFalse(LumaImageLoader.isRAW(typeIdentifier: nil))
    }
}
