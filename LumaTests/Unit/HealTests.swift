//
//  HealTests.swift
//  LumaTests
//
//  Retouching: does the blemish go away, does the source search find clean
//  pixels, and does a spot survive a round-trip through a recipe.
//

import XCTest
import CoreImage
import UIKit
@testable import Luma

final class HealTests: XCTestCase {

    private var context: CIContext!

    override func setUp() {
        super.setUp()
        context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) as Any])
    }

    override func tearDown() {
        context = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    private let size = 128

    /// A flat mid-grey field with one dark blot in it, drawn at the given
    /// normalized centre.
    private func blemished(at centre: NormalizedPoint,
                           radius: Float = 0.06,
                           level: CGFloat = 0.15) -> CIImage {
        let side = CGFloat(size)
        let field = CIImage(color: CIColor(red: 0.55, green: 0.55, blue: 0.55))
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        let blot = CIImage(color: CIColor(red: level, green: level, blue: level))
        let pixelRadius = CGFloat(radius) * side
        // Normalized y runs from the top; Core Image's origin is at the bottom.
        let rect = CGRect(x: CGFloat(centre.x) * side - pixelRadius,
                          y: CGFloat(1 - centre.y) * side - pixelRadius,
                          width: pixelRadius * 2, height: pixelRadius * 2)
        return blot.cropped(to: rect).composited(over: field)
    }

    private func sample(_ image: CIImage, at point: NormalizedPoint) -> Float {
        let side = CGFloat(size)
        let x = Int(CGFloat(point.x) * side)
        let y = Int(CGFloat(1 - point.y) * side)
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixel.withUnsafeMutableBytes { raw in
            context.render(image,
                           toBitmap: raw.baseAddress!,
                           rowBytes: 4,
                           bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8,
                           colorSpace: space)
        }
        return Float(pixel[0]) / 255
    }

    // MARK: - Rendering

    func testASpotReplacesTheBlemishWithItsSurroundings() {
        let centre = NormalizedPoint(x: 0.5, y: 0.5)
        let image = blemished(at: centre)
        XCTAssertLessThan(sample(image, at: centre), 0.3, "fixture should start dark in the middle")

        let spot = HealSpot(center: centre, radius: 0.08,
                            sourceOffset: NormalizedPoint(x: 0.3, y: 0),
                            fill: .clone)
        let healed = HealRenderer.apply([spot], to: image)

        XCTAssertGreaterThan(sample(healed, at: centre), 0.45,
                             "the blot should be replaced by the surrounding field")
    }

    func testHealingLeavesTheRestOfThePhotoAlone() {
        let image = blemished(at: NormalizedPoint(x: 0.3, y: 0.3))
        let spot = HealSpot(center: NormalizedPoint(x: 0.3, y: 0.3), radius: 0.08,
                            sourceOffset: NormalizedPoint(x: 0.35, y: 0.35),
                            fill: .clone)
        let healed = HealRenderer.apply([spot], to: image)

        let far = NormalizedPoint(x: 0.85, y: 0.85)
        XCTAssertEqual(sample(healed, at: far), sample(image, at: far), accuracy: 0.01)
    }

    /// A source that overlaps its own spot would paste the blemish back
    /// over itself, so it is dropped rather than rendered.
    func testADegenerateSpotIsSkipped() {
        let centre = NormalizedPoint(x: 0.5, y: 0.5)
        let image = blemished(at: centre)
        let spot = HealSpot(center: centre, radius: 0.1,
                            sourceOffset: NormalizedPoint(x: 0.01, y: 0),
                            fill: .clone)
        XCTAssertTrue(spot.isDegenerate)

        let healed = HealRenderer.apply([spot], to: image)
        XCTAssertEqual(sample(healed, at: centre), sample(image, at: centre), accuracy: 0.01)
    }

    func testAnEmptySpotListIsTheSameImage() {
        let image = blemished(at: NormalizedPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(HealRenderer.apply([], to: image), image)
    }

    /// Two spots both land — the second sees what the first produced, so a
    /// chain of repairs has to survive compositing.
    func testSpotsStack() {
        let first = NormalizedPoint(x: 0.3, y: 0.5)
        let second = NormalizedPoint(x: 0.7, y: 0.5)
        var image = blemished(at: first)
        image = HealRenderer.apply([], to: image)
        let both = blemished(at: second).cropped(to: image.extent)
        // Darken both places by compositing the two fixtures' minimum.
        let combined = CIFilter(name: "CIDarkenBlendMode",
                                parameters: [kCIInputImageKey: both,
                                             kCIInputBackgroundImageKey: image])!.outputImage!

        let healed = HealRenderer.apply([
            HealSpot(center: first, radius: 0.08,
                     sourceOffset: NormalizedPoint(x: 0, y: 0.3), fill: .clone),
            HealSpot(center: second, radius: 0.08,
                     sourceOffset: NormalizedPoint(x: 0, y: 0.3), fill: .clone)
        ], to: combined)

        XCTAssertGreaterThan(sample(healed, at: first), 0.45)
        XCTAssertGreaterThan(sample(healed, at: second), 0.45)
    }

    /// The default path: synthesis rather than cloning, on a spot sized to
    /// cover the blemish.
    func testAContentAwareSpotRebuildsTheField() {
        let centre = NormalizedPoint(x: 0.5, y: 0.5)
        // Generous radius: the spot has to actually contain the blemish.
        let image = blemished(at: centre, radius: 0.05)
        let spot = HealSpot(center: centre, radius: 0.1, fill: .contentAware)
        let healed = HealRenderer.apply([spot], to: image)
        XCTAssertGreaterThan(sample(healed, at: centre), 0.45,
                             "the field around the blot should be rebuilt over it")
    }

    /// A limit worth stating: synthesis samples from whatever surrounds the
    /// spot, so a spot smaller than the blemish rebuilds the hole partly out
    /// of the blemish's own leftovers. Cloning from a distant source does
    /// not have this failure, which is one reason Clone remains available.
    func testAContentAwareSpotSmallerThanTheBlemishSamplesTheBlemish() {
        let centre = NormalizedPoint(x: 0.5, y: 0.5)
        let image = blemished(at: centre, radius: 0.12)
        let spot = HealSpot(center: centre, radius: 0.03, fill: .contentAware)
        let healed = HealRenderer.apply([spot], to: image)
        XCTAssertLessThan(sample(healed, at: centre), 0.45,
                          "documents the limitation rather than pretending it is not there")
    }

    // MARK: - Source search

    /// The automatic source has to land on clean field, not back on the
    /// blemish it is meant to replace.
    func testTheAutomaticSourceAvoidsTheBlemish() throws {
        let centre = NormalizedPoint(x: 0.5, y: 0.5)
        let radius: Float = 0.06
        let cg = try XCTUnwrap(context.createCGImage(blemished(at: centre, radius: radius),
                                                     from: CGRect(x: 0, y: 0, width: size, height: size)))
        let offset = HealRenderer.bestSourceOffset(for: centre, radius: radius, in: UIImage(cgImage: cg))

        let distance = hypot(offset.x, offset.y)
        XCTAssertGreaterThan(distance, radius * 1.5,
                             "the source must clear the blemish it is replacing")
        let source = NormalizedPoint(x: centre.x + offset.x, y: centre.y + offset.y)
        XCTAssertGreaterThan(source.x, 0)
        XCTAssertLessThan(source.x, 1)
        XCTAssertGreaterThan(source.y, 0)
        XCTAssertLessThan(source.y, 1)
    }

    /// With a second blot sitting where the nearest candidate would be, the
    /// search has to pick a different direction.
    func testTheAutomaticSourceAvoidsASecondBlemish() throws {
        let centre = NormalizedPoint(x: 0.5, y: 0.5)
        let radius: Float = 0.05
        let decoy = NormalizedPoint(x: 0.5 + radius * 2.4, y: 0.5)
        let field = blemished(at: centre, radius: radius)
        let other = blemished(at: decoy, radius: radius).cropped(to: field.extent)
        let combined = CIFilter(name: "CIDarkenBlendMode",
                                parameters: [kCIInputImageKey: other,
                                             kCIInputBackgroundImageKey: field])!.outputImage!
        let cg = try XCTUnwrap(context.createCGImage(combined,
                                                     from: CGRect(x: 0, y: 0, width: size, height: size)))

        let offset = HealRenderer.bestSourceOffset(for: centre, radius: radius, in: UIImage(cgImage: cg))
        let source = NormalizedPoint(x: centre.x + offset.x, y: centre.y + offset.y)
        XCTAssertGreaterThan(hypot(source.x - decoy.x, source.y - decoy.y), radius * 1.5,
                             "the source should not land on the other blot")
    }

    // MARK: - The model

    func testSanitizingClampsIntoTheFrame() {
        let spot = HealSpot(center: NormalizedPoint(x: 1.8, y: -0.4),
                            radius: 9, feather: 4).sanitized()
        XCTAssertEqual(spot.center.x, 1, accuracy: 0.0001)
        XCTAssertEqual(spot.center.y, 0, accuracy: 0.0001)
        XCTAssertEqual(spot.radius, HealSpot.maximumRadius, accuracy: 0.0001)
        XCTAssertEqual(spot.feather, 1, accuracy: 0.0001)
    }

    /// Intensity fades a look. A repair is either done or it isn't — half a
    /// repair is a smudge — so retouching rides through untouched, exactly
    /// like the crop.
    func testIntensityDoesNotFadeRetouch() {
        let spot = HealSpot(center: NormalizedPoint(x: 0.4, y: 0.4))
        var recipe = LumaRecipe(base: LumaAdjustments(), retouch: [spot])
        recipe.base.exposure = 0.5

        XCTAssertEqual(recipe.scaled(by: 0.5).retouch, [spot])
        XCTAssertEqual(recipe.scaled(by: 0).retouch, [spot])
    }

    func testARecipeWithOnlyRetouchIsNotIdentity() {
        let recipe = LumaRecipe(retouch: [HealSpot(center: NormalizedPoint(x: 0.5, y: 0.5))])
        XCTAssertFalse(recipe.isIdentity)
    }

    /// A spot that could never do anything shouldn't make a recipe claim to
    /// be an edit.
    func testADegenerateSpotAloneIsStillIdentity() {
        let spot = HealSpot(center: NormalizedPoint(x: 0.5, y: 0.5),
                            radius: 0.1,
                            sourceOffset: NormalizedPoint(x: 0, y: 0),
                            fill: .clone)
        XCTAssertTrue(LumaRecipe(retouch: [spot]).isIdentity)
    }

    func testSpotsSurviveARoundTrip() throws {
        let recipe = LumaRecipe(retouch: [
            HealSpot(center: NormalizedPoint(x: 0.25, y: 0.75), radius: 0.03,
                     sourceOffset: NormalizedPoint(x: -0.1, y: 0.05), feather: 0.4)
        ])
        let data = try JSONEncoder().encode(recipe)
        let decoded = try JSONDecoder().decode(LumaRecipe.self, from: data)
        XCTAssertEqual(decoded, recipe)
    }

    /// Recipes written before retouching existed have no `retouch` key.
    func testARecipeWithoutRetouchStillDecodes() throws {
        let json = Data(#"{"base":{"exposure":0.25},"layers":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(LumaRecipe.self, from: json)
        XCTAssertTrue(decoded.retouch.isEmpty)
        XCTAssertEqual(decoded.base.exposure, 0.25, accuracy: 0.0001)
    }
}
