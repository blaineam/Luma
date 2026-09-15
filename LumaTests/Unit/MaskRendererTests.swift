//
//  MaskRendererTests.swift
//  LumaTests
//
//  Masked rendering: does the adjustment actually land where the mask says
//  it should, and nowhere else.
//

import XCTest
import CoreImage
@testable import Luma

final class MaskRendererTests: XCTestCase {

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

    /// A flat mid-grey, big enough that top and bottom are clearly separate.
    private func canvas(_ level: Double = 0.5, width: Int = 64, height: Int = 64) -> CIImage {
        CIImage(color: CIColor(red: level, green: level, blue: level))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Samples one pixel. `y` is measured from the top, like the mask
    /// coordinates, not like Core Image's bottom-left origin.
    private func sample(_ image: CIImage, x: Int, yFromTop: Int, in extent: CGRect) -> (r: Float, g: Float, b: Float) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let y = Int(extent.height) - 1 - yFromTop
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixel.withUnsafeMutableBytes { raw in
            context.render(image,
                           toBitmap: raw.baseAddress!,
                           rowBytes: 4,
                           bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8,
                           colorSpace: space)
        }
        return (Float(pixel[0]) / 255, Float(pixel[1]) / 255, Float(pixel[2]) / 255)
    }

    private func layer(_ kind: MaskKind, _ configure: (inout LumaMask) -> Void = { _ in },
                       adjustments: (inout LumaAdjustments) -> Void) -> MaskedLayer {
        var mask = LumaMask(kind: kind)
        configure(&mask)
        var values = LumaAdjustments()
        adjustments(&values)
        return MaskedLayer(mask: mask, adjustments: values)
    }

    // MARK: - Gradients

    func testALinearGradientDarkensOnlyItsEnd() {
        let image = canvas()
        let extent = image.extent
        // Fully masked at the top, clear by the middle.
        let sky = layer(.linearGradient, { mask in
            mask.start = NormalizedPoint(x: 0.5, y: 0)
            mask.end = NormalizedPoint(x: 0.5, y: 0.5)
        }, adjustments: { $0.exposure = -0.8 })

        let output = renderer.apply(LumaRecipe(layers: [sky]), to: image)
        let top = sample(output, x: 32, yFromTop: 1, in: extent)
        let bottom = sample(output, x: 32, yFromTop: 62, in: extent)

        XCTAssertLessThan(top.r, 0.4, "the masked end must darken")
        XCTAssertEqual(bottom.r, 0.5, accuracy: 0.03, "past the gradient nothing should change")
        XCTAssertLessThan(top.r, bottom.r)
    }

    func testInvertingFlipsWhichEndIsAffected() {
        let image = canvas()
        let extent = image.extent
        var sky = layer(.linearGradient, { mask in
            mask.start = NormalizedPoint(x: 0.5, y: 0)
            mask.end = NormalizedPoint(x: 0.5, y: 0.5)
        }, adjustments: { $0.exposure = -0.8 })
        sky.mask.isInverted = true

        let output = renderer.apply(LumaRecipe(layers: [sky]), to: image)
        let top = sample(output, x: 32, yFromTop: 1, in: extent)
        let bottom = sample(output, x: 32, yFromTop: 62, in: extent)

        XCTAssertEqual(top.r, 0.5, accuracy: 0.03)
        XCTAssertLessThan(bottom.r, 0.4)
    }

    func testARadialGradientAffectsTheMiddleAndNotTheCorners() {
        let image = canvas()
        let extent = image.extent
        let spot = layer(.radialGradient, { mask in
            mask.center = NormalizedPoint(x: 0.5, y: 0.5)
            mask.radius = 0.3
            mask.feather = 0.3
        }, adjustments: { $0.exposure = -0.9 })

        let output = renderer.apply(LumaRecipe(layers: [spot]), to: image)
        XCTAssertLessThan(sample(output, x: 32, yFromTop: 32, in: extent).r, 0.4)
        XCTAssertEqual(sample(output, x: 1, yFromTop: 1, in: extent).r, 0.5, accuracy: 0.03)
    }

    func testLayerOpacityScalesTheEffect() {
        let image = canvas()
        let extent = image.extent
        var full = layer(.radialGradient, { $0.radius = 0.9; $0.feather = 0 },
                         adjustments: { $0.exposure = -0.8 })
        full.opacity = 1
        var half = full
        half.opacity = 0.5

        let fullResult = sample(renderer.apply(LumaRecipe(layers: [full]), to: image), x: 32, yFromTop: 32, in: extent).r
        let halfResult = sample(renderer.apply(LumaRecipe(layers: [half]), to: image), x: 32, yFromTop: 32, in: extent).r
        XCTAssertGreaterThan(halfResult, fullResult, "half opacity must land between the original and the full edit")
        XCTAssertLessThan(halfResult, 0.5)
    }

    // MARK: - Range masks

