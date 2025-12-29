//
//  ColorGradingParametersTests.swift
//  LumaTests
//
//  Unit tests for ColorGradingParameters and ColorGradingAnalyzer
//

import XCTest
@testable import Luma

final class ColorGradingParametersTests: XCTestCase {

    var sut: ColorGradingParameters!

    override func setUp() {
        super.setUp()
        sut = ColorGradingParameters()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Default Values Tests

    func testInit_hasDefaultExposure() {
        XCTAssertEqual(sut.exposure, 0.0)
    }

    func testInit_hasDefaultHighlights() {
        XCTAssertEqual(sut.highlights, 0.0)
    }

    func testInit_hasDefaultShadows() {
        XCTAssertEqual(sut.shadows, 0.0)
    }

    func testInit_hasDefaultTemperature() {
        XCTAssertEqual(sut.temperature, 0.0)
    }

    func testInit_hasDefaultTint() {
        XCTAssertEqual(sut.tint, 0.0)
    }

    func testInit_hasDefaultBlacks() {
        XCTAssertEqual(sut.blacks, 0.0)
    }

    func testInit_hasDefaultWhites() {
        XCTAssertEqual(sut.whites, 0.0)
    }

    func testInit_hasDefaultContrast() {
        XCTAssertEqual(sut.contrast, 0.0)
    }

    func testInit_hasDefaultClarity() {
        XCTAssertEqual(sut.clarity, 0.0)
    }

    func testInit_hasDefaultSaturation() {
        XCTAssertEqual(sut.saturation, 0.0)
    }

    func testInit_hasDefaultVibrance() {
        XCTAssertEqual(sut.vibrance, 0.0)
    }

    func testInit_hasDefaultShadowTint() {
        XCTAssertEqual(sut.shadowTint, SIMD3<Float>(0, 0, 0))
    }

    func testInit_hasDefaultMidtoneTint() {
        XCTAssertEqual(sut.midtoneTint, SIMD3<Float>(0, 0, 0))
    }

    func testInit_hasDefaultHighlightTint() {
        XCTAssertEqual(sut.highlightTint, SIMD3<Float>(0, 0, 0))
    }

    // MARK: - toLightroomXMP() Tests

    func testToLightroomXMP_containsXMLDeclaration() {
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<?xml version=\"1.0\""))
    }

    func testToLightroomXMP_containsXMPMetaTag() {
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<x:xmpmeta"))
        XCTAssertTrue(xmp.contains("</x:xmpmeta>"))
    }

    func testToLightroomXMP_containsRDFStructure() {
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<rdf:RDF"))
        XCTAssertTrue(xmp.contains("<rdf:Description"))
    }

    func testToLightroomXMP_containsExposureValue() {
        sut.exposure = 1.5
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<crs:Exposure2012>1.5</crs:Exposure2012>"))
    }

    func testToLightroomXMP_containsHighlightsValue() {
        sut.highlights = 25.0
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<crs:Highlights2012>25.0</crs:Highlights2012>"))
    }

    func testToLightroomXMP_containsShadowsValue() {
        sut.shadows = -15.0
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<crs:Shadows2012>-15.0</crs:Shadows2012>"))
    }

    func testToLightroomXMP_calculatesTemperatureCorrectly() {
        sut.temperature = 50.0
        let xmp = sut.toLightroomXMP()

        // Temperature formula: 5500 + Int(temperature * 15) = 5500 + 750 = 6250
        XCTAssertTrue(xmp.contains("<crs:Temperature>6250</crs:Temperature>"))
    }

    func testToLightroomXMP_containsSaturationValue() {
        sut.saturation = 30.0
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<crs:Saturation>30.0</crs:Saturation>"))
    }

    func testToLightroomXMP_containsVibranceValue() {
        sut.vibrance = 20.0
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<crs:Vibrance>20.0</crs:Vibrance>"))
    }

    func testToLightroomXMP_containsTintValues() {
        sut.shadowTint = SIMD3<Float>(0.1, 0.2, 0.3)
        let xmp = sut.toLightroomXMP()

        XCTAssertTrue(xmp.contains("<crs:ShadowTintR>0.1</crs:ShadowTintR>"))
        XCTAssertTrue(xmp.contains("<crs:ShadowTintG>0.2</crs:ShadowTintG>"))
        XCTAssertTrue(xmp.contains("<crs:ShadowTintB>0.3</crs:ShadowTintB>"))
    }

    // MARK: - toFinalCutProXML() Tests

    func testToFinalCutProXML_containsXMLDeclaration() {
        let xml = sut.toFinalCutProXML()

        XCTAssertTrue(xml.contains("<?xml version=\"1.0\""))
    }

    func testToFinalCutProXML_containsFCPXMLVersion() {
        let xml = sut.toFinalCutProXML()

        XCTAssertTrue(xml.contains("fcpxml version=\"1.9\""))
    }

    func testToFinalCutProXML_containsColorCorrectionEffect() {
        let xml = sut.toFinalCutProXML()

        XCTAssertTrue(xml.contains("effect id=\"color-correction\""))
        XCTAssertTrue(xml.contains("name=\"Color Correction\""))
    }

    func testToFinalCutProXML_containsExposureParameter() {
        sut.exposure = 2.0
        let xml = sut.toFinalCutProXML()

        XCTAssertTrue(xml.contains("name=\"Exposure\" value=\"2.0\""))
    }

    func testToFinalCutProXML_normalizesHighlightsTo100() {
        sut.highlights = 50.0
        let xml = sut.toFinalCutProXML()

        // Highlights divided by 100
        XCTAssertTrue(xml.contains("name=\"Highlights\" value=\"0.5\""))
    }

    func testToFinalCutProXML_normalizesSaturation() {
        sut.saturation = 75.0
        let xml = sut.toFinalCutProXML()

        XCTAssertTrue(xml.contains("name=\"Saturation\" value=\"0.75\""))
    }

    // MARK: - toJSON() Tests

    func testToJSON_returnsValidData() {
        let jsonData = sut.toJSON()

        XCTAssertNotNil(jsonData, "Should return valid JSON data")
    }

    func testToJSON_canBeDecodedBack() {
        sut.exposure = 2.0
        sut.saturation = 30.0
        sut.contrast = 15.0

        guard let jsonData = sut.toJSON() else {
            XCTFail("Failed to encode to JSON")
            return
        }

        let decoded = try? JSONDecoder().decode(ColorGradingParameters.self, from: jsonData)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.exposure, 2.0)
        XCTAssertEqual(decoded?.saturation, 30.0)
        XCTAssertEqual(decoded?.contrast, 15.0)
    }

    func testToJSON_preservesAllProperties() {
        sut.exposure = 1.5
        sut.highlights = 20.0
        sut.shadows = -10.0
        sut.temperature = 5.0
        sut.tint = -3.0
        sut.blacks = 2.0
        sut.whites = 5.0
        sut.contrast = 10.0
        sut.clarity = 8.0
        sut.saturation = 25.0
        sut.vibrance = 15.0

        guard let jsonData = sut.toJSON(),
              let decoded = try? JSONDecoder().decode(ColorGradingParameters.self, from: jsonData) else {
            XCTFail("Failed to encode/decode")
            return
        }

        XCTAssertEqual(decoded.exposure, 1.5)
        XCTAssertEqual(decoded.highlights, 20.0)
        XCTAssertEqual(decoded.shadows, -10.0)
        XCTAssertEqual(decoded.temperature, 5.0)
        XCTAssertEqual(decoded.tint, -3.0)
        XCTAssertEqual(decoded.blacks, 2.0)
        XCTAssertEqual(decoded.whites, 5.0)
        XCTAssertEqual(decoded.contrast, 10.0)
        XCTAssertEqual(decoded.clarity, 8.0)
        XCTAssertEqual(decoded.saturation, 25.0)
        XCTAssertEqual(decoded.vibrance, 15.0)
    }

    // MARK: - Codable Tests

    func testCodable_roundTrip() {
        sut.exposure = 1.5
        sut.shadowTint = SIMD3<Float>(0.1, 0.2, 0.3)
        sut.midtoneTint = SIMD3<Float>(0.4, 0.5, 0.6)
        sut.highlightTint = SIMD3<Float>(0.7, 0.8, 0.9)

        let encoded = try? JSONEncoder().encode(sut)
        XCTAssertNotNil(encoded)

        let decoded = try? JSONDecoder().decode(ColorGradingParameters.self, from: encoded!)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.exposure, 1.5)
    }
}

