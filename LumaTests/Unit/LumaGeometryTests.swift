//
//  LumaGeometryTests.swift
//  LumaTests
//
//  Reframing: the crop rectangle, the quarter turns, the straighten and
//  the keystone — and the guarantee that none of them lets an empty
//  corner into the frame.
//

import XCTest
import CoreImage
@testable import Luma

final class LumaGeometryTests: XCTestCase {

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

    /// Red left half, blue right half, 80×40.
    private func twoTone() -> CIImage {
        let red = CIImage(color: CIColor(red: 0.9, green: 0.1, blue: 0.1))
            .cropped(to: CGRect(x: 0, y: 0, width: 40, height: 40))
        let blue = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.9))
            .cropped(to: CGRect(x: 40, y: 0, width: 40, height: 40))
        return blue.composited(over: red).cropped(to: CGRect(x: 0, y: 0, width: 80, height: 40))
    }

    private func sample(_ image: CIImage, x: Int, y: Int) -> (r: Float, g: Float, b: Float, a: Float) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixel.withUnsafeMutableBytes { raw in
            context.render(image, toBitmap: raw.baseAddress!, rowBytes: 4,
                           bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8, colorSpace: space)
        }
        return (Float(pixel[0]) / 255, Float(pixel[1]) / 255, Float(pixel[2]) / 255, Float(pixel[3]) / 255)
    }

    // MARK: - Model

    func testSanitizeClampsEverything() {
        var geometry = LumaGeometry()
        geometry.straighten = 90
        geometry.quarterTurns = -1
        geometry.verticalPerspective = 4
        geometry.cropWidth = 0.001
        geometry.cropX = 5

        let clean = geometry.sanitized()
        XCTAssertEqual(clean.straighten, 45)
        XCTAssertEqual(clean.quarterTurns, 3, "quarter turns wrap rather than going negative")
        XCTAssertEqual(clean.verticalPerspective, 1)
        XCTAssertEqual(clean.cropWidth, LumaGeometry.minimumCropFraction)
        XCTAssertEqual(clean.cropX, 1 - LumaGeometry.minimumCropFraction, accuracy: 1e-5,
                       "the crop is pushed back inside the frame, not left hanging off it")
    }

    /// Intensity fades a look. Half-cropping a photo is a different picture,
    /// not a weaker version of the same one.
    func testIntensityDoesNotUndoTheFraming() {
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
        geometry.straighten = 5
        var base = LumaAdjustments()
        base.exposure = 0.8
        let recipe = LumaRecipe(geometry: geometry, base: base)

        let faded = recipe.scaled(by: 0.5)
        XCTAssertEqual(faded.geometry, geometry)
        XCTAssertEqual(faded.base.exposure, 0.4, accuracy: 1e-5)

        XCTAssertEqual(recipe.scaled(by: 0).geometry, geometry, "even at zero the framing holds")
    }

    func testARecipeWithFramingIsNotIdentity() {
        var geometry = LumaGeometry()
        geometry.straighten = 2
        XCTAssertFalse(LumaRecipe(geometry: geometry).isIdentity)
        XCTAssertTrue(LumaRecipe().isIdentity)
    }

    func testCodableRoundTripAndBackwardCompatibility() throws {
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.7))
        geometry.quarterTurns = 2
        geometry.isMirrored = true
        geometry.straighten = -3.5
        geometry.verticalPerspective = 0.4

        let recipe = LumaRecipe(geometry: geometry)
        let decoded = try JSONDecoder().decode(LumaRecipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(decoded.geometry, geometry)

        // A recipe written before framing existed has no geometry key.
        let older = Data(#"{"layers":[]}"#.utf8)
        XCTAssertEqual((try? JSONDecoder().decode(LumaRecipe.self, from: older))?.geometry, LumaGeometry())
    }

    func testAspectPresetsAreCentredAndFitInside() {
        // A 2:1 source: a square crop can only use half the width.
        var geometry = LumaGeometry()
        geometry.applyAspect(.square, sourceAspect: 2)
        XCTAssertEqual(geometry.cropHeight, 1, accuracy: 1e-5)
        XCTAssertEqual(geometry.cropWidth, 0.5, accuracy: 1e-5)
        XCTAssertEqual(geometry.cropX, 0.25, accuracy: 1e-5, "centred")

        geometry.applyAspect(.original, sourceAspect: 2)
        XCTAssertEqual(geometry.cropWidth, 1, accuracy: 1e-5)
        XCTAssertEqual(geometry.cropHeight, 1, accuracy: 1e-5)
    }

    func testOrientationCoversEveryTurnAndFlip() {
        var geometry = LumaGeometry()
        var seen = Set<UInt32>()
        for turns in 0..<4 {
            for mirrored in [false, true] {
                geometry.quarterTurns = turns
                geometry.isMirrored = mirrored
                seen.insert(geometry.orientation.rawValue)
            }
        }
        XCTAssertEqual(seen.count, 8, "all eight EXIF orientations are reachable")
    }

    // MARK: - Rendering

    func testACroppedImageStartsAtTheOrigin() {
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        let output = GeometryRenderer.apply(geometry, to: twoTone())
        XCTAssertEqual(output.extent.minX, 0, accuracy: 0.001,
                       "a reframed image should behave like any other image, not carry the source's coordinates")
        XCTAssertEqual(output.extent.minY, 0, accuracy: 0.001)
    }

    func testCroppingKeepsOnlyTheCroppedRegion() {
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0, y: 0, width: 0.5, height: 1))
        let output = GeometryRenderer.apply(geometry, to: twoTone())

        XCTAssertEqual(output.extent.width, 40, accuracy: 1)
        XCTAssertEqual(output.extent.height, 40, accuracy: 1)
        let pixel = sample(output, x: 20, y: 20)
        XCTAssertGreaterThan(pixel.r, 0.7, "the left half is the red half")
        XCTAssertLessThan(pixel.b, 0.3)
    }

    func testAQuarterTurnSwapsTheDimensions() {
        var geometry = LumaGeometry()
        geometry.quarterTurns = 1
        let output = GeometryRenderer.apply(geometry, to: twoTone())
        XCTAssertEqual(output.extent.width, 40, accuracy: 1)
        XCTAssertEqual(output.extent.height, 80, accuracy: 1)
    }

    func testMirroringSwapsTheSides() {
        var geometry = LumaGeometry()
        geometry.isMirrored = true
        let output = GeometryRenderer.apply(geometry, to: twoTone())
        let left = sample(output, x: 10, y: 20)
        XCTAssertGreaterThan(left.b, 0.7, "the blue half is on the left once flipped")
    }

    func testStraighteningKeepsTheCropSize() {
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
        geometry.straighten = 7
        let output = GeometryRenderer.apply(geometry, to: twoTone())
        XCTAssertEqual(output.extent.width, 64, accuracy: 1, "the crop window does not move when the picture turns")
        XCTAssertEqual(output.extent.height, 32, accuracy: 1)
    }

    /// The point of the covering zoom: a straightened photo must not show
    /// the empty corners the rotation creates.
    func testStraighteningNeverLetsAnEmptyCornerIn() {
        for angle in [Float(-45), -20, -7, 7, 20, 45] {
            var geometry = LumaGeometry()
            geometry.straighten = angle
            let output = GeometryRenderer.apply(geometry, to: twoTone())
            for corner in [(1, 1), (78, 1), (1, 38), (78, 38)] {
                let pixel = sample(output, x: corner.0, y: corner.1)
                XCTAssertGreaterThan(pixel.a, 0.99,
                                     "a transparent corner at \(corner) after straightening \(angle)°")
            }
        }
    }

    func testPerspectiveNeverLetsAnEmptyCornerIn() {
        for vertical in [Float(-1), -0.5, 0.5, 1] {
            var geometry = LumaGeometry()
            geometry.verticalPerspective = vertical
            let output = GeometryRenderer.apply(geometry, to: twoTone())
            for corner in [(1, 1), (78, 1), (1, 38), (78, 38)] {
                let pixel = sample(output, x: corner.0, y: corner.1)
                XCTAssertGreaterThan(pixel.a, 0.99,
                                     "a transparent corner at \(corner) with vertical perspective \(vertical)")
            }
        }
    }

    func testTheCoveringScaleIsTheSmallestOneThatWorks() {
        let size = CGSize(width: 80, height: 40)
        let quad = GeometryRenderer.Quad(rect: CGRect(origin: .zero, size: size))
        let crop = CGRect(origin: .zero, size: size)
        let angle = CGFloat.pi / 12
        let centre = CGPoint(x: crop.midX, y: crop.midY)

        let scale = GeometryRenderer.coveringScale(quad: quad, crop: crop, centre: centre, angle: angle)
        XCTAssertGreaterThan(scale, 1, "a rotated frame has to zoom to cover")

        func covers(_ s: CGFloat) -> Bool {
            let transform = CGAffineTransform(translationX: centre.x, y: centre.y)
                .scaledBy(x: s, y: s).rotated(by: angle)
                .translatedBy(x: -centre.x, y: -centre.y)
            return quad.applying(transform).contains(crop)
        }
        XCTAssertTrue(covers(scale))
        XCTAssertFalse(covers(scale * 0.97), "and not more than it has to")
    }

    func testAnIdentityGeometryIsLeftAlone() {
        let input = twoTone()
        XCTAssertEqual(GeometryRenderer.apply(LumaGeometry(), to: input).extent, input.extent)
    }

    // MARK: - Through the full pipeline

    func testTheRecipeCropsBeforeItGrades() {
        var geometry = LumaGeometry()
        geometry.setCropRect(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        var base = LumaAdjustments()
        base.exposure = 0.3
        let output = renderer.apply(LumaRecipe(geometry: geometry, base: base), to: twoTone())

        XCTAssertEqual(output.extent.width, 40, accuracy: 1)
        let pixel = sample(output, x: 20, y: 20)
        XCTAssertGreaterThan(pixel.b, 0.7, "the right half is the blue half")
    }

    func testAutoStraightenDeclinesRatherThanClaimingZero() {
        // A flat two-tone field has no horizon; the answer is "don't know",
        // not "already level".
        XCTAssertNil(AutoStraighten.angle(for: twoTone()))
    }
}
