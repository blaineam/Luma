//
//  MaskRenderer.swift
//  Luma
//
//  Turning a `LumaMask` into pixels.
//
//  Everything here produces a white image whose **alpha** carries the mask,
//  because that is what `CIBlendWithMask` reads. Geometric masks come from
//  Core Image's gradient generators; range masks are derived from the image
//  that is actually on screen (so "the shadows" means the shadows *after*
//  the global sliders); content-aware masks come from Vision.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Masks")

/// Per-photo cache for the expensive masks.
///
/// A Vision segmentation costs a few hundred milliseconds — fine once,
/// ruinous on every slider frame. One cache lives alongside each render
/// target (the preview, and separately the full-resolution save), because
/// the two work on different pixel buffers.
public final class MaskCache: @unchecked Sendable {
    private let lock = NSLock()
    private var masks: [MaskKind: CIImage] = [:]
    private var failed: Set<MaskKind> = []

    public init() {}

    func cached(_ kind: MaskKind) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        return masks[kind]
    }

    func hasFailed(_ kind: MaskKind) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return failed.contains(kind)
    }

    func store(_ image: CIImage?, for kind: MaskKind) {
        lock.lock(); defer { lock.unlock() }
        if let image {
            masks[kind] = image
        } else {
            failed.insert(kind)
        }
    }

    public func invalidate() {
        lock.lock(); defer { lock.unlock() }
        masks.removeAll()
        failed.removeAll()
    }
}

enum MaskRenderer {

    /// The mask for one layer, as a white image carrying the mask in alpha,
    /// or nil when it cannot be built (no subject found, Vision unavailable).
    ///
    /// `source` is the untouched photo — what Vision looks at. `current` is
    /// the image as adjusted so far, which is what a range mask measures, so
    /// "the shadows" tracks the shadows you can actually see.
    static func mask(for layer: MaskedLayer,
                     source: CIImage,
                     current: CIImage,
                     extent: CGRect,
                     cache: MaskCache?) -> CIImage? {
        let mask = layer.mask.sanitized()
        guard let raw = rawMask(mask, source: source, current: current, extent: extent, cache: cache) else {
            return nil
        }
        var result = raw.cropped(to: extent)
        if mask.isInverted { result = invertAlpha(result) }
        if layer.opacity < 1 { result = scaleAlpha(result, by: layer.opacity) }
        return result
    }

    private static func rawMask(_ mask: LumaMask,
                                source: CIImage,
                                current: CIImage,
                                extent: CGRect,
                                cache: MaskCache?) -> CIImage? {
        switch mask.kind {
        case .linearGradient:
            return linearGradient(mask, extent: extent)
        case .radialGradient:
            return radialGradient(mask, extent: extent)
        case .luminanceRange:
            return luminanceRange(mask, image: current)
        case .colorRange:
            return colorRange(mask, image: current)
        case .subject, .background, .people:
            guard let kind = mask.visionSource else { return nil }
            return visionMask(kind, source: source, extent: extent, cache: cache)
        }
    }

    // MARK: - Geometry

    /// Converts a normalized point (top-left origin) into Core Image's
    /// bottom-left pixel space.
    private static func pixelPoint(_ point: NormalizedPoint, in extent: CGRect) -> CGPoint {
        CGPoint(x: extent.minX + CGFloat(point.x) * extent.width,
                y: extent.minY + CGFloat(1 - point.y) * extent.height)
    }

    private static func linearGradient(_ mask: LumaMask, extent: CGRect) -> CIImage? {
        let filter = CIFilter.linearGradient()
        filter.point0 = pixelPoint(mask.start, in: extent)
        filter.point1 = pixelPoint(mask.end, in: extent)
        filter.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        filter.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        return filter.outputImage
    }

