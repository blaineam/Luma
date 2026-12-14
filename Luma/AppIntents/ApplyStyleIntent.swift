//
//  ApplyStyleIntent.swift
//  Luma
//
//  "Apply Style" — develops a photo in one of the user's Luma styles and
//  returns the edited image, fully routed through the existing edit
//  pipeline (ImageMatcher auto-match + StyleSolver + LumaRenderer).
//
//  In Shortcuts, photo-library photos are handed to the Photo parameter
//  as image files automatically, so both files and library photos work.
//
//  Siri voice / bare Spotlight invocations arrive WITHOUT a photo, and Siri
//  cannot present a file/photo picker for IntentFile parameters (a
//  request-value dialog just loops). So when Photo is empty the intent
//  defaults to the user's most-recent photo behind a confirmation, and when
//  that isn't possible (no Photos access, empty library) it continues in
//  the app with the chosen style carried into the edits picker.
//

import AppIntents
import SwiftUI
import UIKit

struct ApplyStyleIntent: AppIntent, ProgressReportingIntent, ForegroundContinuableIntent {
    static let title: LocalizedStringResource = "Apply Style"
    static let description = IntentDescription(
        "Develops a photo in one of your Luma styles and returns the edited image. Leave Photo empty to develop your most recent photo, and leave Style empty to auto-match the closest style, just like in the app.",
        categoryName: "Editing",
        resultValueName: "Styled Photo"
    )

    // supportedContentTypes [.image] covers JPEG/PNG/HEIC/…. Deliberately NO
    // requestValueDialog: Siri can't present a photo picker for IntentFile
    // parameters, so prompting from a voice invocation loops forever.
    @Parameter(
        title: "Photo",
        description: "The photo to develop — a photo from your library or an image file. Leave empty to use your most recent photo.",
        supportedContentTypes: [.image]
    )
    var photo: IntentFile?

    @Parameter(
        title: "Style",
        description: "The Luma style to apply. Leave empty to auto-match the best style for the photo."
    )
    var style: StyleEntity?

    @Parameter(
        title: "Intensity",
        description: "Develop intensity from 0 to 100. Leave empty to use your default intensity setting.",
        inclusiveRange: (0, 100)
    )
    var intensity: Double?

    @Parameter(
        title: "Match Rank",
        description: "Only used when Style is empty: 1 develops with the best-matching style (the default), 2 with the second-best, and so on.",
        default: 1
    )
    var matchRank: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Develop \(\.$photo) with \(\.$style)") {
            \.$intensity
            \.$matchRank
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetView {
        let pipeline = EditPipelineProvider.make()
        progress.totalUnitCount = 5

        // 1) Resolve the input photo: explicit parameter, else the user's
        //    latest photo behind a confirmation, else continue in the app.
        let inputFile: IntentFile
        switch await Self.resolvePhotoSource(provided: photo, provider: LatestPhotoProviderFactory.make()) {
        case .provided(let file):
            inputFile = file
        case .latest(let latest):
            try await IntentConfirmerFactory.make().confirmLatestPhoto(
                for: self,
                message: Self.latestPhotoConfirmationMessage(styleName: style?.name),
                thumbnailData: latest.thumbnailData
            )
            inputFile = IntentFile(data: latest.data, filename: latest.filename)
        case .openApp:
            let styleID = style?.id
            throw needsToContinueInForegroundError(
                IntentDialog("Luma can't reach your photos from here. Pick a photo in the app to develop it\(style.map { " with \($0.name)" } ?? "").")
            ) {
                EditPickerRouter.shared.requestEditPicker(styleID: styleID)
            }
        }
        progress.completedUnitCount = 1

        // Free-tier edit allowance: a new photo past the monthly cap needs a plan. Same rule as the editor.
        let editPhotoID = try await LumaSuite.shared.requireEditForIntent(photoData: inputFile.data)

        // 2) Decode the input photo — via IntentImageNormalizer, NOT
        //    UIImage(data:). The latest-photo path delivers the full-res
        //    original (24–48 MP HEICs), and full-size decodes through the
        //    Metal pipeline jetsam-kill the background-launched app process.
        //    The normalizer downsamples while decoding and bakes in EXIF
        //    orientation, so HEICs and rotated JPEGs arrive upright.
        guard let edit = IntentImageNormalizer.normalizedImage(from: inputFile.data) else {
            throw EditPipelineError.invalidImage
        }
        progress.completedUnitCount = 2

        // 3) Resolve the style: explicit pick, or ranked auto-match.
        //    Match Rank applies ONLY when no explicit style is given:
        //    1 = best match (classic auto behavior), n = nth-best.
        let styleImage: UIImage
        if let style {
            let styles = pipeline.loadStyles(maxWidth: nil)
            guard let image = styles[style.id] else {
                throw EditPipelineError.styleNotFound(style.name)
            }
            styleImage = image
        } else {
            let ranked = try pipeline.rankedMatches(for: edit)
            guard matchRank >= 1, matchRank <= ranked.count else {
                throw EditPipelineError.matchRankOutOfRange(rank: matchRank, styleCount: ranked.count)
            }
            styleImage = ranked[matchRank - 1].image
        }
        progress.completedUnitCount = 3

        // 4) Develop through the existing Metal pipeline.
        let resolvedIntensity = Float(intensity ?? LumaSettings.defaultIntensity)
        let developed = try pipeline.develop(edit: edit, style: styleImage, intensity: resolvedIntensity)
        progress.completedUnitCount = 4

        guard let jpeg = developed.jpegData(compressionQuality: 0.95) else {
            throw EditPipelineError.developFailed
        }
        let baseName = (inputFile.filename as NSString).deletingPathExtension
        let filename = "\(baseName.isEmpty ? "Photo" : baseName) (Luma).jpg"
        let file = IntentFile(data: jpeg, filename: filename, type: .jpeg)

        // 5) Persist + show the result. A bare Siri voice invocation has no
        //    next action to consume a returned value, so Siri silently
        //    discards a value-only result (QA build 11: "doesn't save or show
        //    anything"). Saving to the library + returning a dialog and
        //    snippet makes the outcome observable in every invocation
        //    context; save failures throw — never a silent success.
        try await EditedPhotoSaverFactory.make().save(jpegData: jpeg, filename: filename)
        await LumaSuite.shared.recordEditFromIntent(photoID: editPhotoID)
        progress.completedUnitCount = 5

        return .result(
            value: file,
            dialog: IntentDialog("\(Self.savedDialogMessage(styleName: style?.name))"),
            view: LatestPhotoSnippetView(thumbnailData: Self.snippetThumbnailData(from: developed))
        )
    }

