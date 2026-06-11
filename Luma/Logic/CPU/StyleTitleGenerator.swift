//
//  StyleTitleGenerator.swift
//  Luma
//
//  Vision-generated descriptive style titles. When a user adds a style
//  (reference photo), we classify the scene with VNClassifyImageRequest
//  and bucket its dominant tone, composing a title like
//  "Sunset · Beach · Warm tones". Titles persist in ImageManager's
//  id-mapping metadata; user renames (titleSource: .user) always beat
//  generated titles.
//

import UIKit
import Vision
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "StyleTitleGenerator")

/// One scene/object classification label with its confidence.
struct StyleClassification: Equatable {
    let identifier: String
    let confidence: Float
}

/// Abstraction over image classification so tests can mock Vision.
protocol StyleImageClassifying {
    func classify(_ image: UIImage) -> [StyleClassification]
}

/// Production classifier backed by Vision's VNClassifyImageRequest.
struct VisionStyleImageClassifier: StyleImageClassifying {
    func classify(_ image: UIImage) -> [StyleClassification] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            logger.error("Vision classification failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
        return (request.results ?? []).map {
            StyleClassification(identifier: $0.identifier, confidence: $0.confidence)
        }
    }
}

enum StyleTitleGenerator {

    /// Minimum classification confidence for a label to appear in the title.
    static let confidenceThreshold: Float = 0.3
    /// Maximum number of scene/object labels in a composed title.
    static let maxLabels = 2

    // MARK: - Tone analysis

    /// Deterministic dominant-tone bucket from average hue/saturation.
    /// Downscales to a tiny bitmap, averages saturation and the circular
    /// (saturation-weighted) mean hue, then buckets:
    /// low saturation → Muted; warm hues → Warm tones; blue/cyan hues →
    /// Cool blues; everything else → Vibrant (high sat) or Muted.
    static func toneLabel(for image: UIImage) -> String {
        let width = 16, height = 16
        let bytesPerPixel = 4
        var buffer = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        guard let cgImage = image.cgImage,
              let context = CGContext(data: &buffer, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: bytesPerPixel * width,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return "Muted"
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var satSum: Double = 0
        var hueX: Double = 0   // saturation-weighted unit-vector components
        var hueY: Double = 0
        let pixelCount = width * height
        for i in stride(from: 0, to: buffer.count, by: bytesPerPixel) {
            let r = Double(buffer[i]) / 255.0
            let g = Double(buffer[i + 1]) / 255.0
            let b = Double(buffer[i + 2]) / 255.0
            let maxC = max(r, g, b), minC = min(r, g, b)
            let delta = maxC - minC
            let sat = maxC > 0 ? delta / maxC : 0
            satSum += sat
            guard delta > 0 else { continue }
            var hue: Double
            if maxC == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxC == g { hue = (b - r) / delta + 2 }
            else { hue = (r - g) / delta + 4 }
            hue *= 60
            if hue < 0 { hue += 360 }
            let radians = hue * .pi / 180
            hueX += cos(radians) * sat
            hueY += sin(radians) * sat
        }

        let avgSat = satSum / Double(pixelCount)
        if avgSat < 0.18 { return "Muted" }

        var avgHue = atan2(hueY, hueX) * 180 / .pi
        if avgHue < 0 { avgHue += 360 }

        if avgHue < 70 || avgHue >= 320 { return "Warm tones" }
        if avgHue >= 150 && avgHue < 270 { return "Cool blues" }
        return avgSat >= 0.45 ? "Vibrant" : "Muted"
    }

    // MARK: - Title composition

    /// Cleans a Vision identifier ("beach_sand" → "Beach Sand") for display.
    static func displayLabel(from identifier: String) -> String {
        identifier
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    /// Composes "Sunset · Beach · Warm tones" from classifications + tone.
    /// Labels are confidence-filtered (≥ 0.3), best-first, max 2; the tone
    /// bucket always closes the title, so the result is never empty.
    static func composeTitle(classifications: [StyleClassification], tone: String) -> (title: String, labels: [String]) {
        let labels = classifications
            .filter { $0.confidence >= confidenceThreshold }
            .sorted { $0.confidence > $1.confidence }
            .prefix(maxLabels)
            .map { displayLabel(from: $0.identifier) }
        return ((labels + [tone]).joined(separator: " · "), Array(labels))
    }

    /// Generates a descriptive title + keyword labels for a style image.
    static func generateTitle(for image: UIImage, classifier: StyleImageClassifying) -> (title: String, labels: [String]) {
        composeTitle(classifications: classifier.classify(image), tone: toneLabel(for: image))
    }

    // MARK: - Naming engine

    /// Generates titles for styles in `folderName` that need one.
    /// Never touches `.user` titles; with `regenerate: true` it re-derives
    /// existing `.generated` titles too, otherwise only untitled styles.
    /// Synchronous (callers choose their queue); idempotent.
    static func nameStyles(folderName: String = "refs",
                           classifier: StyleImageClassifying = VisionStyleImageClassifier(),
                           regenerate: Bool = false) {
        let metadata = ImageManager.styleMetadata(folderName: folderName)
        let needsTitle = metadata.filter { _, meta in
            switch meta.titleSource {
            case .user: return false
            case .generated: return regenerate
            case nil: return true
            }
        }
        guard !needsTitle.isEmpty else { return }
        let images = ImageManager.loadImagesFromDisk(folderName: folderName, ids: Array(needsTitle.keys), maxWidth: 256)
        for (id, image) in images {
            let (title, labels) = generateTitle(for: image, classifier: classifier)
            ImageManager.setStyleTitle(title, source: .generated, labels: labels, for: id, folderName: folderName)
        }
    }
}

/// One-shot migration: on first launch after the style-titles update,
/// generate titles for all existing (legacy, untitled) styles.
enum StyleTitleMigrator {
    static let migrationFlagKey = "styleTitlesMigrated"

    /// Synchronous, idempotent core (testable). Returns true if it ran.
    @discardableResult
    static func runIfNeeded(folderName: String = "refs",
                            classifier: StyleImageClassifying = VisionStyleImageClassifier(),
                            defaults: UserDefaults = LumaSettings.defaults) -> Bool {
        guard !defaults.bool(forKey: migrationFlagKey) else { return false }
        StyleTitleGenerator.nameStyles(folderName: folderName, classifier: classifier)
        defaults.set(true, forKey: migrationFlagKey)
        return true
    }

    /// Fire-and-forget background entry point for app launch.
    static func runIfNeededInBackground() {
        guard !LumaSettings.defaults.bool(forKey: migrationFlagKey) else { return }
        Task.detached(priority: .background) {
            if runIfNeeded() {
                StyleIndexer.reindex()
            }
        }
    }
}
