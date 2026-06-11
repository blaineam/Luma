//
//  ImageMatcherTests.swift
//  LumaTests
//
//  Unit tests for ImageMatcher image similarity matching
//

import XCTest
@testable import Luma

final class ImageMatcherTests: XCTestCase {

    var sut: ImageMatcher!

    override func setUp() {
        super.setUp()
        sut = ImageMatcher()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - findBestMatch() Tests

    func testFindBestMatch_returnsNilForEmptyStyleImages() {
        let editImage = TestImageFactory.createSolidColorImage(color: .red)

        let result = sut.findBestMatch(editImage: editImage, styleImages: [:])

        XCTAssertNil(result.0, "ID should be nil for empty style images")
        XCTAssertNil(result.1, "Image should be nil for empty style images")
        XCTAssertEqual(result.2, 0.0, "Score should be 0.0 for empty style images")
    }

    func testFindBestMatch_returnsBestMatchFromSingleStyle() {
        let editImage = TestImageFactory.createSolidColorImage(color: .red)
        let styleImage = TestImageFactory.createSolidColorImage(color: .red)
        let styleImages = ["red-style": styleImage]

        let result = sut.findBestMatch(editImage: editImage, styleImages: styleImages)

        XCTAssertEqual(result.0, "red-style", "Should return the only style ID")
        XCTAssertNotNil(result.1, "Should return the style image")
        XCTAssertGreaterThan(result.2, 0.0, "Score should be positive")
    }

    func testFindBestMatch_identicalImagesHaveHighScore() {
        let testImage = TestImageFactory.createSolidColorImage(color: .green)
        let styleImages = ["identical": testImage]

        let result = sut.findBestMatch(editImage: testImage, styleImages: styleImages)

        XCTAssertEqual(result.0, "identical")
        XCTAssertGreaterThan(result.2, 50.0, "Identical images should have high similarity score")
    }

    func testFindBestMatch_differentColorImagesHaveLowerScore() {
        let redImage = TestImageFactory.createSolidColorImage(color: .red)
        let blueImage = TestImageFactory.createSolidColorImage(color: .blue)
        let styleImages = ["blue": blueImage]

        let result = sut.findBestMatch(editImage: redImage, styleImages: styleImages)

        // Different colors should still match but with lower score
        XCTAssertNotNil(result.0)
        XCTAssertLessThan(result.2, 95.0, "Different colors should have lower score than identical")
    }

    func testFindBestMatch_selectsSimilarColorOverDifferent() {
        let redEditImage = TestImageFactory.createSolidColorImage(color: .red)
        let redStyleImage = TestImageFactory.createSolidColorImage(color: UIColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0))
        let blueStyleImage = TestImageFactory.createSolidColorImage(color: .blue)

        let styleImages = [
            "similar-red": redStyleImage,
            "different-blue": blueStyleImage
        ]

        let result = sut.findBestMatch(editImage: redEditImage, styleImages: styleImages)

        XCTAssertEqual(result.0, "similar-red", "Should select the more similar color")
    }

    // MARK: - findMatches() Tests

    func testFindMatches_returnsEmptyForEmptyStyleImages() {
        let editImage = TestImageFactory.createSolidColorImage(color: .red)

        let result = sut.findMatches(editImage: editImage, styleImages: [:])

        XCTAssertTrue(result.isEmpty, "Should return empty array for no styles")
    }

    func testFindMatches_returnsAllStyles() {
        let editImage = TestImageFactory.createSolidColorImage(color: .red)
        let styleImages = [
            "style1": TestImageFactory.createSolidColorImage(color: .red),
            "style2": TestImageFactory.createSolidColorImage(color: .blue),
            "style3": TestImageFactory.createSolidColorImage(color: .green)
        ]

        let result = sut.findMatches(editImage: editImage, styleImages: styleImages)

        XCTAssertEqual(result.count, 3, "Should return all styles")
    }

    func testFindMatches_returnsSortedByScoreDescending() {
        let editImage = TestImageFactory.createSolidColorImage(color: .red)
        let styleImages = [
            "red": TestImageFactory.createSolidColorImage(color: .red),
            "blue": TestImageFactory.createSolidColorImage(color: .blue),
            "green": TestImageFactory.createSolidColorImage(color: .green)
        ]

        let results = sut.findMatches(editImage: editImage, styleImages: styleImages)

        // Verify sorted by score descending
        for i in 0..<(results.count - 1) {
            XCTAssertGreaterThanOrEqual(results[i].2, results[i + 1].2,
                "Results should be sorted by score descending")
        }
    }

