//
//  AutoStraighten.swift
//  Luma
//
//  Levelling a photo from what Vision can see in it.
//

import CoreImage
import Vision
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "AutoStraighten")

enum AutoStraighten {

    /// The straighten angle, in degrees, that levels this photo — or nil
    /// when Vision cannot find a horizon to level against.
    ///
    /// Returning nil rather than zero matters: zero is a claim that the
    /// photo is already level, and the editor should say "couldn't find a
    /// horizon" instead of silently doing nothing.
    static func angle(for image: CIImage) -> Float? {
        let request = VNDetectHorizonRequest()
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            logger.error("Horizon detection failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard let observation = request.results?.first as? VNHorizonObservation else { return nil }

        // Vision reports how far the horizon is off level; straightening is
        // the opposite rotation. The renderer's positive direction is
        // clockwise, which is the same sense, so the sign passes straight
        // through.
        let degrees = Float(observation.angle * 180 / .pi)
        guard degrees.isFinite else { return nil }
        // A detector that reports a 40° horizon has found something that is
        // not a horizon; a real hand-held tilt is a few degrees.
        guard abs(degrees) <= 15 else {
            logger.log("Ignoring an implausible horizon angle of \(degrees, privacy: .public)°")
            return nil
        }
        return LumaAdjustments.clamp(degrees, -45, 45)
    }

    static func angle(for image: UIImage) -> Float? {
        guard let ci = LumaImageLoader.ciImage(from: image) else { return nil }
        return angle(for: ci)
    }
}
