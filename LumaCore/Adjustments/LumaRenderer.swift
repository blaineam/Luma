//
//  LumaRenderer.swift
//  Luma
//
//  Renders a `LumaAdjustments` recipe onto an image with Core Image.
//
//  This replaces the old "match the colour distribution, then alpha-blend
//  the result over the original" path. The difference that matters is not
//  visual quality but editability: the output here is produced by a
//  parameter set the user still owns, so re-opening the photo and dragging
//  Shadows does what they expect instead of re-running an opaque match.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import CoreGraphics
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Renderer")

/// `@unchecked Sendable` because everything it owns is immutable after
/// `init` and `CIContext` is documented as safe to use from any thread —
/// which is the whole point of sharing one across the app.
final class LumaRenderer: @unchecked Sendable {

    /// One context for the whole app: each `CIContext` carries its own GPU
    /// caches and command queue, and building one per render was the single
    /// biggest cost in the old pipeline.
    static let shared = LumaRenderer()

    private let context: CIContext
    private let workingColorSpace: CGColorSpace

    init(context: CIContext? = nil) {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        self.workingColorSpace = space
        self.context = context ?? CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? space,
            .outputColorSpace: space,
            .cacheIntermediates: false,
        ])
    }

    // MARK: - Core

    /// Applies the recipe and returns the resulting `CIImage`, still
    /// unrendered, so callers can chain or render at whatever size they need.
    func apply(_ rawAdjustments: LumaAdjustments, to input: CIImage) -> CIImage {
        let a = rawAdjustments.sanitized()
        guard !a.isIdentity else { return input }
        let extent = input.extent
        var image = input

        // 1. White balance first: everything downstream reads as a
        //    correction on top of a neutral image, which is the order every
        //    raw developer uses.
        if a.warmth != 0 || a.tint != 0 {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            // Verified empirically: raising the *target* neutral temperature
            // cools the image, so warming means moving the target down. Tint
            // follows the Lightroom convention — positive is magenta — which
            // is likewise the negative y direction here.
            filter.neutral = CIVector(x: 6500, y: 0)
            filter.targetNeutral = CIVector(x: CGFloat(6500 - a.warmth * 2800), y: CGFloat(-a.tint * 60))
            image = filter.outputImage ?? image
        }

        // 2. The whole tonal stack in one pass.
        if !LumaToneMap.isIdentity(a) {
            let filter = CIFilter.colorCurves()
            filter.inputImage = image
            filter.curvesData = LumaToneMap.curvesData(for: a)
            filter.curvesDomain = CIVector(x: 0, y: 1)
            filter.colorSpace = workingColorSpace
            image = filter.outputImage ?? image
        }

        // 3. Hue/saturation/luminance mixer and split toning.
        if let cubeData = LumaColorCube.data(for: a) {
            let filter = CIFilter.colorCubeWithColorSpace()
            filter.inputImage = image
            filter.cubeDimension = Float(LumaColorCube.dimension)
            filter.cubeData = cubeData
            filter.colorSpace = workingColorSpace
            image = filter.outputImage ?? image
        }

        // 4. Vibrance before saturation: vibrance is the selective one, so it
        //    should see the untouched chroma spread. Both are skipped in
        //    black and white — there is no chroma left to move, and the
        //    controls stay out of the way rather than doing nothing visible.
        if a.vibrance != 0, !a.blackAndWhite {
            let filter = CIFilter.vibrance()
            filter.inputImage = image
            filter.amount = a.vibrance
            image = filter.outputImage ?? image
        }
        if a.saturation != 0, !a.blackAndWhite {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            filter.saturation = 1 + a.saturation
            filter.brightness = 0
            filter.contrast = 1
            image = filter.outputImage ?? image
        }

        // 5. Lens corrections, before sharpening: sharpening a coloured
        //    fringe makes it a crisper coloured fringe.
        if a.chromaticAberration != 0 {
            image = correctChromaticAberration(image, amount: a.chromaticAberration, extent: extent)
        }
        if a.defringe > 0 {
            image = defringed(image, amount: a.defringe)
        }

        // 6. Detail. Each of these samples neighbours, so clamp the edges
        //    first and crop back afterwards or the frame grows a soft border.
        if a.definition > 0 {
            let filter = CIFilter.unsharpMask()
            filter.inputImage = image.clampedToExtent()
            filter.radius = 20
            filter.intensity = a.definition * 0.9
            image = (filter.outputImage ?? image).cropped(to: extent)
        }
        if a.sharpness > 0 {
            let filter = CIFilter.sharpenLuminance()
            filter.inputImage = image.clampedToExtent()
            filter.sharpness = a.sharpness * 1.2
            filter.radius = 1.7
            image = (filter.outputImage ?? image).cropped(to: extent)
        }
        if a.noiseReduction > 0 {
            let filter = CIFilter.noiseReduction()
            filter.inputImage = image.clampedToExtent()
            filter.noiseLevel = a.noiseReduction * 0.05
            filter.sharpness = 0.4
            image = (filter.outputImage ?? image).cropped(to: extent)
        }

        // 7. Effects.
        if a.vignette != 0 {
            let filter = CIFilter.vignette()
            filter.inputImage = image
            filter.intensity = a.vignette * 1.5
            filter.radius = 1.2
            image = filter.outputImage ?? image
        }
        if a.grain > 0 {
            image = applyGrain(a.grain, to: image, extent: extent)
        }

        return image.cropped(to: extent)
    }

    /// Rescales the red and blue channels about the frame's centre.
    ///
    /// Lateral chromatic aberration is a difference in magnification
    /// between wavelengths, so the correction is a difference in scale —
    /// tiny, and opposite for the two channels. Green is left alone as the
    /// reference, which is what the lens was focused for.
    private func correctChromaticAberration(_ image: CIImage, amount: Float, extent: CGRect) -> CIImage {
        // A thousandth of the frame at full deflection: fringing is a
        // one-or-two-pixel phenomenon even on a bad lens, and a slider that
        // can visibly tear the picture apart is not a correction.
        let scale = CGFloat(amount) * 0.0015
        let centre = CGPoint(x: extent.midX, y: extent.midY)

        func rescaled(_ source: CIImage, by factor: CGFloat) -> CIImage {
            let transform = CGAffineTransform(translationX: centre.x, y: centre.y)
                .scaledBy(x: factor, y: factor)
                .translatedBy(x: -centre.x, y: -centre.y)
            return source.transformed(by: transform)
        }

        func channel(_ source: CIImage, r: CGFloat, g: CGFloat, b: CGFloat) -> CIImage? {
            let filter = CIFilter.colorMatrix()
            filter.inputImage = source
            filter.rVector = CIVector(x: r, y: 0, z: 0, w: 0)
            filter.gVector = CIVector(x: 0, y: g, z: 0, w: 0)
            filter.bVector = CIVector(x: 0, y: 0, z: b, w: 0)
            filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            return filter.outputImage
        }

        let clamped = image.clampedToExtent()
        guard let red = channel(rescaled(clamped, by: 1 - scale), r: 1, g: 0, b: 0),
              let green = channel(clamped, r: 0, g: 1, b: 0),
              let blue = channel(rescaled(clamped, by: 1 + scale), r: 0, g: 0, b: 1) else {
            return image
        }

        // Additive recombination: each layer holds one channel and zero in
        // the others, so adding them reassembles the picture.
        let firstPair = CIFilter.additionCompositing()
        firstPair.inputImage = red
        firstPair.backgroundImage = green
        let secondPair = CIFilter.additionCompositing()
        secondPair.inputImage = blue
        secondPair.backgroundImage = firstPair.outputImage ?? green
        return (secondPair.outputImage ?? image).cropped(to: extent)
    }

    /// Pulls the saturation out of fringe colours only.
    ///
    /// A cube rather than a global desaturation: fringing is violet and
    /// cyan, and a picture of a purple flower should not pay for a lens's
    /// behaviour at a high-contrast edge.
    private func defringed(_ image: CIImage, amount: Float) -> CIImage {
        guard let cubeData = LumaColorCube.defringeCube(amount: amount) else { return image }
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(LumaColorCube.dimension)
        filter.cubeData = cubeData
        filter.colorSpace = workingColorSpace
        return filter.outputImage ?? image
    }

    /// Monochrome noise laid in with an overlay blend — 0.5 grey is the
    /// overlay identity, so the grain adds texture without shifting exposure.
    private func applyGrain(_ amount: Float, to image: CIImage, extent: CGRect) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let desaturate = CIFilter.colorControls()
        desaturate.inputImage = noise.cropped(to: extent)
        desaturate.saturation = 0
        desaturate.contrast = 1
        desaturate.brightness = 0
        guard let grey = desaturate.outputImage else { return image }

        let overlay = CIFilter.overlayBlendMode()
        overlay.backgroundImage = image
        overlay.inputImage = grey
        guard let blended = overlay.outputImage else { return image }

        let dissolve = CIFilter.dissolveTransition()
        dissolve.inputImage = image
        dissolve.targetImage = blended
        dissolve.time = amount * 0.55
        return (dissolve.outputImage ?? image).cropped(to: extent)
    }

    // MARK: - Masked layers

    /// Applies a whole recipe: the global adjustments, then each masked
    /// layer composited over the result.
    ///
    /// Layers stack — each one sees what the ones before it produced, which
    /// is what makes "darken the sky, then warm the subject" behave the way
    /// it reads. `masks` caches the expensive (Vision) masks for this render
    /// target; pass the same instance across frames or every slider move
    /// pays for a segmentation.
    func apply(_ recipe: LumaRecipe, to input: CIImage, masks: MaskCache? = nil) -> CIImage {
        let clean = recipe.sanitized()
        // Reframing first: everything downstream — a vignette's centre, a
        // gradient mask's coordinates, the statistics a style is fitted
        // against — should be about the picture as framed, not as shot.
        let framed = HealRenderer.apply(clean.activeRetouch,
                                        to: GeometryRenderer.apply(clean.geometry, to: input))
        var image = apply(clean.base, to: framed)
        let layers = clean.activeLayers
        guard !layers.isEmpty else { return image }
        let extent = framed.extent
        guard extent.isRenderable else { return image }

        for layer in layers {
            guard let mask = MaskRenderer.mask(for: layer,
                                               source: framed,
                                               current: image,
                                               extent: extent,
                                               cache: masks) else { continue }
            let adjusted = apply(layer.adjustments, to: image)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = adjusted
            blend.backgroundImage = image
            blend.maskImage = mask
            image = (blend.outputImage ?? image).cropped(to: extent)
        }
        return image
    }

    /// The recipe rendered with one layer's mask shown as a red wash — the
    /// "where does this actually apply" overlay.
    func maskVisualization(_ recipe: LumaRecipe,
                           layer: MaskedLayer,
                           on input: CIImage,
                           masks: MaskCache? = nil) -> CIImage {
        // Visualize the mask itself, not the layer's opacity-dimmed version:
        // a layer at 20% would otherwise be nearly invisible to inspect.
        var probe = layer
        probe.opacity = 1
        probe.isEnabled = true
        probe.adjustments = LumaAdjustments()
        let rendered = apply(recipe, to: input, masks: masks)
        let framed = GeometryRenderer.apply(recipe.sanitized().geometry, to: input)
        let croppedExtent = framed.extent
        guard croppedExtent.isRenderable,
              let mask = MaskRenderer.mask(for: probe, source: framed, current: rendered,
                                           extent: croppedExtent, cache: masks) else {
            return rendered
        }
        return MaskRenderer.visualization(of: mask, over: rendered, extent: croppedExtent)
    }

    // MARK: - Convenience entry points

    /// Renders to a `CGImage`. Returns nil only when Core Image cannot
    /// produce a bitmap (an empty extent, or an out-of-memory condition).
    func cgImage(_ adjustments: LumaAdjustments, from input: CIImage) -> CGImage? {
        cgImage(LumaRecipe(base: adjustments), from: input)
    }

    func cgImage(_ recipe: LumaRecipe, from input: CIImage, masks: MaskCache? = nil) -> CGImage? {
        let output = apply(recipe, to: input, masks: masks)
        guard output.extent.isRenderable else { return nil }
        return context.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: workingColorSpace)
    }

    /// Renders a `UIImage`, preserving scale and returning an upright result.
    func render(_ adjustments: LumaAdjustments, on image: UIImage) -> UIImage? {
        render(LumaRecipe(base: adjustments), on: image)
    }

    func render(_ recipe: LumaRecipe, on image: UIImage, masks: MaskCache? = nil) -> UIImage? {
        guard let input = LumaImageLoader.ciImage(from: image) else { return nil }
        guard let rendered = cgImage(recipe, from: input, masks: masks) else { return nil }
        return UIImage(cgImage: rendered, scale: image.scale, orientation: .up)
    }

    /// Stamps the EXIF orientation the encoded file should declare.
    ///
    /// Two things make this necessary. A `CIImage` loaded from a file keeps
    /// that file's metadata in `properties`, and it survives
    /// `oriented(forExifOrientation:)` — which rotates the *pixels* but
    /// leaves the tag saying "rotate me" — and `CIContext`'s encoders write
    /// those properties straight into the output. And the orientation a
    /// rendered file *should* declare is not always "none": when the render
    /// is going back into a Photos asset it has to describe itself exactly
    /// the way the original did. So the tag is always set explicitly rather
    /// than inherited.
    private func orientationTagged(_ image: CIImage, _ orientation: CGImagePropertyOrientation) -> CIImage {
        // Replaces the metadata rather than adding to it. A `CIImage` loaded
        // from a file carries that file's entire property dictionary, and
        // `CIContext`'s encoders write it into the output — so a HEIC's
        // metadata ends up inside a JPEG, and EXIF dimension tags describe
        // the photo *before* it was cropped or turned. Photos reads the
        // result back, finds a resource that disagrees with itself, and
        // rejects it (PHPhotosError 3302, invalidResource). The stale
        // orientation tag that rotated every saved photo was the same
        // problem wearing a smaller hat; inheriting none of it closes the
        // whole family. The original keeps its own metadata — Photos never
        // replaces that.
        image.settingProperties([kCGImagePropertyOrientation as String: orientation.rawValue])
    }

    /// Encodes an image that has already been rendered.
    ///
    /// Separate from `imageData` because the Photos save path needs to take
    /// the rendered result, rotate it back into the original's stored pixel
    /// layout, and only then encode.
    func encode(_ image: CIImage,
                orientation: CGImagePropertyOrientation = .up,
                preferHEIF: Bool = false,
                quality: CGFloat = 0.95) -> Data? {
        let output = orientationTagged(image, orientation)
        guard output.extent.isRenderable else { return nil }
        if preferHEIF,
           let heif = context.heifRepresentation(of: output,
                                                 format: .RGBA8,
                                                 colorSpace: workingColorSpace,
                                                 options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]) {
            return heif
        }
        return context.jpegRepresentation(of: output,
                                          colorSpace: workingColorSpace,
                                          options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality])
    }

    /// Renders straight to JPEG data at the given quality — the path used
    /// when writing a `PHContentEditingOutput`, which avoids a round trip
    /// through `UIImage`.
    func jpegData(_ adjustments: LumaAdjustments, from input: CIImage, quality: CGFloat = 0.95) -> Data? {
        jpegData(LumaRecipe(base: adjustments), from: input, quality: quality)
    }

    func jpegData(_ recipe: LumaRecipe, from input: CIImage, quality: CGFloat = 0.95, masks: MaskCache? = nil) -> Data? {
        encode(apply(recipe, to: input, masks: masks), quality: quality)
    }

    /// Renders a HEIF representation when the source was HEIF, falling back
    /// to JPEG so a save can never fail purely on format.
    func imageData(_ adjustments: LumaAdjustments, from input: CIImage, preferHEIF: Bool, quality: CGFloat = 0.95) -> Data? {
        imageData(LumaRecipe(base: adjustments), from: input, preferHEIF: preferHEIF, quality: quality)
    }

    func imageData(_ recipe: LumaRecipe,
                   from input: CIImage,
                   preferHEIF: Bool,
                   quality: CGFloat = 0.95,
                   masks: MaskCache? = nil) -> Data? {
        encode(apply(recipe, to: input, masks: masks), preferHEIF: preferHEIF, quality: quality)
    }
}

