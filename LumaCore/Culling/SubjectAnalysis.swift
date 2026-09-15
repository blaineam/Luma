//
//  SubjectAnalysis.swift
//  Luma
//
//  Finding what a photo is *of*, and judging the photo on that rather than
//  on the frame as a whole.
//
//  Everything here is split into a Vision half and a pure-arithmetic half.
//  The arithmetic half is where all the judgement lives and it is testable
//  on the simulator; Vision's detectors are not available there, so a
//  Vision-coupled test would simply not run.
//

import Foundation
import CoreGraphics
import Vision
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma",
                            category: "SubjectAnalysis")

/// Where the subject is, and where to look for its eyes.
///
/// Rectangles are normalized to the image, origin top-left, so they can be
/// applied to a buffer of any size.
struct SubjectRegion: Equatable {
    /// The subject's bounds.
    var bounds: CGRect
    /// The part to judge focus on hardest. Nil when there is nothing better
    /// than the whole subject.
    var eyes: CGRect?
    /// True when `eyes` really is the eyes — a detected face, or animal eye
    /// joints Vision was confident about. False when it is a guessed head
    /// region, which must not be reported as an eye measurement.
    var eyesAreReal: Bool = false
    /// Fraction of the frame the subject occupies.
    var coverage: Float
    var faceCount: Int
    var animalCount: Int
}

enum SubjectAnalysis {

    // MARK: - Pure judgement

    /// Composition, 0…1.
    ///
    /// Three things a person notices immediately, and nothing that pretends
    /// to be taste:
    ///
    /// - **Size.** A subject filling 8–60% of the frame reads as deliberate.
    ///   Much smaller is a snapshot of a scene that happens to contain it;
    ///   much larger is usually a crop that lost the context.
    /// - **Placement.** Centred or on a thirds intersection, both of which
    ///   are compositions. Halfway between the two is the one that looks
    ///   like an accident.
    /// - **Wholeness.** A subject running off the edge of the frame is the
    ///   fault people spot first in their own photos.
    static func composition(subject: CGRect, coverage: Float) -> Float {
        guard subject.width > 0, subject.height > 0 else { return 0.5 }

        // Size.
        let sizeScore: Float
        switch coverage {
        case ..<0.02:      sizeScore = 0.25
        case 0.02..<0.08:  sizeScore = 0.25 + (coverage - 0.02) / 0.06 * 0.6
        case 0.08...0.6:   sizeScore = 1
        case 0.6...0.85:   sizeScore = 1 - (coverage - 0.6) / 0.25 * 0.35
        default:           sizeScore = 0.6
        }

        // Placement: the better of centred and thirds.
        let cx = Float(subject.midX), cy = Float(subject.midY)
        let centred = 1 - min(hypot(cx - 0.5, cy - 0.5) / 0.5, 1)
        var thirds: Float = 0
        for tx in [Float(1.0 / 3), Float(2.0 / 3)] {
            for ty in [Float(1.0 / 3), Float(2.0 / 3)] {
                thirds = max(thirds, 1 - min(hypot(cx - tx, cy - ty) / 0.28, 1))
            }
        }
        let placement = max(centred, thirds)

        // Wholeness. A subject touching an edge is only a fault when it is
        // also large — a distant figure near the frame edge is a different
        // picture from a face with its chin cut off.
        let bleed = Float(max(0, -subject.minX) + max(0, subject.maxX - 1)
                          + max(0, -subject.minY) + max(0, subject.maxY - 1))
        let touching = subject.minX <= 0.005 || subject.maxX >= 0.995
            || subject.minY <= 0.005 || subject.maxY >= 0.995
        let severity = min(bleed * 2 + (touching && coverage > 0.25 ? 0.35 : 0), 1)
        let wholeness = 1 - severity

        return min(max(sizeScore * 0.35 + placement * 0.35 + wholeness * 0.3, 0), 1)
    }

    /// Smiling and eyes open, from the mouth and eye landmarks.
    ///
    /// Eyes-open is measured as the openness of the eye polygon relative to
    /// its width, which is the aspect ratio a blink collapses. Smiling reads
    /// the mouth's curvature — the corners sitting higher than its middle —
    /// rather than mouth openness, which a yawn also produces.
    static func expression(eyeOpenness: Float?, smile: Float?) -> Float? {
        switch (eyeOpenness, smile) {
        case let (.some(eyes), .some(smile)):
            // Eyes dominate: a closed-eyed smile is not the keeper.
            return min(max(eyes * 0.7 + smile * 0.3, 0), 1)
        case let (.some(eyes), .none):
            return min(max(eyes, 0), 1)
        case let (.none, .some(smile)):
            return min(max(smile, 0), 1)
        case (.none, .none):
            return nil
        }
    }