    func testFindMatches_allResultsHaveValidData() {
        let editImage = TestImageFactory.createSolidColorImage(color: .red)
        let styleImages = [
            "style1": TestImageFactory.createSolidColorImage(color: .red),
            "style2": TestImageFactory.createSolidColorImage(color: .blue)
        ]

        let results = sut.findMatches(editImage: editImage, styleImages: styleImages)

        for result in results {
            XCTAssertFalse(result.0.isEmpty, "ID should not be empty")
            XCTAssertNotNil(result.1, "Image should not be nil")
            XCTAssertGreaterThanOrEqual(result.2, 0.0, "Score should be >= 0")
            XCTAssertLessThanOrEqual(result.2, 95.0, "Score should be capped at 95")
        }
    }

    func testFindMatches_ranksMostSimilarFixtureFirst_deterministically() {
        // Fixtures with widely separated histograms so the (small) score
        // jitter can never reorder them: identical red ≫ near-red ≫ blue.
        let editImage = TestImageFactory.createSolidColorImage(color: .red)
        let styleImages = [
            "identical-red": TestImageFactory.createSolidColorImage(color: .red),
            "near-red": TestImageFactory.createSolidColorImage(color: UIColor(red: 0.8, green: 0.15, blue: 0.15, alpha: 1.0)),
            "different-blue": TestImageFactory.createSolidColorImage(color: .blue)
        ]

        // The full best-first ordering must be stable across repeated runs.
        for _ in 0..<3 {
            let results = sut.findMatches(editImage: editImage, styleImages: styleImages)
            XCTAssertEqual(results.map { $0.0 }, ["identical-red", "near-red", "different-blue"],
                           "Ranking must order styles by similarity, best first")
        }
    }

    func testFindBestMatch_agreesWithRankOneOfFindMatches() {
        let editImage = TestImageFactory.createSolidColorImage(color: .green)
        let styleImages = [
            "green": TestImageFactory.createSolidColorImage(color: .green),
            "blue": TestImageFactory.createSolidColorImage(color: .blue)
        ]

        let best = sut.findBestMatch(editImage: editImage, styleImages: styleImages)
        let ranked = sut.findMatches(editImage: editImage, styleImages: styleImages)

        XCTAssertEqual(best.0, ranked.first?.0, "findBestMatch must be rank 1 of findMatches")
        XCTAssertEqual(best.0, "green")
    }

    // MARK: - Edge Cases

    func testFindBestMatch_handlesGrayscaleImages() {
        let grayEdit = TestImageFactory.createGrayscaleImage(brightness: 0.5)
        let grayStyle = TestImageFactory.createGrayscaleImage(brightness: 0.5)
        let styleImages = ["gray": grayStyle]

        let result = sut.findBestMatch(editImage: grayEdit, styleImages: styleImages)

        XCTAssertNotNil(result.0, "Should handle grayscale images")
        XCTAssertGreaterThan(result.2, 0.0)
    }

    func testFindBestMatch_handlesSmallImages() {
        let smallEdit = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 10, height: 10))
        let smallStyle = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 10, height: 10))
        let styleImages = ["small": smallStyle]

        let result = sut.findBestMatch(editImage: smallEdit, styleImages: styleImages)

        XCTAssertNotNil(result.0, "Should handle small images")
    }

    func testFindBestMatch_handlesLargeImages() {
        let largeEdit = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 1000, height: 1000))
        let largeStyle = TestImageFactory.createSolidColorImage(color: .red, size: CGSize(width: 1000, height: 1000))
        let styleImages = ["large": largeStyle]

        let result = sut.findBestMatch(editImage: largeEdit, styleImages: styleImages)

        XCTAssertNotNil(result.0, "Should handle large images")
    }

    // MARK: - Performance Tests

    func testFindBestMatch_performanceWithManyStyles() {
        let editImage = TestImageFactory.createSolidColorImage(color: .red)
        var styleImages: [String: UIImage] = [:]

        for i in 0..<20 {
            styleImages["style\(i)"] = TestImageFactory.createSolidColorImage(
                color: UIColor(hue: CGFloat(i) / 20.0, saturation: 1.0, brightness: 1.0, alpha: 1.0)
            )
        }

        measure {
            _ = sut.findBestMatch(editImage: editImage, styleImages: styleImages)
        }
    }
}