    private static func radialGradient(_ mask: LumaMask, extent: CGRect) -> CIImage? {
        let shortEdge = min(extent.width, extent.height)
        let outer = max(CGFloat(mask.radius) * shortEdge, 1)
        // Feather eats inward from the edge, so radius always means "where
        // the mask ends" no matter how soft it is.
        let inner = outer * CGFloat(1 - mask.feather)

        let filter = CIFilter.radialGradient()
        filter.center = pixelPoint(mask.center, in: extent)
        filter.radius0 = Float(inner)
        filter.radius1 = Float(outer)
        filter.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        filter.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        return filter.outputImage
    }

    // MARK: - Range masks

    /// Builds the 0…1 weight for one luminance value.
    static func luminanceWeight(_ value: Float, mask: LumaMask) -> Float {
        let feather = max(mask.rangeFeather, 1e-3)
        let rising = smoothstep(mask.rangeLow - feather, mask.rangeLow + feather, value)
        let falling = 1 - smoothstep(mask.rangeHigh - feather, mask.rangeHigh + feather, value)
        return min(max(rising * falling, 0), 1)
    }

    private static func luminanceRange(_ mask: LumaMask, image: CIImage) -> CIImage? {
        // Rec.709 luminance into every channel, then a curve that carves the
        // band out of it — one extra pass instead of a custom kernel.
        let toGray = CIFilter.colorMatrix()
        toGray.inputImage = image
        let luma = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        toGray.rVector = luma
        toGray.gVector = luma
        toGray.bVector = luma
        toGray.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        guard let gray = toGray.outputImage else { return nil }

        var table = [Float](repeating: 0, count: 256 * 3)
        for i in 0..<256 {
            let weight = luminanceWeight(Float(i) / 255, mask: mask)
            table[i * 3 + 0] = weight
            table[i * 3 + 1] = weight
            table[i * 3 + 2] = weight
        }
        let curves = CIFilter.colorCurves()
        curves.inputImage = gray
        curves.curvesData = table.withUnsafeBufferPointer { Data(buffer: $0) }
        curves.curvesDomain = CIVector(x: 0, y: 1)
        curves.colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let banded = curves.outputImage else { return nil }
        return luminanceToAlpha(banded)
    }

    /// Weight for one colour, used by the cube and directly by the tests.
    static func colorWeight(red: Float, green: Float, blue: Float, mask: LumaMask) -> Float {
        let (hue, saturation, _) = LumaColorCube.rgbToHSL(red, green, blue)
        guard saturation > mask.minSaturation else { return 0 }
        var distance = abs(LumaAdjustments.wrapHue(hue) - mask.hue)
        if distance > 180 { distance = 360 - distance }
        let edge = mask.hueWidth
        let weight = 1 - smoothstep(edge * 0.6, edge, distance)
        // Fade in over the saturation floor rather than stepping at it, or
        // near-grey pixels flicker in and out of the mask.
        let saturationGate = smoothstep(mask.minSaturation, mask.minSaturation + 0.08, saturation)
        return min(max(weight * saturationGate, 0), 1)
    }

    private static let cubeLock = NSLock()
    private static var cachedColorCubeKey: String?
    private static var cachedColorCube: Data?

    private static func colorRange(_ mask: LumaMask, image: CIImage) -> CIImage? {
        let key = "\(mask.hue)|\(mask.hueWidth)|\(mask.minSaturation)"
        var cubeData: Data?
        cubeLock.lock()
        if key == cachedColorCubeKey { cubeData = cachedColorCube }
        cubeLock.unlock()

        if cubeData == nil {
            let n = LumaColorCube.dimension
            let denominator = Float(n - 1)
            var cube = [Float](repeating: 0, count: n * n * n * 4)
            var offset = 0
            for bIndex in 0..<n {
                let b = Float(bIndex) / denominator
                for gIndex in 0..<n {
                    let g = Float(gIndex) / denominator
                    for rIndex in 0..<n {
                        let weight = colorWeight(red: Float(rIndex) / denominator, green: g, blue: b, mask: mask)
                        cube[offset + 0] = weight
                        cube[offset + 1] = weight
                        cube[offset + 2] = weight
                        cube[offset + 3] = 1
                        offset += 4
                    }
                }
            }
            let built = cube.withUnsafeBufferPointer { Data(buffer: $0) }
            cubeLock.lock()
            cachedColorCubeKey = key
            cachedColorCube = built
            cubeLock.unlock()
            cubeData = built
        }

        guard let cubeData else { return nil }
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(LumaColorCube.dimension)
        filter.cubeData = cubeData
        filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let weighted = filter.outputImage else { return nil }
        return luminanceToAlpha(weighted)
    }