    /// How close to facing the camera, from head yaw and roll in radians.
    static func gaze(yaw: Float?, roll: Float?) -> Float? {
        guard yaw != nil || roll != nil else { return nil }
        // A quarter turn away is fully "not looking"; a slight turn is
        // flattering rather than a fault, so the falloff starts gently.
        let yawPenalty = min(abs(yaw ?? 0) / (.pi / 4), 1)
        let rollPenalty = min(abs(roll ?? 0) / (.pi / 4), 1) * 0.5
        return min(max(1 - (yawPenalty * 0.8 + rollPenalty * 0.2), 0), 1)
    }

    /// Where an animal's head is, given its bounding box.
    ///
    /// The fallback for when pose detection finds no eye joints. It is a
    /// guess at the head end of the box, and because it is a guess the
    /// caller reports it as *head* sharpness rather than eye sharpness —
    /// claiming "Eyes 95" for a dog photographed in profile with its eyes
    /// behind its fur is measuring fur and calling it something else.
    static func animalHeadRegion(in bounds: CGRect) -> CGRect {
        let portrait = bounds.height >= bounds.width
        if portrait {
            // Sitting or standing: head on top.
            return CGRect(x: bounds.minX + bounds.width * 0.15,
                          y: bounds.minY,
                          width: bounds.width * 0.7,
                          height: bounds.height * 0.42)
        }
        // Lying down or side-on: the head is at one end and there is no way
        // to tell which, so take the upper band across the whole width and
        // let the eye measure find whichever end has detail.
        return CGRect(x: bounds.minX,
                      y: bounds.minY,
                      width: bounds.width,
                      height: bounds.height * 0.55)
    }

    // MARK: - Vision

    /// Finds the subject: faces first, then animals, then a segmentation.
    ///
    /// The order is by specificity, not by preference — a face gives an eye
    /// region, an animal gives a head guess, and segmentation gives only an
    /// outline. Each is a better answer to "where should focus be sharp"
    /// than the one after it.
    static func subject(in image: CGImage) -> SubjectRegion? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard width > 0, height > 0 else { return nil }

        let faces = faceObservations(in: image)
        let animals = animalObservations(in: image)

        // Vision's boundingBox is normalized with a bottom-left origin.
        func flip(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }

        if !faces.isEmpty {
            let boxes = faces.map { flip($0.boundingBox) }
            let union = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            // The largest face is the one whose eyes matter.
            let principal = boxes.max { $0.width * $0.height < $1.width * $1.height }
            return SubjectRegion(bounds: union,
                                 eyes: principal.map(eyeBand(in:)),
                                 eyesAreReal: true,
                                 coverage: Float(union.width * union.height),
                                 faceCount: faces.count,
                                 animalCount: animals.count)
        }

        if !animals.isEmpty {
            let boxes = animals.map { flip($0.boundingBox) }
            let union = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            let principal = boxes.max { $0.width * $0.height < $1.width * $1.height } ?? union
            // Vision's animal *pose* request reports eye joints with a
            // confidence, which is the difference between knowing where the
            // eyes are and guessing. A dog in profile with its eyes behind
            // its fur produces low-confidence joints, and then Luma says
            // nothing about eyes rather than scoring the fur.
            let eyes = animalEyeRegion(in: image)
            return SubjectRegion(bounds: union,
                                 eyes: eyes ?? animalHeadRegion(in: principal),
                                 eyesAreReal: eyes != nil,
                                 coverage: Float(union.width * union.height),
                                 faceCount: 0,
                                 animalCount: animals.count)
        }