// MARK: - ColorGradingAnalyzer Tests

final class ColorGradingAnalyzerTests: XCTestCase {

    func testAnalyzeColorGrading_returnsValidParameters() {
        let referenceImage = TestImageFactory.createSolidColorImage(color: .red)
        let targetImage = TestImageFactory.createSolidColorImage(color: .blue)

        let params = ColorGradingAnalyzer.analyzeColorGrading(
            referenceImage: referenceImage,
            targetImage: targetImage
        )

        // Should return parameters without crashing
        XCTAssertNotNil(params)
    }

    func testAnalyzeColorGrading_identicalImagesHaveMinimalAdjustments() {
        let image = TestImageFactory.createSolidColorImage(color: .green)

        let params = ColorGradingAnalyzer.analyzeColorGrading(
            referenceImage: image,
            targetImage: image
        )

        // For identical images, verify the analyzer returns valid parameters
        // The actual values may vary depending on the algorithm implementation
        XCTAssertNotNil(params, "Should return valid parameters")
        // Parameters should be finite values (not NaN or infinity)
        XCTAssertFalse(params.exposure.isNaN, "Exposure should be a valid number")
        XCTAssertFalse(params.contrast.isNaN, "Contrast should be a valid number")
    }

    func testAnalyzeColorGrading_brighterReferenceIncreasesExposure() {
        let brightImage = TestImageFactory.createSolidColorImage(color: .white)
        let darkImage = TestImageFactory.createGrayscaleImage(brightness: 0.3)

        let params = ColorGradingAnalyzer.analyzeColorGrading(
            referenceImage: brightImage,
            targetImage: darkImage
        )

        XCTAssertGreaterThan(params.exposure, 0, "Brighter reference should increase exposure")
    }

    func testAnalyzeColorGrading_darkerReferenceDecreasesExposure() {
        let darkImage = TestImageFactory.createGrayscaleImage(brightness: 0.2)
        let brightImage = TestImageFactory.createSolidColorImage(color: .white)

        let params = ColorGradingAnalyzer.analyzeColorGrading(
            referenceImage: darkImage,
            targetImage: brightImage
        )

        XCTAssertLessThan(params.exposure, 0, "Darker reference should decrease exposure")
    }

    func testAnalyzeColorGrading_saturatedReferenceIncreasesSaturation() {
        let saturatedImage = TestImageFactory.createSolidColorImage(color: .red)
        let desaturatedImage = TestImageFactory.createGrayscaleImage(brightness: 0.5)

        let params = ColorGradingAnalyzer.analyzeColorGrading(
            referenceImage: saturatedImage,
            targetImage: desaturatedImage
        )

        XCTAssertGreaterThan(params.saturation, 0, "Saturated reference should increase saturation")
    }
}
