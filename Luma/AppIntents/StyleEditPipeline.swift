//
//  StyleEditPipeline.swift
//  Luma
//
//  A thin, testable façade over the edit pipeline (ImageManager refs
//  storage + ImageMatcher + StyleSolver + LumaRenderer) so App Intents can
//  route through the exact same code path the UI uses, and tests can
//  substitute a mock.
//

import UIKit
import ImageIO

/// Errors surfaced by the style edit pipeline (and the App Intents built on it).
enum EditPipelineError: Error, CustomLocalizedStringResourceConvertible {
    case noStyles
    case styleNotFound(String)
    case invalidImage
    case developFailed
    case matchRankOutOfRange(rank: Int, styleCount: Int)
    case saveAccessDenied
    case saveFailed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noStyles:
            return "You haven't added any styles yet. Open Luma and tap Styles to pick photos whose look you like."
        case .styleNotFound(let id):
            return "The selected style could not be found (\(id)). It may have been replaced — open Luma to update your styles."
        case .invalidImage:
            return "The input couldn't be read as an image."
        case .developFailed:
            return "Luma couldn't develop this photo."
        case .matchRankOutOfRange(let rank, let styleCount):
            return "Match Rank \(rank) is out of range — you have \(styleCount) style\(styleCount == 1 ? "" : "s"), so the rank must be between 1 and \(styleCount)."
        case .saveAccessDenied:
            return "Luma developed your photo but isn't allowed to save it. Allow Luma to add photos in Settings > Privacy & Security > Photos, then try again."
        case .saveFailed(let reason):
            return "Luma developed your photo but couldn't save it to your photo library: \(reason)"
        }
    }
}

/// One entry in a best-first ranking of the user's styles against an input photo.
struct StyleMatch {
    let id: String
    let image: UIImage
    /// Similarity score 0–95 (ImageMatcher's histogram + variance metric).
    let score: Float
}

/// Abstraction over Luma's style-transfer pipeline.
protocol StyleEditPipelineProtocol {
    /// All saved style (reference) images keyed by their style id.
    func loadStyles(maxWidth: CGFloat?) -> [String: UIImage]
    /// Title/label metadata for the saved styles, keyed by style id.
    func styleMetadata() -> [String: StyleMetadata]
    /// Scores ALL styles against the given photo, ordered best-first.
    func rankedMatches(for edit: UIImage) throws -> [StyleMatch]
    /// Color-match + blend at the given intensity (0–100), returning the developed image.
    func develop(edit: UIImage, style: UIImage, intensity: Float) throws -> UIImage
    /// Renders a recipe already decided — Apply Recipe's path, with no
    /// solve. The recipe arrives scaled to its intensity.
    func render(recipe: LumaRecipe, on edit: UIImage) throws -> UIImage
}

extension StyleEditPipelineProtocol {
    /// Auto-match the best style for the given photo (rank 1 of the ranking).
    func bestMatchStyle(for edit: UIImage) throws -> (id: String, image: UIImage) {
        guard let best = try rankedMatches(for: edit).first else {
            throw EditPipelineError.developFailed
        }
        return (best.id, best.image)
    }
}

/// Production implementation backed by the real on-disk refs and Metal filter.
final class LumaEditPipeline: StyleEditPipelineProtocol {
    func loadStyles(maxWidth: CGFloat?) -> [String: UIImage] {
        ImageManager.loadImagesFromDisk(folderName: "refs", maxWidth: maxWidth)
    }

    func styleMetadata() -> [String: StyleMetadata] {
        ImageManager.styleMetadata(folderName: "refs")
    }

    func rankedMatches(for edit: UIImage) throws -> [StyleMatch] {
        let styles = loadStyles(maxWidth: 256)
        guard !styles.isEmpty else { throw EditPipelineError.noStyles }
        return ImageMatcher()
            .findMatches(editImage: edit.scaleImage(toWidth: 256) ?? edit, styleImages: styles)
            .map { StyleMatch(id: $0.0, image: $0.1, score: $0.2) }
    }

    func render(recipe: LumaRecipe, on edit: UIImage) throws -> UIImage {
        guard let developed = LumaRenderer.shared.render(recipe.sanitized(), on: edit, masks: MaskCache()) else {
            throw EditPipelineError.developFailed
        }
        return developed
    }

    func develop(edit: UIImage, style: UIImage, intensity: Float) throws -> UIImage {
        // Same path the app uses: fit the style as adjustments, then render
        // them at the requested intensity. The solve runs on a downscaled
        // copy because a style is a global property of an image.
        let solveSource = edit.scaleImage(toLongEdge: 512) ?? edit
        let adjustments = StyleSolver.solve(reference: style, target: solveSource)
        guard let developed = LumaRenderer.shared.render(adjustments.scaled(by: intensity / 100), on: edit) else {
            throw EditPipelineError.developFailed
        }
        return developed
    }
}

/// Factory the intents resolve their pipeline from; tests can swap in a mock.
enum EditPipelineProvider {
    static var make: () -> StyleEditPipelineProtocol = { LumaEditPipeline() }
}

// MARK: - Intent input normalization

/// Decodes intent photo inputs (IntentFile / latest-photo data) into a
/// memory-safe, upright UIImage for the edit pipeline.
///
/// Why this exists (QA: luma.intents.siri-phrase crash): Siri's latest-photo
/// path hands the intent the FULL-RESOLUTION original (a 24–48 MP HEIC is
/// typical). `UIImage(data:)` + the Metal pipeline then force several
/// full-size decodes and raw RGBA buffers (width × height × 4 bytes each —
/// ~200 MB *per copy* for a 48 MP photo), which blows past the jetsam limit
/// of an app process launched in the background by Siri and kills it right
/// after the photo is handed over. The in-app flow never sees this because
/// it develops at ≤ 640 px.
///
/// ImageIO's thumbnailing decodes *while* downsampling — the full-resolution
/// bitmap never materializes in memory — and `…ThumbnailWithTransform` bakes
/// the EXIF orientation in, so HEICs and oddly-oriented JPEGs come out as
/// plain upright `.up` images the Metal pipeline can ingest directly.
enum IntentImageNormalizer {
    /// Max long-edge for intent edits: bounded memory (a 2048² RGBA buffer is
    /// 16 MB) while staying comfortably above the in-app develop size.
    static let maxPixelSize: CGFloat = 2048

    /// Decode `data` into an upright image no larger than `maxPixelSize` on
    /// its long edge (never upscales). Returns nil when the data is not a
    /// readable image.
    static func normalizedImage(from data: Data, maxPixelSize: CGFloat = IntentImageNormalizer.maxPixelSize) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        // Orientation is baked into the pixels by the transform option, so
        // the UIImage is `.up` by construction.
        return UIImage(cgImage: cgImage)
    }
}

/// Shared access to the user settings the intents expose.
/// Note: "defaultIntesnity" is the historical @AppStorage key spelling — keep it.
enum LumaSettings {
    static var defaults: UserDefaults = .standard

    static let defaultIntensityKey = "defaultIntesnity"
    static let updateOriginalsKey = "updateOriginals"

    static var defaultIntensity: Double {
        get { defaults.object(forKey: defaultIntensityKey) as? Double ?? 70.0 }
        set { defaults.set(min(max(newValue, 0), 100), forKey: defaultIntensityKey) }
    }

    static var updateOriginals: Bool {
        get { defaults.object(forKey: updateOriginalsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: updateOriginalsKey) }
    }
}