        guard let mask = foregroundBounds(in: image) else { return nil }
        return SubjectRegion(bounds: mask.bounds,
                             eyes: nil,
                             eyesAreReal: false,
                             coverage: mask.coverage,
                             faceCount: 0,
                             animalCount: 0)
    }

    /// The region around a detected animal's eyes, or nil when Vision could
    /// not see them.
    ///
    /// Requires both a joint and real confidence in it. A joint Vision is
    /// unsure about is Vision saying "an eye would be about there if you
    /// could see it", which is not a thing to measure sharpness on.
    static func animalEyeRegion(in image: CGImage) -> CGRect? {
        let request = VNDetectAnimalBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch {
            return nil
        }
        guard let animal = request.results?.first else { return nil }

        var points: [CGPoint] = []
        for joint in [VNAnimalBodyPoseObservation.JointName.leftEye,
                      .rightEye] {
            guard let point = try? animal.recognizedPoint(joint),
                  point.confidence > 0.5 else { continue }
            // Vision's point space is bottom-left; flip to match everything
            // else here.
            points.append(CGPoint(x: point.location.x, y: 1 - point.location.y))
        }
        guard !points.isEmpty else { return nil }

        let xs = points.map(\.x), ys = points.map(\.y)
        let box = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                         width: (xs.max() ?? 0) - (xs.min() ?? 0),
                         height: (ys.max() ?? 0) - (ys.min() ?? 0))
        // One eye gives a zero-size box, two give a thin line; pad both into
        // a region big enough to measure.
        let padding = max(box.width, 0.06)
        return box.insetBy(dx: -padding * 0.6, dy: -padding * 0.6)
    }

    /// The band across a face where the eyes are — the upper third, inset
    /// from the sides so hair and ears do not dilute it.
    static func eyeBand(in face: CGRect) -> CGRect {
        CGRect(x: face.minX + face.width * 0.1,
               y: face.minY + face.height * 0.2,
               width: face.width * 0.8,
               height: face.height * 0.3)
    }

    private static func faceObservations(in image: CGImage) -> [VNFaceObservation] {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch {
            logger.error("Face landmarks failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
        return request.results ?? []
    }

    private static func animalObservations(in image: CGImage) -> [VNRecognizedObjectObservation] {
        let request = VNRecognizeAnimalsRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch {
            logger.error("Animal detection failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
        // Vision reports low-confidence guesses too; a maybe-dog is not a
        // subject to hang a focus judgement on.
        return (request.results ?? []).filter { $0.confidence > 0.6 }
    }

    /// Bounds of the segmented foreground, for photos with no face and no
    /// animal — a flower, a plate, a bicycle.
    private static func foregroundBounds(in image: CGImage) -> (bounds: CGRect, coverage: Float)? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch {
            // No subject is a normal outcome, not a failure worth logging
            // loudly: landscapes have none.
            return nil
        }
        guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
        guard let buffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances,
                                                                  from: handler) else { return nil }
        return maskBounds(buffer)
    }

    /// Tight bounds of the non-zero part of a mask, normalized top-left.
    private static func maskBounds(_ buffer: CVPixelBuffer) -> (bounds: CGRect, coverage: Float)? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0,
              let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let pointer = base.assumingMemoryBound(to: UInt8.self)
        // The mask comes back as 8-bit or float depending on the OS; only
        // the 8-bit case is walked here, and anything else is declined
        // rather than misread as an empty subject.
        guard format == kCVPixelFormatType_OneComponent8 else { return nil }

        var minX = width, minY = height, maxX = -1, maxY = -1
        var covered = 0
        for y in 0..<height {
            let row = pointer + y * stride
            for x in 0..<width where row[x] > 127 {
                covered += 1
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY, covered > 0 else { return nil }
        let bounds = CGRect(x: CGFloat(minX) / CGFloat(width),
                            y: CGFloat(minY) / CGFloat(height),
                            width: CGFloat(maxX - minX + 1) / CGFloat(width),
                            height: CGFloat(maxY - minY + 1) / CGFloat(height))
        return (bounds, Float(covered) / Float(width * height))
    }

    /// Eye openness and smile for the best face in the frame.
    static func faceExpression(in image: CGImage) -> (eyeOpenness: Float?, smile: Float?, yaw: Float?, roll: Float?) {
        let faces = faceObservations(in: image)
        guard let face = faces.max(by: {
            $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
        }) else { return (nil, nil, nil, nil) }

        let yaw = face.yaw.map { Float(truncating: $0) }
        let roll = face.roll.map { Float(truncating: $0) }
        guard let landmarks = face.landmarks else { return (nil, nil, yaw, roll) }

        let openness = [landmarks.leftEye, landmarks.rightEye]
            .compactMap { $0 }
            .compactMap(eyeOpenness(of:))
            .max()
        let smile = landmarks.outerLips.flatMap(smileCurvature(of:))
        return (openness, smile, yaw, roll)
    }

    /// How open an eye is: the polygon's height over its width.
    ///
    /// An open eye is roughly 1:3; a closed one collapses toward a line.
    /// Normalized so 0.12 reads as shut and 0.30 as fully open.
    static func eyeOpenness(of region: VNFaceLandmarkRegion2D) -> Float? {
        let points = region.normalizedPoints
        guard points.count >= 4 else { return nil }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return nil }
        let width = maxX - minX
        guard width > 0 else { return nil }
        let ratio = Float((maxY - minY) / width)
        return min(max((ratio - 0.12) / 0.18, 0), 1)
    }

    /// Smile as the lift of the mouth corners above its middle.
    ///
    /// Reads curvature rather than openness: an open mouth is as likely to
    /// be a yawn or a shout as a grin, but corners above the centre line is
    /// what a smile is.
    static func smileCurvature(of lips: VNFaceLandmarkRegion2D) -> Float? {
        let points = lips.normalizedPoints
        guard points.count >= 6 else { return nil }
        let xs = points.map(\.x)
        guard let minX = xs.min(), let maxX = xs.max(), maxX > minX else { return nil }

        // Vision's landmark space is bottom-left, so a higher y is higher up.
        let leftCorner = points.min { $0.x < $1.x }
        let rightCorner = points.max { $0.x < $1.x }
        guard let left = leftCorner, let right = rightCorner else { return nil }
        let span = maxX - minX
        let middle = points.filter { abs($0.x - (minX + span / 2)) < span * 0.2 }
        guard !middle.isEmpty else { return nil }
        let middleY = middle.reduce(0) { $0 + $1.y } / CGFloat(middle.count)
        let cornerY = (left.y + right.y) / 2
        // Lift relative to mouth width, so it does not scale with face size.
        let lift = Float((cornerY - middleY) / span)
        return min(max((lift + 0.02) / 0.12, 0), 1)
    }
}
