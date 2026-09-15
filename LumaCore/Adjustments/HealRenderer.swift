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
