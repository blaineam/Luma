//
//  LumaPhotoEditorRenderTests.swift
//  LumaTests
//
//  The file Photos gets back from a save — from the app and from the Photos
//  extension, which share `LumaPhotoEditor.renderedData`. Photos checks the
//  rendered resource against the asset (dimensions and orientation together)
//  and answers a mismatch only with "invalid resource", so these pin down the
//  shape of what is written without needing Photos authorization at all.
//

import XCTest
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import Luma

final class LumaPhotoEditorRenderTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumaPhotoEditorRenderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    /// A landscape mid-grey-ish gradient: non-square so a quarter-turn error
    /// shows up as swapped dimensions.
    private func base(width: Int = 300, height: Int = 200) throws -> CIImage {
        let image = TestImageFactory.pixelGradient(width: width, height: height)
        let ci = try XCTUnwrap(LumaImageLoader.ciImage(from: image))
        XCTAssertEqual(ci.extent.size, CGSize(width: width, height: height), "fixture is pixel-exact")
        return ci
    }

    private struct Decoded {
        let width: Int
        let height: Int
        let orientation: UInt32
        let type: String
        let meanLuma: Double
    }

    private func decode(_ data: Data) throws -> Decoded {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), "must read back as an image")
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            sum += 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
        }
        return Decoded(width: properties[kCGImagePropertyPixelWidth] as? Int ?? -1,
                       height: properties[kCGImagePropertyPixelHeight] as? Int ?? -1,
                       orientation: properties[kCGImagePropertyOrientation] as? UInt32 ?? 1,
                       type: (CGImageSourceGetType(source) as String?) ?? "",
                       meanLuma: sum / Double(width * height) / 255)
    }

    private func render(_ recipe: LumaRecipe, ext: String = "jpg", base: CIImage? = nil) throws -> Decoded {
        let input = try base ?? self.base()
        let data = try XCTUnwrap(LumaPhotoEditor.renderedData(LumaEditPayload(recipe: recipe),
                                                              base: input,
                                                              destination: directory.appendingPathComponent("out.\(ext)")))
        return try decode(data)
    }

    // MARK: - Shape

    func testAJPEGDestinationGetsAnUprightJPEGTheSizeOfTheOriginal() throws {
        let out = try render(.identity, ext: "jpg")
        XCTAssertEqual(out.type, UTType.jpeg.identifier)
        XCTAssertEqual(out.width, 300)
        XCTAssertEqual(out.height, 200)
        XCTAssertEqual(out.orientation, 1, "written upright and tagged as needing no rotation")
    }

    func testAHEICDestinationGetsHEICWhereTheEncoderExists() throws {
        let out = try render(.identity, ext: "HEIC")
        XCTAssertEqual(out.width, 300)
        XCTAssertEqual(out.height, 200)
        XCTAssertEqual(out.orientation, 1)
        // HEIF encoding falls back to JPEG on hosts without the encoder; it
        // must never fall back to nothing.
        XCTAssertTrue([UTType.heic.identifier, "public.heif", UTType.jpeg.identifier].contains(out.type),
                      "unexpected type \(out.type)")
    }

    func testACropShrinksTheWrittenFileToTheCrop() throws {
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        let out = try render(LumaRecipe(geometry: geometry, base: LumaAdjustments()))
        XCTAssertEqual(out.width, 150, accuracy: 2)
        XCTAssertEqual(out.height, 100, accuracy: 2)
        XCTAssertEqual(out.orientation, 1)
    }

    func testAQuarterTurnSwapsTheWrittenDimensions() throws {
        var geometry = LumaGeometry()
        geometry.quarterTurns = 1
        let out = try render(LumaRecipe(geometry: geometry, base: LumaAdjustments()))
        XCTAssertEqual(out.width, 200, accuracy: 1)
        XCTAssertEqual(out.height, 300, accuracy: 1)
        XCTAssertEqual(out.orientation, 1, "rotation is baked into the pixels, not left to the tag")
    }

    // MARK: - Content

    func testAnIdentityRecipeLeavesThePictureAlone() throws {
        let input = try base()
        let inputData = try XCTUnwrap(LumaRenderer.shared.encode(input))
        let original = try decode(inputData)
        let out = try render(.identity, base: input)
        XCTAssertEqual(out.meanLuma, original.meanLuma, accuracy: 0.02)
    }

    func testPositiveExposureIsMeasurablyBrighter() throws {
        var brighter = LumaAdjustments()
        brighter.exposure = 0.6
        let plain = try render(.identity)
        let lifted = try render(LumaRecipe(base: brighter))
        XCTAssertGreaterThan(lifted.meanLuma, plain.meanLuma + 0.05)
    }

    func testIntensityScalesTheRenderedEdit() throws {
        var brighter = LumaAdjustments()
        brighter.exposure = 0.6
        let input = try base()
        func mean(_ intensity: Float) throws -> Double {
            let data = try XCTUnwrap(LumaPhotoEditor.renderedData(
                LumaEditPayload(recipe: LumaRecipe(base: brighter), intensity: intensity),
                base: input, destination: directory.appendingPathComponent("i.jpg")))
            return try decode(data).meanLuma
        }
        let none = try mean(0), half = try mean(50), full = try mean(100)
        XCTAssertLessThan(none, half)
        XCTAssertLessThan(half, full)
    }

    // MARK: - Writing

    func testWriteReplacesAnExistingFile() throws {
        let url = directory.appendingPathComponent("render.jpg")
        try Data("old contents that are longer than the new ones".utf8).write(to: url)
        let fresh = Data("new".utf8)
        try LumaPhotoEditor.write(fresh, to: url)
        XCTAssertEqual(try Data(contentsOf: url), fresh)
    }

    func testWriteToAMissingFolderThrowsRatherThanReportingSuccess() {
        let url = directory.appendingPathComponent("no-such-folder/render.jpg")
        XCTAssertThrowsError(try LumaPhotoEditor.write(Data([1, 2, 3]), to: url))
    }

    // MARK: - A picture back from Ari

    func testAReplacementOfAnotherAspectIsFittedToTheOriginal() throws {
        let original = try base(width: 300, height: 200)
        let replacement = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 90, height: 120))
        let fitted = try XCTUnwrap(LumaPhotoEditor.replacedBase(replacement, matching: original))
        XCTAssertEqual(fitted.extent, original.extent,
                       "Photos checks the rendered file against the asset's own size")
        // And it really is the replacement's content, not the original's.
        let data = try XCTUnwrap(LumaRenderer.shared.encode(fitted))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: -150, y: -100, width: 300, height: 200))
        XCTAssertGreaterThan(Int(pixel[0]), 200)
        XCTAssertLessThan(Int(pixel[1]), 60)
    }

    func testAnEmptyImageCannotBeFitted() {
        XCTAssertNil(LumaPhotoEditor.fitted(CIImage.empty(), to: CGRect(x: 0, y: 0, width: 10, height: 10)))
        XCTAssertNil(LumaPhotoEditor.fitted(CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4)),
                                            to: .zero))
    }
}