// MARK: - Input loading

/// Turns the things Luma is handed — a `UIImage`, a file URL from
/// `PHContentEditingInput`, raw bytes from an App Intent — into a `CIImage`
/// the renderer can work on.
enum LumaImageLoader {

    /// Identifiers `CIRAWFilter` can develop. Anything else goes through the
    /// ordinary image path.
    private static let rawTypeIdentifiers: Set<String> = [
        "com.adobe.raw-image", "public.camera-raw-image",
        "com.canon.cr2-raw-image", "com.canon.cr3-raw-image", "com.canon.crw-raw-image",
        "com.nikon.raw-image", "com.nikon.nrw-raw-image",
        "com.sony.arw-raw-image", "com.fuji.raw-image",
        "com.olympus.raw-image", "com.olympus.or-raw-image",
        "com.panasonic.raw-image", "com.panasonic.rw2-raw-image",
        "com.pentax.raw-image", "com.leica.raw-image",
        "com.hasselblad.fff-raw-image", "com.hasselblad.3fr-raw-image",
        "com.dxo.raw-image", "com.epson.raw-image", "com.samsung.raw-image",
        "com.apple.proraw", "com.adobe.dng",
    ]

    static func isRAW(typeIdentifier: String?) -> Bool {
        guard let typeIdentifier else { return false }
        if rawTypeIdentifiers.contains(typeIdentifier) { return true }
        // Vendors keep adding identifiers; the family always says so.
        return typeIdentifier.hasSuffix("raw-image") || typeIdentifier.contains("proraw")
    }