    // MARK: - Vision

    private static func visionMask(_ kind: MaskKind, source: CIImage, extent: CGRect, cache: MaskCache?) -> CIImage? {
        if let cached = cache?.cached(kind) { return cached }
        if cache?.hasFailed(kind) == true { return nil }

        let produced = computeVisionMask(kind, source: source, extent: extent)
        cache?.store(produced, for: kind)
        return produced
    }

    private static func computeVisionMask(_ kind: MaskKind, source: CIImage, extent: CGRect) -> CIImage? {
        let handler = VNImageRequestHandler(ciImage: source, options: [:])
        do {
            switch kind {
            case .subject:
                let request = VNGenerateForegroundInstanceMaskRequest()
                try handler.perform([request])
                guard let result = request.results?.first, !result.allInstances.isEmpty else {
                    logger.log("No foreground subject found in this photo")
                    return nil
                }
                let buffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
                return fit(CIImage(cvPixelBuffer: buffer), to: extent)

            case .people:
                let request = VNGeneratePersonSegmentationRequest()
                request.qualityLevel = .balanced
                request.outputPixelFormat = kCVPixelFormatType_OneComponent8
                try handler.perform([request])
                guard let buffer = (request.results?.first)?.pixelBuffer else {
                    logger.log("No people found in this photo")
                    return nil
                }
                return fit(CIImage(cvPixelBuffer: buffer), to: extent)

            default:
                return nil
            }
        } catch {
            logger.error("Vision mask failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Vision hands back a mask at its own resolution; stretch it onto the
    /// image we are actually rendering.
    private static func fit(_ mask: CIImage, to extent: CGRect) -> CIImage? {
        guard mask.extent.width > 0, mask.extent.height > 0 else { return nil }
        let scaleX = extent.width / mask.extent.width
        let scaleY = extent.height / mask.extent.height
        let scaled = mask
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(translationX: extent.minX - mask.extent.minX * scaleX,
                                               y: extent.minY - mask.extent.minY * scaleY))
        return luminanceToAlpha(scaled.clampedToExtent().cropped(to: extent))
    }

    // MARK: - Alpha helpers

    /// `CIBlendWithMask` reads the mask's **alpha**, but everything computed
    /// from image content arrives as brightness — so move it across.
    static func luminanceToAlpha(_ image: CIImage) -> CIImage? {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.aVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        filter.biasVector = CIVector(x: 1, y: 1, z: 1, w: 0)
        return filter.outputImage
    }

    static func invertAlpha(_ image: CIImage) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: -1)
        filter.biasVector = CIVector(x: 1, y: 1, z: 1, w: 1)
        return filter.outputImage ?? image
    }

    static func scaleAlpha(_ image: CIImage, by amount: Float) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount))
        filter.biasVector = CIVector(x: 1, y: 1, z: 1, w: 0)
        return filter.outputImage ?? image
    }

    /// A red wash over the masked area — the "show me the mask" overlay.
    static func visualization(of mask: CIImage, over image: CIImage, extent: CGRect) -> CIImage {
        let tint = CIImage(color: CIColor(red: 1, green: 0.15, blue: 0.25, alpha: 1)).cropped(to: extent)
        let tinted = scaleAlpha(mask, by: 0.55)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = tint
        blend.backgroundImage = image
        blend.maskImage = tinted
        return (blend.outputImage ?? image).cropped(to: extent)
    }

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / max(edge1 - edge0, 1e-6), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
