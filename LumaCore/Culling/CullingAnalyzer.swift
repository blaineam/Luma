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
        let frameSharpness = sharpness(of: luminance, width: width, height: height)

        // What is this a photo of? Everything below is judged against that
        // answer rather than against the frame as a whole.
        let subject = SubjectAnalysis.subject(in: cgImage)
        let faces = faceQuality(for: cgImage)

        var subjectSharpness: Float?
        var eyeSharpness: Float?
        var motion: Float = 0
        var composition: Float = 0.5

        if let subject {
            subjectSharpness = sharpness(of: luminance, width: width, height: height,
                                         region: subject.bounds)
            if let eyes = subject.eyes {
                eyeSharpness = sharpness(of: luminance, width: width, height: height, region: eyes)
            }
            motion = directionalBlur(of: luminance, width: width, height: height,
                                     region: subject.bounds)
            composition = SubjectAnalysis.composition(subject: subject.bounds,
                                                      coverage: subject.coverage)
        } else {
            // No subject: the frame is the subject. Directional blur still
            // means something — a smeared landscape is a smeared landscape.
            motion = directionalBlur(of: luminance, width: width, height: height,
                                     region: CGRect(x: 0, y: 0, width: 1, height: 1))
        }

        var expression: Float?
        var gaze: Float?
        if faces.count > 0 {
            let reading = SubjectAnalysis.faceExpression(in: cgImage)
            expression = SubjectAnalysis.expression(eyeOpenness: reading.eyeOpenness,
                                                    smile: reading.smile)
            gaze = SubjectAnalysis.gaze(yaw: reading.yaw, roll: reading.roll)
        }

        return PhotoQuality(sharpness: frameSharpness,
                            subjectSharpness: subjectSharpness,
                            eyeSharpness: eyeSharpness,
                            eyesAreReal: subject?.eyesAreReal ?? false,
                            motionBlur: motion,
                            faceQuality: faces.best,
                            expression: expression,
                            gaze: gaze,
                            composition: composition,
                            subjectCoverage: subject?.coverage ?? 0,
                            clipping: clipping(of: luminance),
                            contrast: contrast(of: luminance),
                            faceCount: faces.count,
                            animalCount: subject?.animalCount ?? 0,
                            hasSubject: subject != nil)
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

    /// Sharpness inside a normalized region of the frame (origin top-left).
    ///
    /// The whole point of the subject work: a photo whose background is
    /// crisp and whose subject is soft should lose to one where that is
    /// reversed, and a measure over the whole frame cannot tell them apart.
    static func sharpness(of luminance: [Float], width: Int, height: Int,
                          region: CGRect) -> Float {
        let box = pixelBox(region, width: width, height: height)
        guard box.width > 2, box.height > 2 else {
            // Too small to measure — fall back to the frame rather than
            // reporting a confident zero.
            return sharpness(of: luminance, width: width, height: height)
        }
        var sum: Float = 0, sumSquares: Float = 0, count: Float = 0
        for y in max(box.minY, 1)..<min(box.maxY, height - 1) {
            for x in max(box.minX, 1)..<min(box.maxX, width - 1) {
                let i = y * width + x
                let laplacian = 4 * luminance[i]
                    - luminance[i - 1] - luminance[i + 1]
                    - luminance[i - width] - luminance[i + width]
                sum += laplacian
                sumSquares += laplacian * laplacian
                count += 1
            }
        }
        guard count > 0 else { return sharpness(of: luminance, width: width, height: height) }
        let mean = sum / count
        let variance = max(sumSquares / count - mean * mean, 0)
        let scaled = variance * 900
        return min(scaled / (scaled + 1), 1)
    }

    /// How one-directional the blur is in a region, 0…1.
    ///
    /// Compares gradient energy along four orientations. Defocus is
    /// isotropic — it softens every direction equally — while camera shake
    /// and a moving subject smear along one axis and leave the perpendicular
    /// one comparatively intact. The ratio between the weakest and strongest
    /// orientation is therefore "did something move", separately from "is it
    /// soft".
    ///
    /// Gated on there being real detail to judge: a smooth region (a sky, a
    /// wall) has almost no gradient in any direction, and the ratio between
    /// two near-zero numbers is noise, not motion.
    static func directionalBlur(of luminance: [Float], width: Int, height: Int,
                                region: CGRect) -> Float {
        let box = pixelBox(region, width: width, height: height)
        guard box.width > 4, box.height > 4 else { return 0 }

        // Horizontal, vertical, and both diagonals.
        let offsets: [(dx: Int, dy: Int)] = [(1, 0), (0, 1), (1, 1), (1, -1)]
        var energy = [Float](repeating: 0, count: offsets.count)
        var count: Float = 0

        for y in max(box.minY, 1)..<min(box.maxY, height - 1) {
            for x in max(box.minX, 1)..<min(box.maxX, width - 1) {
                let i = y * width + x
                for (index, offset) in offsets.enumerated() {
                    let j = i + offset.dy * width + offset.dx
                    let difference = luminance[i] - luminance[j]
                    energy[index] += difference * difference
                }
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        for index in energy.indices { energy[index] /= count }

        guard let strongest = energy.max(), let weakest = energy.min() else { return 0 }
        // Not enough detail anywhere to say anything.
        guard strongest > 0.00002 else { return 0 }

        let anisotropy = 1 - (weakest / strongest)
        // Some anisotropy is normal — real scenes have horizons and edges —
        // so only the strongly directional part counts as motion.
        return min(max((anisotropy - 0.45) / 0.45, 0), 1)
    }

    /// A normalized rect (origin top-left) as pixel bounds, clamped.
    private static func pixelBox(_ region: CGRect, width: Int, height: Int)
        -> (minX: Int, minY: Int, maxX: Int, maxY: Int, width: Int, height: Int) {
        // Scale first, then round. Rounding the normalized value up lands
        // on 1.0 for anything above zero, which quietly expands every
        // region to the whole frame — and a subject measure that is really
        // a frame measure is the bug this file exists to fix.
        let minX = max(0, min(width, Int((region.minX * CGFloat(width)).rounded(.down))))
        let maxX = max(0, min(width, Int((region.maxX * CGFloat(width)).rounded(.up))))
        let minY = max(0, min(height, Int((region.minY * CGFloat(height)).rounded(.down))))
        let maxY = max(0, min(height, Int((region.maxY * CGFloat(height)).rounded(.up))))
        return (minX, minY, maxX, maxY, max(0, maxX - minX), max(0, maxY - minY))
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

    /// How far apart in time two photos can be and still be the same moment.
    ///
    /// Appearance alone is not enough once the input is a whole day rather
    /// than one burst: consecutive scenes in the same room, on the same
    /// hillside, at the same table look alike, and single-link clustering
    /// will happily chain them into one enormous group with a single
    /// "keeper" standing for the afternoon. Time is what separates "three
    /// frames of the same thing" from "the same place, an hour later".
    ///
    /// Two minutes is deliberately generous: it covers reframing, changing
    /// a lens, waiting for someone to look up — and it is far short of the
    /// gap between two things worth photographing separately.
    static let sameMomentInterval: TimeInterval = 120

    /// Groups by appearance *and* capture time.
    ///
    /// Both must agree. Photos that look alike but were taken an hour apart
    /// are two photographs, not a burst, and picking one of them to keep is
    /// not a decision anyone asked for.
    static func group(prints: [VNFeaturePrintObservation?],
                      dates: [Date?],
                      threshold: Float = duplicateDistance,
                      interval: TimeInterval = sameMomentInterval) -> [Int] {
        guard prints.count == dates.count else { return group(prints: prints, threshold: threshold) }
        return group(count: prints.count, threshold: threshold) { a, b in
            guard let first = prints[a], let second = prints[b] else { return nil }
            if let dateA = dates[a], let dateB = dates[b],
               abs(dateA.timeIntervalSince(dateB)) > interval {
                return nil
            }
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
        return cull(candidates, assignments: group(prints: prints,
                                                   dates: candidates.map(\.captureDate)))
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
            // A pick someone made by hand outranks the score. Re-analysing
            // should never quietly overrule a decision already taken.
            if let manual = members.firstIndex(where: { $0.isManualPick }) {
                members[manual].isKeeper = true
            } else if !members.isEmpty {
                members[0].isKeeper = true
            }
            return CullGroup(id: key, candidates: members)
        }
    }
}