    /// "Developed with <style> and saved to your Photos." — names the explicit
    /// style, or the auto-match behavior when none was chosen.
    static func savedDialogMessage(styleName: String?) -> String {
        if let styleName {
            return String(localized: "Developed with \(styleName) and saved to your Photos.")
        }
        return String(localized: "Developed with the best-matching style and saved to your Photos.")
    }

    /// Small JPEG of the developed image for the result snippet (nil when it
    /// can't be made — the dialog still shows).
    static func snippetThumbnailData(from image: UIImage, maxWidth: CGFloat = 512) -> Data? {
        let thumb = image.size.width > maxWidth ? (image.scaleImage(toWidth: maxWidth) ?? image) : image
        return thumb.jpegData(compressionQuality: 0.8)
    }

    // MARK: - Photo source resolution (the Siri fallback ladder)

    /// Where the input photo comes from, decided by `resolvePhotoSource`.
    enum ResolvedPhotoSource {
        /// Photo parameter was supplied (Shortcuts) — use it unchanged.
        case provided(IntentFile)
        /// No parameter: the user's latest photo, pending confirmation.
        case latest(LatestPhoto)
        /// No parameter and no latest photo available (no Photos access,
        /// empty library, or load failure) — continue in the app.
        case openApp
    }

    /// Pure decision ladder, separated from `perform()` so tests can drive
    /// it directly with a mocked provider.
    static func resolvePhotoSource(
        provided: IntentFile?,
        provider: LatestPhotoProviding
    ) async -> ResolvedPhotoSource {
        if let provided { return .provided(provided) }
        do {
            return .latest(try await provider.fetchLatestPhoto())
        } catch {
            return .openApp
        }
    }

    /// "Edit your latest photo with <style>?" — names the explicit style, or
    /// the auto-match behavior when none was chosen.
    static func latestPhotoConfirmationMessage(styleName: String?) -> String {
        if let styleName {
            return String(localized: "Edit your latest photo with \(styleName)?")
        }
        return String(localized: "Edit your latest photo with the best-matching style?")
    }
}

// MARK: - Confirmation seam

/// Test seam around Siri's confirmation UI: production asks via
/// `requestConfirmation`, tests substitute a recorder (the real call needs a
/// live Siri/Shortcuts presentation context).
protocol IntentConfirming {
    func confirmLatestPhoto<Intent: AppIntent>(for intent: Intent, message: String, thumbnailData: Data?) async throws
}

/// Production confirmer: system confirmation with the latest-photo thumbnail
/// as the snippet when one is available. Throws when the user declines,
/// which cancels the intent — exactly what we want.
struct SiriIntentConfirmer: IntentConfirming {
    func confirmLatestPhoto<Intent: AppIntent>(for intent: Intent, message: String, thumbnailData: Data?) async throws {
        try await intent.requestConfirmation(actionName: .continue, dialog: IntentDialog("\(message)")) {
            LatestPhotoSnippetView(thumbnailData: thumbnailData)
        }
    }
}

/// Factory the intent resolves its confirmer from; tests swap in a mock.
enum IntentConfirmerFactory {
    static var make: () -> IntentConfirming = { SiriIntentConfirmer() }
}

/// Thumbnail snippet shown under the "Edit your latest photo…?" confirmation.
/// Renders nothing when no thumbnail could be made (dialog still shows).
struct LatestPhotoSnippetView: View {
    let thumbnailData: Data?

    var body: some View {
        if let thumbnailData, let image = UIImage(data: thumbnailData) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(8)
        }
    }
}
