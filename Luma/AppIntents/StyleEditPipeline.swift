//
//  StyleEditPipeline.swift
//  Luma
//
//  A thin, testable façade over the existing edit pipeline
//  (ImageManager refs storage + ImageMatcher + ColorMatchFilter)
//  so App Intents can route through the exact same code path the
//  UI uses, and tests can substitute a mock.
//

import UIKit

/// Errors surfaced by the style edit pipeline (and the App Intents built on it).
enum EditPipelineError: Error, CustomLocalizedStringResourceConvertible {
    case noStyles
    case styleNotFound(String)
    case invalidImage
    case gpuUnavailable
    case developFailed

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noStyles:
            return "You haven't added any styles yet. Open Luma and tap Styles to pick photos whose look you like."
        case .styleNotFound(let id):
            return "The selected style could not be found (\(id)). It may have been replaced — open Luma to update your styles."
        case .invalidImage:
            return "The input couldn't be read as an image."
        case .gpuUnavailable:
            return "Luma's Metal image pipeline isn't available on this device."
        case .developFailed:
            return "Luma couldn't develop this photo."
        }
    }
}

/// Abstraction over Luma's style-transfer pipeline.
protocol StyleEditPipelineProtocol {
    /// All saved style (reference) images keyed by their style id.
    func loadStyles(maxWidth: CGFloat?) -> [String: UIImage]
    /// Auto-match the best style for the given photo, exactly like the UI does.
    func bestMatchStyle(for edit: UIImage) throws -> (id: String, image: UIImage)
    /// Color-match + blend at the given intensity (0–100), returning the developed image.
    func develop(edit: UIImage, style: UIImage, intensity: Float) throws -> UIImage
}

/// Production implementation backed by the real on-disk refs and Metal filter.
final class LumaEditPipeline: StyleEditPipelineProtocol {
    func loadStyles(maxWidth: CGFloat?) -> [String: UIImage] {
        ImageManager.loadImagesFromDisk(folderName: "refs", maxWidth: maxWidth)
    }

    func bestMatchStyle(for edit: UIImage) throws -> (id: String, image: UIImage) {
        let styles = loadStyles(maxWidth: 256)
        guard !styles.isEmpty else { throw EditPipelineError.noStyles }
        let match = ImageMatcher().findBestMatch(editImage: edit.scaleImage(toWidth: 256) ?? edit, styleImages: styles)
        guard let id = match.0, let image = match.1 else { throw EditPipelineError.developFailed }
        return (id, image)
    }

    func develop(edit: UIImage, style: UIImage, intensity: Float) throws -> UIImage {
        guard let filter = ColorMatchFilter() else { throw EditPipelineError.gpuUnavailable }
        guard let matched = filter.matchColor(style: style, edit: edit),
              let developed = filter.blendImages(base: edit, overlay: matched, intensity: intensity) else {
            throw EditPipelineError.developFailed
        }
        return developed
    }
}

/// Factory the intents resolve their pipeline from; tests can swap in a mock.
enum EditPipelineProvider {
    static var make: () -> StyleEditPipelineProtocol = { LumaEditPipeline() }
}

/// Shared access to the user settings the intents expose.
/// Note: "defaultIntesnity" is the historical @AppStorage key spelling — keep it.
enum LumaSettings {
    static var defaults: UserDefaults = .standard

    static let defaultIntensityKey = "defaultIntesnity"
    static let updateOriginalsKey = "updateOriginals"

    static var defaultIntensity: Double {
        get { defaults.object(forKey: defaultIntensityKey) as? Double ?? 50.0 }
        set { defaults.set(min(max(newValue, 0), 100), forKey: defaultIntensityKey) }
    }

    static var updateOriginals: Bool {
        get { defaults.object(forKey: updateOriginalsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: updateOriginalsKey) }
    }
}
