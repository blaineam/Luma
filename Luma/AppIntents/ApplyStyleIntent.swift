//
//  ApplyStyleIntent.swift
//  Luma
//
//  "Apply Style" — develops a photo in one of the user's Luma styles and
//  returns the edited image, fully routed through the existing edit
//  pipeline (ImageMatcher auto-match + Metal ColorMatchFilter).
//
//  In Shortcuts, photo-library photos are handed to the Photo parameter
//  as image files automatically, so both files and library photos work.
//

import AppIntents
import UIKit

struct ApplyStyleIntent: AppIntent, ProgressReportingIntent {
    static let title: LocalizedStringResource = "Apply Style"
    static let description = IntentDescription(
        "Develops a photo in one of your Luma styles and returns the edited image. Leave Style empty to auto-match the closest style, just like in the app.",
        categoryName: "Editing",
        resultValueName: "Styled Photo"
    )

    // supportedContentTypes [.image] (which covers JPEG/PNG/HEIC/…) plus a
    // request-value dialog so a bare Siri/Spotlight invocation ("Edit with
    // Luma") prompts with the system photo picker instead of dead-ending.
    @Parameter(
        title: "Photo",
        description: "The photo to develop — a photo from your library or an image file.",
        supportedContentTypes: [.image],
        requestValueDialog: "Which photo do you want to develop?"
    )
    var photo: IntentFile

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

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let pipeline = EditPipelineProvider.make()
        progress.totalUnitCount = 3

        // 1) Decode the input photo.
        guard let edit = UIImage(data: photo.data) else {
            throw EditPipelineError.invalidImage
        }
        progress.completedUnitCount = 1

        // 2) Resolve the style: explicit pick, or ranked auto-match.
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
        progress.completedUnitCount = 2

        // 3) Develop through the existing Metal pipeline.
        let resolvedIntensity = Float(intensity ?? LumaSettings.defaultIntensity)
        let developed = try pipeline.develop(edit: edit, style: styleImage, intensity: resolvedIntensity)
        progress.completedUnitCount = 3

        guard let jpeg = developed.jpegData(compressionQuality: 0.95) else {
            throw EditPipelineError.developFailed
        }
        let baseName = (photo.filename as NSString).deletingPathExtension
        let file = IntentFile(data: jpeg, filename: "\(baseName.isEmpty ? "Photo" : baseName) (Luma).jpg", type: .jpeg)
        return .result(value: file)
    }
}
