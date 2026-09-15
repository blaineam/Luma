//
//  PhotoOrientationRoundTripTests.swift
//  LumaTests
//
//  The save path, end to end, against the real Photos library.
//
//  Saved edits came back rotated 90°, and the first fix — clearing the
//  stale EXIF tag Core Image carries in `properties` — did not cure it on
//  device. Reasoning about which side rotates is how that fix got made;
//  this runs the actual round trip instead, so the answer comes from
//  Photos rather than from an argument about Photos.
//

import XCTest
import Photos
import ImageIO
import UniformTypeIdentifiers
@testable import Luma

final class PhotoOrientationRoundTripTests: XCTestCase {

    private var createdAssetIdentifier: String?

    override func tearDown() {
        if let identifier = createdAssetIdentifier,
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject {
            let done = expectation(description: "cleanup")
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets([asset] as NSArray)
            }, completionHandler: { _, _ in done.fulfill() })
            wait(for: [done], timeout: 20)
        }
        createdAssetIdentifier = nil
        super.tearDown()
    }

    private func skipUnlessPhotosAuthorized() throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(status == .authorized,
                          "Requires full Photos authorization; test host is \(status.rawValue)")
    }

    // MARK: - Fixture

    /// A 40×20 image — red left half, blue right half — tagged EXIF
    /// orientation 6, so it *displays* as 20 wide × 40 tall.
    private func sidewaysJPEG() throws -> Data {
        let width = 40, height = 20
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let o = (y * width + x) * 4
                if x < width / 2 { pixels[o] = 255 } else { pixels[o + 2] = 255 }
                pixels[o + 3] = 255
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: &pixels, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let cgImage = try XCTUnwrap(context.makeImage())

        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cgImage,
                                   [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func createAsset(from data: Data) throws -> PHAsset {
        var identifier: String?
        let done = expectation(description: "create")
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCreationRequest.forAsset()
            // addResource preserves the file's EXIF, including orientation —
            // creating from a UIImage would throw the tag away and the test
            // would pass for the wrong reason.
            request.addResource(with: .photo, data: data, options: nil)
            identifier = request.placeholderForCreatedAsset?.localIdentifier
        }, completionHandler: { _, _ in done.fulfill() })
        wait(for: [done], timeout: 30)

        let localIdentifier = try XCTUnwrap(identifier)
        createdAssetIdentifier = localIdentifier
        return try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject)
    }

    /// Draws the image the way it would be displayed and reads one pixel.
    private func colour(of image: UIImage, atFraction point: CGPoint) -> (r: Int, g: Int, b: Int) {
        let width = Int(image.size.width), height = Int(image.size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: &pixels, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        UIGraphicsPushContext(context)
        // Flip: CGContext origin is bottom-left, UIImage.draw expects top-left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        image.draw(in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        UIGraphicsPopContext()

        let x = min(max(Int(point.x * CGFloat(width)), 0), width - 1)
        let y = min(max(Int(point.y * CGFloat(height)), 0), height - 1)
        let o = (y * width + x) * 4
        return (Int(pixels[o]), Int(pixels[o + 1]), Int(pixels[o + 2]))
    }

    // MARK: - The round trip

    func testSavingAnEditKeepsTheOrientationPhotosDisplayed() throws {
        try skipUnlessPhotosAuthorized()

        let asset = try createAsset(from: try sidewaysJPEG())

        // Photos read the EXIF: a 40×20 file tagged orientation 6 is a
        // 20×40 photo as far as the library is concerned.
        XCTAssertEqual(asset.pixelWidth, 20, "the fixture did not carry its orientation into the library")
        XCTAssertEqual(asset.pixelHeight, 40)

        let before = try XCTUnwrap(PhotoLibraryManager.shared.fetchCurrent(for: asset))
        XCTAssertEqual(before.size.width, 20, accuracy: 1)
        XCTAssertEqual(before.size.height, 40, accuracy: 1)
        let topLeftBefore = colour(of: before, atFraction: CGPoint(x: 0.25, y: 0.25))

        var adjustments = LumaAdjustments()
        adjustments.exposure = 0.2
        let payload = LumaEditPayload(adjustments: adjustments)

        let saved = expectation(description: "save")
        var saveError: Error?
        LumaPhotoEditor.apply(payload, to: asset) { result in
            if case .failure(let error) = result { saveError = error }
            saved.fulfill()
        }
        wait(for: [saved], timeout: 60)
        XCTAssertNil(saveError, "the edit did not save: \(String(describing: saveError))")

        let refreshed = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject)
        let after = try XCTUnwrap(PhotoLibraryManager.shared.fetchCurrent(for: refreshed))

        XCTAssertEqual(after.size.width, 20, accuracy: 1,
                       "the saved edit changed shape — it came back rotated")
        XCTAssertEqual(after.size.height, 40, accuracy: 1,
                       "the saved edit changed shape — it came back rotated")

        let topLeftAfter = colour(of: after, atFraction: CGPoint(x: 0.25, y: 0.25))
        // Same corner, same colour family — brighter, because of the edit.
        XCTAssertEqual(topLeftAfter.r > topLeftAfter.b, topLeftBefore.r > topLeftBefore.b,
                       "the content rotated: the corner that was \(topLeftBefore) is now \(topLeftAfter)")
    }

    func testTheEditIsStillReEditableAfterwards() throws {
        try skipUnlessPhotosAuthorized()

        let asset = try createAsset(from: try sidewaysJPEG())
        var adjustments = LumaAdjustments()
        adjustments.warmth = 0.3
        let payload = LumaEditPayload(adjustments: adjustments, intensity: 80)

        let saved = expectation(description: "save")
        LumaPhotoEditor.apply(payload, to: asset) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 60)

        let read = expectation(description: "read back")
        var restored: LumaEditPayload?
        LumaPhotoEditor.storedPayload(for: asset) { payload in
            restored = payload
            read.fulfill()
        }
        wait(for: [read], timeout: 30)

        let recovered = try XCTUnwrap(restored, "the recipe did not survive the save")
        XCTAssertEqual(recovered.recipe.base.warmth, 0.3, accuracy: 1e-4)
        XCTAssertEqual(recovered.intensity, 80, accuracy: 1e-4)
    }
}
