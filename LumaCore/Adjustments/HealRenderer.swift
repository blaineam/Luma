//
//  HealRenderer.swift
//  Luma
//
//  Applying retouch spots, and choosing where each one takes its pixels
//  from.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics
import UIKit

enum HealRenderer {

    /// Applies every spot, in order.
    ///
    /// Retouching runs before the tone and colour work rather than after, so
    /// a spot is cloned from pixels that match its surroundings and the
    /// grade then applies evenly across the repair. Healing last would mean
    /// pasting ungraded pixels into a graded picture.
    static func apply(_ spots: [HealSpot], to image: CIImage) -> CIImage {
        guard !spots.isEmpty, image.extent.isRenderable else { return image }
        let extent = image.extent
        let shortEdge = min(extent.width, extent.height)
        var result = image

        for raw in spots {
            let spot = raw.sanitized()
            guard !spot.isDegenerate else { continue }

            if spot.fill == .contentAware,
               let synthesised = contentAwareRepair(spot, in: result, extent: extent) {
                result = synthesised
                continue
            }

            let radius = CGFloat(spot.radius) * shortEdge
            guard radius >= 1 else { continue }
            // Normalized coordinates are top-left; Core Image measures from
            // the bottom-left.
            let centre = CGPoint(x: extent.minX + CGFloat(spot.center.x) * extent.width,
                                 y: extent.minY + CGFloat(1 - spot.center.y) * extent.height)
            let offset = CGSize(width: CGFloat(spot.sourceOffset.x) * extent.width,
                                height: -CGFloat(spot.sourceOffset.y) * extent.height)

            // Slide the whole picture so the source area lands on the spot,
            // then show only the spot's worth of it.
            let borrowed = result
                .clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: -offset.width, y: -offset.height))

            let gradient = CIFilter.radialGradient()
            gradient.center = centre
            gradient.radius0 = Float(radius * CGFloat(1 - spot.feather))
            gradient.radius1 = Float(radius)
            gradient.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
            gradient.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
            guard let mask = gradient.outputImage?.cropped(to: extent) else { continue }