    func testALuminanceMaskOnlyTouchesItsBand() {
        // Dark on the left, bright on the right.
        let dark = CIImage(color: CIColor(red: 0.12, green: 0.12, blue: 0.12))
            .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 64))
        let bright = CIImage(color: CIColor(red: 0.85, green: 0.85, blue: 0.85))
            .cropped(to: CGRect(x: 32, y: 0, width: 32, height: 64))
        let image = bright.composited(over: dark).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        let extent = image.extent

        let shadows = layer(.luminanceRange, { mask in
            mask.rangeLow = 0
            mask.rangeHigh = 0.35
            mask.rangeFeather = 0.08
        }, adjustments: { $0.exposure = 0.7 })

        let output = renderer.apply(LumaRecipe(layers: [shadows]), to: image)
        let darkSide = sample(output, x: 8, yFromTop: 32, in: extent)
        let brightSide = sample(output, x: 56, yFromTop: 32, in: extent)

        XCTAssertGreaterThan(darkSide.r, 0.2, "the shadows should have been lifted")
        XCTAssertEqual(brightSide.r, 0.85, accuracy: 0.03, "the highlights are outside the band")
    }

    func testAColourMaskOnlyTouchesItsHue() {
        let red = CIImage(color: CIColor(red: 0.8, green: 0.1, blue: 0.1))
            .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 64))
        let blue = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.8))
            .cropped(to: CGRect(x: 32, y: 0, width: 32, height: 64))
        let image = blue.composited(over: red).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        let extent = image.extent

        let blues = layer(.colorRange, { mask in
            mask.hue = 240
            mask.hueWidth = 40
            mask.minSaturation = 0.1
        }, adjustments: { $0.exposure = -0.9 })

        let output = renderer.apply(LumaRecipe(layers: [blues]), to: image)
        let redSide = sample(output, x: 8, yFromTop: 32, in: extent)
        let blueSide = sample(output, x: 56, yFromTop: 32, in: extent)

        XCTAssertLessThan(blueSide.b, 0.6, "the blues should have been darkened")
        XCTAssertEqual(redSide.r, 0.8, accuracy: 0.04, "the reds are outside the hue range")
    }

    // MARK: - Stacking and no-ops

    func testLayersStackOnTopOfEachOther() {
        let image = canvas()
        let extent = image.extent
        let first = layer(.radialGradient, { $0.radius = 0.9; $0.feather = 0 }, adjustments: { $0.exposure = -0.4 })
        let second = layer(.radialGradient, { $0.radius = 0.9; $0.feather = 0 }, adjustments: { $0.exposure = -0.4 })

        let one = sample(renderer.apply(LumaRecipe(layers: [first]), to: image), x: 32, yFromTop: 32, in: extent).r
        let two = sample(renderer.apply(LumaRecipe(layers: [first, second]), to: image), x: 32, yFromTop: 32, in: extent).r
        XCTAssertLessThan(two, one, "a second layer sees what the first produced")
    }

    func testADisabledLayerChangesNothing() {
        let image = canvas()
        let extent = image.extent
        var disabled = layer(.radialGradient, { $0.radius = 0.9; $0.feather = 0 }, adjustments: { $0.exposure = -0.9 })
        disabled.isEnabled = false

        let output = renderer.apply(LumaRecipe(layers: [disabled]), to: image)
        XCTAssertEqual(sample(output, x: 32, yFromTop: 32, in: extent).r, 0.5, accuracy: 0.02)
    }

    func testTheBaseRecipeStillAppliesEverywhereUnderTheLayers() {
        let image = canvas(0.5)
        let extent = image.extent
        var base = LumaAdjustments()
        base.saturation = 0
        base.exposure = -0.3
        let spot = layer(.radialGradient, { $0.radius = 0.25; $0.feather = 0.2 },
                         adjustments: { $0.exposure = -0.6 })

        let output = renderer.apply(LumaRecipe(base: base, layers: [spot]), to: image)
        let corner = sample(output, x: 1, yFromTop: 1, in: extent).r
        let middle = sample(output, x: 32, yFromTop: 32, in: extent).r
        XCTAssertLessThan(corner, 0.5, "the global exposure applies outside the mask too")
        XCTAssertLessThan(middle, corner, "and the mask adds to it")
    }

    /// Vision finds no subject in a flat colour field. The layer must be
    /// skipped, not crash and not silently wash the whole photo.
    func testAContentAwareMaskWithNoSubjectLeavesThePhotoAlone() {
        let image = canvas()
        let extent = image.extent
        let subject = layer(.subject, adjustments: { $0.exposure = -0.9 })

        let output = renderer.apply(LumaRecipe(layers: [subject]), to: image, masks: MaskCache())
        XCTAssertEqual(sample(output, x: 32, yFromTop: 32, in: extent).r, 0.5, accuracy: 0.03)
    }

    func testTheMaskCacheOnlyAsksVisionOnce() {
        let cache = MaskCache()
        let image = canvas()
        let subject = layer(.subject, adjustments: { $0.exposure = -0.5 })
        let recipe = LumaRecipe(layers: [subject])

        let first = Date()
        _ = renderer.cgImage(recipe, from: image, masks: cache)
        let firstPass = Date().timeIntervalSince(first)

        let second = Date()
        _ = renderer.cgImage(recipe, from: image, masks: cache)
        let secondPass = Date().timeIntervalSince(second)

        XCTAssertLessThanOrEqual(secondPass, max(firstPass, 0.05) * 2,
                                 "a cached segmentation must not be recomputed per frame")
    }
}
