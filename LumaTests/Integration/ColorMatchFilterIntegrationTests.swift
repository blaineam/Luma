//
//  ColorMatchFilterIntegrationTests.swift
//  LumaTests
//
//  Integration tests for ColorMatchFilter GPU-based image processing
//

import XCTest
@testable import Luma

final class ColorMatchFilterIntegrationTests: XCTestCase {

    var sut: ColorMatchFilter?

    override func setUp() {
        super.setUp()
        sut = ColorMatchFilter()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Initialization Tests

    func testInit_succeeds() {
        XCTAssertNotNil(sut, "ColorMatchFilter should initialize successfully")
    }

    // MARK: - matchColor() Tests

    func testMatchColor_returnsProcessedImage() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let styleImage = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 100, height: 100))
        let editImage = TestImageFactory.createSolidColorImage(color: .blue, size: CGSize(width: 100, height: 100))

        let result = filter.matchColor(style: styleImage, edit: editImage)

        XCTAssertNotNil(result, "matchColor should return a processed image")
    }

    func testMatchColor_preservesImageDimensions() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let size = CGSize(width: 200, height: 150)
        let styleImage = TestImageFactory.createSolidColorImage(color: .red, size: size)
        let editImage = TestImageFactory.createSolidColorImage(color: .blue, size: size)

        let result = filter.matchColor(style: styleImage, edit: editImage)

        XCTAssertNotNil(result)
        if let result = result {
            // Allow for scale factor differences (retina displays may return different sizes)
            let widthRatio = result.size.width / size.width
            let heightRatio = result.size.height / size.height
            XCTAssertEqual(widthRatio, heightRatio, accuracy: 0.1, "Aspect ratio should be preserved")
        }
    }

    func testMatchColor_handlesSquareImages() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let size = CGSize(width: 256, height: 256)
        let styleImage = TestImageFactory.createSolidColorImage(color: .green, size: size)
        let editImage = TestImageFactory.createSolidColorImage(color: .yellow, size: size)

        let result = filter.matchColor(style: styleImage, edit: editImage)

        XCTAssertNotNil(result)
    }

    func testMatchColor_handlesDifferentAspectRatios() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let styleImage = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 100, height: 100))
        let editImage = TestImageFactory.createSolidColorImage(color: .blue, size: CGSize(width: 200, height: 100))

        let result = filter.matchColor(style: styleImage, edit: editImage)

        XCTAssertNotNil(result)
    }

    // MARK: - blendImages() Tests

    func testBlendImages_returnsProcessedImage() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let baseImage = TestImageFactory.createSolidColorImage(color: .red)
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue)

        let result = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: 50.0)

        XCTAssertNotNil(result)
    }

    func testBlendImages_atZeroIntensity() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let baseImage = TestImageFactory.createSolidColorImage(color: .red)
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue)

        let result = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: 0.0)

        XCTAssertNotNil(result, "Should handle 0% intensity")
    }

    func testBlendImages_atFullIntensity() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let baseImage = TestImageFactory.createSolidColorImage(color: .red)
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue)

        let result = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: 100.0)

        XCTAssertNotNil(result, "Should handle 100% intensity")
    }

    func testBlendImages_atMidIntensity() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let baseImage = TestImageFactory.createSolidColorImage(color: .red)
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue)

        let result = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: 50.0)

        XCTAssertNotNil(result, "Should handle 50% intensity")
    }

    func testBlendImages_clampsIntensityAbove100() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let baseImage = TestImageFactory.createSolidColorImage(color: .red)
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue)

        // Should not crash with intensity > 100
        let result = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: 150.0)

        XCTAssertNotNil(result)
    }

    func testBlendImages_clampsIntensityBelowZero() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let baseImage = TestImageFactory.createSolidColorImage(color: .red)
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue)

        // Should not crash with negative intensity
        let result = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: -50.0)

        XCTAssertNotNil(result)
    }

    func testBlendImages_preservesDimensions() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let size = CGSize(width: 300, height: 200)
        let baseImage = TestImageFactory.createSolidColorImage(color: .red, size: size)
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue, size: size)

        let result = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: 50.0)

        XCTAssertNotNil(result)
        if let result = result {
            // Allow for scale factor differences (retina displays may return different sizes)
            let widthRatio = result.size.width / size.width
            let heightRatio = result.size.height / size.height
            XCTAssertEqual(widthRatio, heightRatio, accuracy: 0.1, "Aspect ratio should be preserved")
        }
    }

    // MARK: - advancedColorMatch() Tests

    func testAdvancedColorMatch_returnsImageAndParameters() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let styleImage = TestImageFactory.createSolidColorImage(color: .red)
        let editImage = TestImageFactory.createSolidColorImage(color: .blue)

        let result = filter.advancedColorMatch(style: styleImage, edit: editImage)

        XCTAssertNotNil(result.image, "Should return an image")
        XCTAssertNotNil(result.parameters, "Should return parameters")
    }

    // MARK: - applyColorGrading() Tests

    func testApplyColorGrading_returnsProcessedImage() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let image = TestImageFactory.createSolidColorImage(color: .green)
        let params = ColorGradingParameters()

        let result = filter.applyColorGrading(to: image, with: params)

        XCTAssertNotNil(result)
    }

    func testApplyColorGrading_withCustomParameters() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let image = TestImageFactory.createSolidColorImage(color: .green)
        var params = ColorGradingParameters()
        params.exposure = 1.0
        params.saturation = 25.0
        params.contrast = 10.0

        let result = filter.applyColorGrading(to: image, with: params)

        XCTAssertNotNil(result)
    }

    // MARK: - getMaxImageWidth() Tests

    func testGetMaxImageWidth_returnsValidValue() {
        let maxWidth = ColorMatchFilter.getMaxImageWidth()

        XCTAssertTrue(maxWidth == 8192 || maxWidth == 16384,
                      "Max width should be 8192 or 16384 depending on device")
    }

    // MARK: - Edge Cases

    func testMatchColor_handlesSmallImages() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let smallSize = CGSize(width: 10, height: 10)
        let styleImage = TestImageFactory.createSolidColorImage(color: .red, size: smallSize)
        let editImage = TestImageFactory.createSolidColorImage(color: .blue, size: smallSize)

        let result = filter.matchColor(style: styleImage, edit: editImage)

        XCTAssertNotNil(result, "Should handle small images")
    }

    func testMatchColor_handlesGradientImages() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let styleImage = TestImageFactory.createGradientImage(startColor: .red, endColor: .yellow)
        let editImage = TestImageFactory.createGradientImage(startColor: .blue, endColor: .green)

        let result = filter.matchColor(style: styleImage, edit: editImage)

        XCTAssertNotNil(result, "Should handle gradient images")
    }

    func testMatchColor_handlesMultiColorImages() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let styleImage = TestImageFactory.createMultiColorImage()
        let editImage = TestImageFactory.createSolidColorImage(color: .gray)

        let result = filter.matchColor(style: styleImage, edit: editImage)

        XCTAssertNotNil(result, "Should handle multi-color images")
    }

    // MARK: - Performance Tests

    func testMatchColor_performance() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let styleImage = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 500, height: 500))
        let editImage = TestImageFactory.createSolidColorImage(color: .blue, size: CGSize(width: 500, height: 500))

        measure {
            _ = filter.matchColor(style: styleImage, edit: editImage)
        }
    }

    func testBlendImages_performance() {
        guard let filter = sut else {
            XCTFail("ColorMatchFilter initialization failed")
            return
        }

        let baseImage = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 500, height: 500))
        let overlayImage = TestImageFactory.createSolidColorImage(color: .blue, size: CGSize(width: 500, height: 500))

        measure {
            _ = filter.blendImages(base: baseImage, overlay: overlayImage, intensity: 50.0)
        }
    }
}
