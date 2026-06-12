//
//  StyleEditPipelineIntegrationTests.swift
//  LumaTests
//
//  Runs the REAL intent pipeline (LumaEditPipeline -> ColorMatchFilter on
//  Metal) on fixture images and asserts it produces an actual, different
//  output image — guarding against the style transfer silently no-oping
//  inside the App Intent context (QA: luma.intents.siri-phrase silent no-op).
//

import XCTest
@testable import Luma

final class StyleEditPipelineIntegrationTests: XCTestCase {

    /// Renders an image into a fixed-size RGBA byte buffer so two images can
    /// be compared pixel-for-pixel regardless of their backing storage.
    private func rgbaBytes(of image: UIImage, size: CGSize = CGSize(width: 64, height: 64)) throws -> [UInt8] {
        let width = Int(size.width), height = Int(size.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        try bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw XCTSkip("Could not create comparison bitmap context") }
            UIGraphicsPushContext(context)
            // Flip to UIKit coordinates so draws land identically.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            image.draw(in: CGRect(origin: .zero, size: size))
            UIGraphicsPopContext()
        }
        return bytes
    }

    /// Mean absolute per-channel difference between two equal-length buffers.
    private func meanAbsoluteDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        precondition(a.count == b.count)
        let total = zip(a, b).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) }
        return total / Double(a.count)
    }

    func testDevelop_realPipeline_producesNonNilDifferentImage() throws {
        // Cool-toned "photo" + warm-toned "style": the color match must pull
        // the output visibly away from the input.
        let edit = TestImageFactory.createGradientImage(
            startColor: UIColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 1),
            endColor: UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1),
            size: CGSize(width: 128, height: 96)
        )
        let style = TestImageFactory.createGradientImage(
            startColor: UIColor(red: 0.9, green: 0.5, blue: 0.1, alpha: 1),
            endColor: UIColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1),
            size: CGSize(width: 128, height: 96)
        )

        let developed = try LumaEditPipeline().develop(edit: edit, style: style, intensity: 100)

        XCTAssertGreaterThan(developed.size.width, 0, "Developed image must have real pixel content")
        XCTAssertGreaterThan(developed.size.height, 0)

        let inputBytes = try rgbaBytes(of: edit)
        let outputBytes = try rgbaBytes(of: developed)
        let difference = meanAbsoluteDifference(inputBytes, outputBytes)
        XCTAssertGreaterThan(
            difference, 2.0,
            "Developing at intensity 100 with a strongly different style must visibly change the image (got mean diff \(difference))"
        )
    }

    func testDevelop_realPipeline_intensityZeroStaysCloseToInput() throws {
        // Sanity check on the same path: intensity 0 must NOT replace the
        // photo — output stays close to the input.
        let edit = TestImageFactory.createGradientImage(
            startColor: .blue, endColor: .cyan, size: CGSize(width: 128, height: 96)
        )
        let style = TestImageFactory.createSolidColorImage(color: .orange, size: CGSize(width: 128, height: 96))

        let developed = try LumaEditPipeline().develop(edit: edit, style: style, intensity: 0)

        let difference = try meanAbsoluteDifference(rgbaBytes(of: edit), rgbaBytes(of: developed))
        XCTAssertLessThan(difference, 8.0, "Intensity 0 must keep the original look (got mean diff \(difference))")
    }
}
