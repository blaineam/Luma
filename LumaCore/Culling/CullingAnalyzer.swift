//
//  CullingAnalyzer.swift
//  Luma
//
//  Measuring photos, and working out which of them are the same photo.
//

import UIKit
import Vision
import CoreImage
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Culling")

enum CullingAnalyzer {

    /// Long edge the analysis runs at. Sharpness is the one measure that
    /// cares about resolution, so this is larger than the style solver's
    /// working size — but a burst is dozens of photos, and full resolution
    /// would make culling slower than doing it by hand.
    static let analysisSize = 512

    /// Below this feature-print distance two photos are the same photo.
    ///
    /// Calibrated to group a burst rather than a shoot: frames of the same
    /// subject seconds apart cluster well under it, two different photos in
    /// the same room do not. Exposed so the tests can state it.
    static let duplicateDistance: Float = 12

    // MARK: - Measuring one photo

    static func quality(of image: UIImage) -> PhotoQuality? {
        guard let scaled = image.scaleImage(toLongEdge: CGFloat(analysisSize)),
              let cgImage = scaled.fixOrientation().cgImage else { return nil }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 2, height > 2 else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let luminance = luminanceBuffer(pixels, width: width, height: height)
        let faces = faceQuality(for: cgImage)

        return PhotoQuality(sharpness: sharpness(of: luminance, width: width, height: height),
                            faceQuality: faces.best,
                            clipping: clipping(of: luminance),
                            contrast: contrast(of: luminance),
                            faceCount: faces.count)
    }

    private static func luminanceBuffer(_ pixels: [UInt8], width: Int, height: Int) -> [Float] {
        var result = [Float](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            let offset = i * 4
            result[i] = LumaToneMap.luminance(Float(pixels[offset]) / 255,
                                              Float(pixels[offset + 1]) / 255,
                                              Float(pixels[offset + 2]) / 255)
        }
        return result
    }

    /// Variance of the Laplacian — the standard focus measure.
    ///
    /// A sharp photo has strong second derivatives at its edges; a soft one
    /// has almost none. Variance rather than mean, because a photo that is
    /// uniformly busy and a photo with a few hard edges should both read as
    /// sharp, and only an evenly smooth one should not.
    static func sharpness(of luminance: [Float], width: Int, height: Int) -> Float {
        guard width > 2, height > 2, luminance.count >= width * height else { return 0 }
        var sum: Float = 0
        var sumSquares: Float = 0
        var count: Float = 0

        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let laplacian = 4 * luminance[i]
                    - luminance[i - 1] - luminance[i + 1]
                    - luminance[i - width] - luminance[i + width]
                sum += laplacian
                sumSquares += laplacian * laplacian
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / count
        let variance = max(sumSquares / count - mean * mean, 0)

        // Mapped through a saturating curve: the raw variance spans orders
        // of magnitude, and what matters is ordering within a burst, not the
        // absolute number.
        let scaled = variance * 900
        return min(scaled / (scaled + 1), 1)
    }

    static func clipping(of luminance: [Float]) -> Float {
        guard !luminance.isEmpty else { return 0 }
        var crushed = 0
        var blown = 0
        for value in luminance {
            if value <= 0.02 { crushed += 1 }
            if value >= 0.98 { blown += 1 }
        }
        return min(Float(crushed + blown) / Float(luminance.count), 1)
    }

    static func contrast(of luminance: [Float]) -> Float {
        guard !luminance.isEmpty else { return 0 }
        var sum: Float = 0
        var sumSquares: Float = 0
        for value in luminance {
            sum += value
            sumSquares += value * value
        }
        let count = Float(luminance.count)
        let mean = sum / count
        let deviation = max(sumSquares / count - mean * mean, 0).squareRoot()
        // A standard deviation around 0.25 is a well-spread photo.
        return min(deviation / 0.25, 1)
    }