    static func ciImage(from image: UIImage) -> CIImage? {
        if let ci = image.ciImage { return ci }
        guard let cg = image.fixOrientation().cgImage else { return nil }
        return CIImage(cgImage: cg)
    }

    /// A loaded image, and whether it arrived already the right way up.
    ///
    /// The distinction is load-bearing. `CIRAWFilter` develops a DNG and
    /// **applies the capture's orientation itself**, so the image it hands
    /// back is already upright. `CIImage(contentsOf:)` does not — it returns
    /// the file's stored pixels and leaves the orientation in the metadata.
    /// A caller that treats the two the same rotates every RAW photo twice.
    struct LoadedImage {
        let image: CIImage
        /// True when the loader has already applied the file's orientation.
        let isUpright: Bool
    }

    /// Loads from disk, developing RAW through `CIRAWFilter` when the file is
    /// one — this is what makes the sliders act on real sensor data rather
    /// than on a baked JPEG preview.
    static func load(contentsOf url: URL, typeIdentifier: String? = nil) -> LoadedImage? {
        if isRAW(typeIdentifier: typeIdentifier) || isRAW(typeIdentifier: inferredTypeIdentifier(for: url)) {
            if let rawFilter = CIRAWFilter(imageURL: url), let output = rawFilter.outputImage {
                return LoadedImage(image: output, isUpright: true)
            }
            logger.debug("RAW develop unavailable for this file; falling back to the embedded image")
        }
        guard let image = CIImage(contentsOf: url) else { return nil }
        return LoadedImage(image: image, isUpright: false)
    }

    static func ciImage(contentsOf url: URL, typeIdentifier: String? = nil) -> CIImage? {
        load(contentsOf: url, typeIdentifier: typeIdentifier)?.image
    }

    private static func inferredTypeIdentifier(for url: URL) -> String? {
        try? url.resourceValues(forKeys: [.contentTypeKey]).contentType?.identifier
    }
}

extension CGRect {
    /// A rect Core Image can actually rasterize: Core Image hands back
    /// infinite extents for generators and null ones for degenerate inputs,
    /// and `CIContext` traps on both.
    var isRenderable: Bool {
        !isEmpty && !isInfinite && !isNull &&
        origin.x.isFinite && origin.y.isFinite && width.isFinite && height.isFinite
    }
}
