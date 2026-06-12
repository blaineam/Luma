//
//  ListStyleMatchesIntent.swift
//  Luma
//
//  "List Style Matches" — ranks ALL of the user's saved styles against an
//  input photo using ImageMatcher's similarity scoring and returns them
//  best-first as StyleEntity values (score shown in the subtitle), ready
//  to chain into Apply Style.
//

import AppIntents
import UIKit

struct ListStyleMatchesIntent: AppIntent {
    static let title: LocalizedStringResource = "List Style Matches"
    static let description = IntentDescription(
        "Ranks your saved Luma styles against a photo, best match first. Each returned style shows its similarity score and can be passed straight to Apply Style.",
        categoryName: "Editing",
        resultValueName: "Matched Styles"
    )

    // Same Siri-friendly photo parameter as Apply Style: [.image] covers all
    // image types and the dialog drives the system photo picker when the
    // intent is invoked without a photo.
    @Parameter(
        title: "Photo",
        description: "The photo to rank your styles against — a photo from your library or an image file.",
        supportedContentTypes: [.image],
        requestValueDialog: "Which photo should I rank your styles against?"
    )
    var photo: IntentFile

    @Parameter(
        title: "Limit",
        description: "Return at most this many styles. Leave empty for all of them."
    )
    var limit: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Rank styles for \(\.$photo)") {
            \.$limit
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[StyleEntity]> {
        let pipeline = EditPipelineProvider.make()

        // Normalized decode (downsampled + orientation baked in) — full-res
        // photo-library originals must never be fully decoded in an intent
        // context (memory). See IntentImageNormalizer.
        guard let edit = IntentImageNormalizer.normalizedImage(from: photo.data) else {
            throw EditPipelineError.invalidImage
        }

        let ranked = try pipeline.rankedMatches(for: edit)
        // Reuse the canonical entities (titles, thumbnails, keywords) and
        // order them by the ranking, attaching each similarity score.
        let entitiesById = Dictionary(
            StyleEntity.allStyles(pipeline: pipeline).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var matches: [StyleEntity] = ranked.compactMap { match in
            guard var entity = entitiesById[match.id] else { return nil }
            entity.matchScore = match.score
            return entity
        }
        if let limit, limit > 0 {
            matches = Array(matches.prefix(limit))
        }
        return .result(value: matches)
    }
}
