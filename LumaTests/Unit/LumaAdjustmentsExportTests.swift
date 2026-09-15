//
//  LumaAdjustmentsExportTests.swift
//  LumaTests
//
//  Export formats other software has to be able to read.
//

import XCTest
@testable import Luma

final class LumaAdjustmentsExportTests: XCTestCase {

    private func sample() -> LumaAdjustments {
        var a = LumaAdjustments()
        a.exposure = 0.5          // +1.5 EV
        a.contrast = 0.25
        a.blackPoint = 0.4
        a.saturation = -0.3
        a.warmth = 0.2
        a.colorMixer[.orange] = ColorMixerBand(hue: 0.1, saturation: 0.5, luminance: -0.2)
        a.splitToning.shadowHue = 210
        a.splitToning.shadowStrength = 0.4
        return a
    }

    func testCameraRawXMPCarriesTheScalarSliders() {
        let xmp = sample().toCameraRawXMP()
        XCTAssertTrue(xmp.contains("<crs:Exposure2012>1.50</crs:Exposure2012>"))
        XCTAssertTrue(xmp.contains("<crs:Contrast2012>25</crs:Contrast2012>"))
        XCTAssertTrue(xmp.contains("<crs:Saturation>-30</crs:Saturation>"))
        XCTAssertTrue(xmp.contains("<crs:Temperature>20</crs:Temperature>"))
        // Adobe's Blacks slider runs the other way from Luma's Black Point.
        XCTAssertTrue(xmp.contains("<crs:Blacks2012>-40</crs:Blacks2012>"))
    }

    func testCameraRawXMPOnlyEmitsTouchedHueBands() {
        let xmp = sample().toCameraRawXMP()
        XCTAssertTrue(xmp.contains("SaturationAdjustmentOrange"))
        XCTAssertFalse(xmp.contains("SaturationAdjustmentAqua"))
    }

    func testCameraRawXMPIsWellFormedXML() {
        // XMLDocument is macOS-only; XMLParser is the iOS-available check.
        let parser = XMLParser(data: Data(sample().toCameraRawXMP().utf8))
        XCTAssertTrue(parser.parse(), "malformed XMP: \(parser.parserError?.localizedDescription ?? "unknown")")
    }

    func testSplitToningReachesTheXMP() {
        let xmp = sample().toCameraRawXMP()
        XCTAssertTrue(xmp.contains("<crs:SplitToningShadowHue>210</crs:SplitToningShadowHue>"))
        XCTAssertTrue(xmp.contains("<crs:SplitToningShadowSaturation>40</crs:SplitToningShadowSaturation>"))
    }

    func testJSONRoundTrips() throws {
        let json = try XCTUnwrap(sample().toJSONString())
        let decoded = try JSONDecoder().decode(LumaAdjustments.self, from: Data(json.utf8))
        XCTAssertEqual(decoded, sample())
    }

    func testCubeLUTHasTheRightShape() throws {
        let cube = try XCTUnwrap(sample().toCubeLUT(size: 9, title: "Test Style"))
        let lines = cube.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        XCTAssertTrue(lines.contains("LUT_3D_SIZE 9"))
        XCTAssertTrue(lines.contains("TITLE \"Test Style\""))

        let entries = lines.filter { $0.first?.isNumber == true }
        XCTAssertEqual(entries.count, 9 * 9 * 9)
        for entry in entries {
            let components = entry.split(separator: " ").compactMap { Float($0) }
            XCTAssertEqual(components.count, 3)
            XCTAssertTrue(components.allSatisfy { $0 >= 0 && $0 <= 1 })
        }
    }

    func testIdentityCubeIsTheIdentityTransform() throws {
        let cube = try XCTUnwrap(LumaAdjustments.identity.toCubeLUT(size: 5))
        let entries = cube.split(separator: "\n").map(String.init).filter { $0.first?.isNumber == true }
        XCTAssertEqual(entries.count, 125)
        // Last entry of a .cube is the (1,1,1) corner.
        let last = entries[124].split(separator: " ").compactMap { Float($0) }
        XCTAssertEqual(last[0], 1, accuracy: 0.02)
        XCTAssertEqual(last[1], 1, accuracy: 0.02)
        XCTAssertEqual(last[2], 1, accuracy: 0.02)
        let first = entries[0].split(separator: " ").compactMap { Float($0) }
        XCTAssertEqual(first[0], 0, accuracy: 0.02)
    }

    func testCubeLUTDropsSpatialEffects() throws {
        var a = LumaAdjustments()
        a.vignette = 1
        a.grain = 1
        a.sharpness = 1
        let cube = try XCTUnwrap(a.toCubeLUT(size: 5))
        let entries = cube.split(separator: "\n").map(String.init).filter { $0.first?.isNumber == true }
        let last = entries[124].split(separator: " ").compactMap { Float($0) }
        XCTAssertEqual(last[0], 1, accuracy: 0.02, "a vignette has no per-colour meaning and must not leak into a LUT")
    }
}