    private static func faceQuality(for image: CGImage) -> (best: Float?, count: Int) {
        let request = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            logger.error("Face quality failed: \(error.localizedDescription, privacy: .public)")
            return (nil, 0)
        }
        guard let faces = request.results, !faces.isEmpty else { return (nil, 0) }
        // The best face, not the average: in a group shot one person
        // blinking should not condemn the frame, but every face being poor
        // should.
        let best = faces.compactMap(\.faceCaptureQuality).max()
        return (best, faces.count)
    }

    // MARK: - Finding duplicates

    static func featurePrint(of image: UIImage) -> VNFeaturePrintObservation? {
        guard let scaled = image.scaleImage(toLongEdge: 256),
              let cgImage = scaled.fixOrientation().cgImage else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            logger.error("Feature print failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return request.results?.first as? VNFeaturePrintObservation
    }

    static func distance(_ a: VNFeaturePrintObservation, _ b: VNFeaturePrintObservation) -> Float? {
        var value = Float(0)
        do {
            try a.computeDistance(&value, to: b)
        } catch {
            return nil
        }
        return value
    }

    /// Clusters photos that are the same photo.
    ///
    /// Single-link: a photo joins a group if it is close to *any* member,
    /// which is what a burst looks like — the first and last frames of a
    /// pan can be quite different while every neighbouring pair is nearly
    /// identical. `nil` prints (Vision failed) are left in groups of their
    /// own rather than lumped together, since "unknown" is not "similar".
    static func group(prints: [VNFeaturePrintObservation?],
                      threshold: Float = duplicateDistance) -> [Int] {
        group(count: prints.count, threshold: threshold) { a, b in
            guard let first = prints[a], let second = prints[b] else { return nil }
            return distance(first, second)
        }
    }

    /// The clustering itself, over any notion of distance.
    ///
    /// Separated from Vision deliberately: this is the part with the logic
    /// in it, and it should be testable without a neural network — which
    /// matters all the more because feature prints are unavailable on the
    /// simulator, so a Vision-coupled test would simply not run.
    ///
    /// Single-link: a photo joins a group if it is close to *any* member,
    /// which is what a burst looks like — the first and last frames of a pan
    /// can be quite different while every neighbouring pair is nearly
    /// identical. A nil distance means "cannot tell", which is not
    /// "similar", so those photos stay on their own.
    static func group(count: Int,
                      threshold: Float = duplicateDistance,
                      distance: (Int, Int) -> Float?) -> [Int] {
        var groupOf = [Int](repeating: -1, count: count)
        var nextGroup = 0

        for seed in 0..<count where groupOf[seed] == -1 {
            groupOf[seed] = nextGroup
            var frontier = [seed]
            while let current = frontier.popLast() {
                for other in 0..<count where groupOf[other] == -1 {
                    guard let separation = distance(current, other), separation < threshold else { continue }
                    groupOf[other] = nextGroup
                    frontier.append(other)
                }
            }
            nextGroup += 1
        }
        return groupOf
    }

    /// Groups the candidates and marks the best of each.
    static func cull(_ candidates: [CullCandidate], prints: [VNFeaturePrintObservation?]) -> [CullGroup] {
        guard candidates.count == prints.count else { return [] }
        return cull(candidates, assignments: group(prints: prints))
    }

    static func cull(_ candidates: [CullCandidate], assignments: [Int]) -> [CullGroup] {
        guard candidates.count == assignments.count else { return [] }

        var byGroup: [Int: [CullCandidate]] = [:]
        for (index, candidate) in candidates.enumerated() {
            var copy = candidate
            copy.groupIndex = assignments[index]
            copy.isKeeper = false
            byGroup[assignments[index], default: []].append(copy)
        }

        return byGroup.keys.sorted().map { key in
            var members = byGroup[key] ?? []
            members.sort { $0.quality.score > $1.quality.score }
            if !members.isEmpty { members[0].isKeeper = true }
            return CullGroup(id: key, candidates: members)
        }
    }
}