            let blend = CIFilter.blendWithMask()
            blend.inputImage = borrowed
            blend.backgroundImage = result
            blend.maskImage = mask
            result = (blend.outputImage ?? result).cropped(to: extent)
        }
        return result
    }

    // MARK: - Content-aware fill

    /// The region around a spot is resampled to this before synthesis.
    ///
    /// Fixed, and deliberately: PatchMatch at two different scales produces
    /// two different repairs, so synthesising at the preview's resolution
    /// and again at the full image's would mean the edit you approved is not
    /// the edit that gets saved. One scale, one answer.
    private static let workingSize = 168
    /// How much context around the spot the synthesis gets to sample, as a
    /// multiple of the spot's radius. Too tight and there is nothing to
    /// build from; too wide and the sampled texture stops being local.
    private static let contextScale: CGFloat = 3.5

    /// Rebuilds a spot's area by synthesis rather than by copying one patch.
    private static func contentAwareRepair(_ spot: HealSpot,
                                           in image: CIImage,
                                           extent: CGRect) -> CIImage? {
        let shortEdge = min(extent.width, extent.height)
        let radius = CGFloat(spot.radius) * shortEdge
        guard radius >= 1 else { return nil }

        // Normalized coordinates are top-left; Core Image's origin is
        // bottom-left.
        let centre = CGPoint(x: extent.minX + CGFloat(spot.center.x) * extent.width,
                             y: extent.minY + CGFloat(1 - spot.center.y) * extent.height)
        let context = (radius * contextScale).rounded(.up)
        let region = CGRect(x: centre.x - context, y: centre.y - context,
                            width: context * 2, height: context * 2)
            .intersection(extent)
        guard region.width > 8, region.height > 8 else { return nil }

        guard var buffer = sample(image, region: region, size: workingSize) else { return nil }

        // The hole, in working-buffer coordinates.
        let scale = CGFloat(buffer.width) / region.width
        let holeCentre = CGPoint(x: (centre.x - region.minX) * scale,
                                 y: CGFloat(buffer.height) - (centre.y - region.minY) * scale)
        let holeRadius = radius * scale
        var mask = [Bool](repeating: false, count: buffer.width * buffer.height)
        for y in 0..<buffer.height {
            for x in 0..<buffer.width {
                let dx = CGFloat(x) + 0.5 - holeCentre.x
                let dy = CGFloat(y) + 0.5 - holeCentre.y
                mask[y * buffer.width + x] = (dx * dx + dy * dy) <= holeRadius * holeRadius
            }
        }

        // Seeded from the spot, so the same spot always synthesises the same
        // pixels — in the preview, in the save, and a month later.
        let seed = spot.id.uuid.0 == 0 ? UInt64(bitPattern: Int64(spot.center.x.bitPattern))
            : deterministicSeed(spot)
        guard ContentAwareFill.fill(&buffer, mask: mask, seed: seed) else { return nil }
        guard let patch = makeImage(buffer, region: region) else { return nil }

        // Feather the synthesised disc back in, exactly as a clone would be.
        let gradient = CIFilter.radialGradient()
        gradient.center = centre
        gradient.radius0 = Float(radius * CGFloat(1 - spot.feather))
        gradient.radius1 = Float(radius)
        gradient.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        gradient.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        guard let softMask = gradient.outputImage?.cropped(to: extent) else { return nil }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = patch.clampedToExtent()
        blend.backgroundImage = image
        blend.maskImage = softMask
        return blend.outputImage?.cropped(to: extent)
    }

    private static func deterministicSeed(_ spot: HealSpot) -> UInt64 {
        let bytes = spot.id.uuid
        var seed: UInt64 = 0
        for byte in [bytes.0, bytes.1, bytes.2, bytes.3, bytes.4, bytes.5, bytes.6, bytes.7] {
            seed = seed &* 31 &+ UInt64(byte)
        }
        return seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    /// Reads a region into an RGB float buffer at the working size.
    private static func sample(_ image: CIImage, region: CGRect, size: Int)
        -> ContentAwareFill.Buffer? {
        let aspect = region.height / region.width
        let width = size
        let height = max(Int((CGFloat(size) * aspect).rounded()), 8)
        guard let cg = sharedContext.createCGImage(image, from: region,
                                                   format: .RGBA8,
                                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &bytes, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var pixels = [Float](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            pixels[i * 3] = Float(bytes[i * 4]) / 255
            pixels[i * 3 + 1] = Float(bytes[i * 4 + 1]) / 255
            pixels[i * 3 + 2] = Float(bytes[i * 4 + 2]) / 255
        }
        return ContentAwareFill.Buffer(pixels: pixels, width: width, height: height)
    }

    /// Turns a filled buffer back into an image positioned over the region.
    private static func makeImage(_ buffer: ContentAwareFill.Buffer,
                                  region: CGRect) -> CIImage? {
        var bytes = [UInt8](repeating: 255, count: buffer.width * buffer.height * 4)
        for i in 0..<(buffer.width * buffer.height) {
            bytes[i * 4] = UInt8(max(0, min(1, buffer.pixels[i * 3])) * 255)
            bytes[i * 4 + 1] = UInt8(max(0, min(1, buffer.pixels[i * 3 + 1])) * 255)
            bytes[i * 4 + 2] = UInt8(max(0, min(1, buffer.pixels[i * 3 + 2])) * 255)
        }
        let data = Data(bytes)
        let image = CIImage(bitmapData: data,
                            bytesPerRow: buffer.width * 4,
                            size: CGSize(width: buffer.width, height: buffer.height),
                            format: .RGBA8,
                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        // Scale the working-size patch back over the region it came from.
        let transform = CGAffineTransform(scaleX: region.width / CGFloat(buffer.width),
                                          y: region.height / CGFloat(buffer.height))
            .concatenating(CGAffineTransform(translationX: region.minX, y: region.minY))
        return image.transformed(by: transform)
    }

    /// One context for the round trips; creating one per spot is expensive.
    private static let sharedContext = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: - Choosing a source

    /// Candidate directions, evenly spaced. Sixteen is enough to find a
    /// clean patch beside a blemish and few enough to stay instant.
    private static let candidateDirections = 16
    /// Distances to try, as multiples of the spot's radius. Close enough
    /// that the lighting still matches, far enough to clear the blemish.
    private static let candidateDistances: [Float] = [2.0, 2.8, 3.6]

    /// Picks where a spot should take its pixels from.
    ///
    /// Two things make a patch a good source: it has to *match* the
    /// blemish's surroundings in brightness, and it has to be *flat*. Flat
    /// is the one that matters — a candidate containing another blemish, an
    /// eye, or an edge is exactly what must not be cloned in, and it shows
    /// up as spread within the patch no matter which way the edge runs.
    /// Matching brightness alone would happily pick a second blemish whose
    /// average happens to come out right.
    ///
    /// Brightness is judged against a ring drawn well clear of the blemish
    /// rather than the blemish's own edge, which would otherwise be half
    /// blemish and make every candidate look equally wrong.
    static func bestSourceOffset(for center: NormalizedPoint,
                                 radius: Float,
                                 in image: UIImage) -> NormalizedPoint {
        let fallback = NormalizedPoint(x: radius * 2.4, y: 0)
        guard let samples = Samples(image: image) else { return fallback }

        let targetLevel = samples.ringAverage(at: center, radius: radius * surroundingRingScale)
        var best = fallback
        var bestScore = Float.greatestFiniteMagnitude

        for step in 0..<candidateDirections {
            let angle = Float(step) * 2 * .pi / Float(candidateDirections)
            for distance in candidateDistances {
                let offset = NormalizedPoint(x: cos(angle) * radius * distance,
                                             y: sin(angle) * radius * distance)
                let candidate = NormalizedPoint(x: center.x + offset.x, y: center.y + offset.y)
                // Off the edge of the picture is not a source.
                guard candidate.x > radius, candidate.x < 1 - radius,
                      candidate.y > radius, candidate.y < 1 - radius else { continue }

                let patch = samples.discStatistics(at: candidate, radius: radius * patchScale)
                // Flatness weighs heavily: a slightly mismatched but clean
                // patch blends, a well-matched but busy one does not.
                let score = abs(patch.mean - targetLevel) + patch.spread * spreadWeight
                if score < bestScore {
                    bestScore = score
                    best = offset
                }
            }
        }
        return best
    }

    /// How far out the reference ring is drawn, as a multiple of the spot's
    /// radius — far enough to clear the blemish itself.
    private static let surroundingRingScale: Float = 1.8
    /// How much of a candidate is inspected, as a multiple of the radius.
    /// A little wider than the spot, since the edge is what has to blend.
    private static let patchScale: Float = 1.2
    private static let spreadWeight: Float = 4

    /// A small greyscale copy, for the source search.
    private struct Samples {
        let values: [Float]
        let width: Int
        let height: Int

        init?(image: UIImage, size: Int = 256) {
            guard let scaled = image.scaleImage(toLongEdge: CGFloat(size)),
                  let cg = scaled.fixOrientation().cgImage else { return nil }
            width = cg.width
            height = cg.height
            guard width > 4, height > 4 else { return nil }

            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &pixels, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

            var luminance = [Float](repeating: 0, count: width * height)
            for i in 0..<(width * height) {
                let o = i * 4
                luminance[i] = LumaToneMap.luminance(Float(pixels[o]) / 255,
                                                     Float(pixels[o + 1]) / 255,
                                                     Float(pixels[o + 2]) / 255)
            }
            values = luminance
        }

        private func value(atX x: Int, y: Int) -> Float? {
            guard x >= 0, y >= 0, x < width, y < height else { return nil }
            return values[y * width + x]
        }

        /// Mean luminance on a circle of the given radius.
        func ringAverage(at point: NormalizedPoint, radius: Float, samples: Int = 24) -> Float {
            let shortEdge = Float(min(width, height))
            let pixelRadius = radius * shortEdge
            var total: Float = 0
            var count: Float = 0
            for step in 0..<samples {
                let angle = Float(step) * 2 * .pi / Float(samples)
                let x = Int((point.x * Float(width) + cos(angle) * pixelRadius).rounded())
                let y = Int((point.y * Float(height) + sin(angle) * pixelRadius).rounded())
                if let sample = value(atX: x, y: y) {
                    total += sample
                    count += 1
                }
            }
            return count > 0 ? total / count : 0
        }

        /// Mean luminance inside a disc, and how much the disc varies —
        /// mean absolute deviation, which a single dark blot moves far more
        /// than it moves the mean.
        func discStatistics(at point: NormalizedPoint, radius: Float) -> (mean: Float, spread: Float) {
            let shortEdge = Float(min(width, height))
            let pixelRadius = max(radius * shortEdge, 1)
            let centreX = Int((point.x * Float(width)).rounded())
            let centreY = Int((point.y * Float(height)).rounded())
            let span = Int(pixelRadius.rounded())
            let limit = pixelRadius * pixelRadius

            var collected: [Float] = []
            collected.reserveCapacity((span * 2 + 1) * (span * 2 + 1))
            for dy in -span...span {
                for dx in -span...span where Float(dx * dx + dy * dy) <= limit {
                    if let sample = value(atX: centreX + dx, y: centreY + dy) {
                        collected.append(sample)
                    }
                }
            }
            guard !collected.isEmpty else { return (0, .greatestFiniteMagnitude) }
            let mean = collected.reduce(0, +) / Float(collected.count)
            let spread = collected.reduce(0) { $0 + abs($1 - mean) } / Float(collected.count)
            return (mean, spread)
        }
    }
}
