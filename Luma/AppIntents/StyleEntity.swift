//
//  StyleEntity.swift
//  Luma
//
//  App Intents entity representing one of the user's saved Luma styles
//  (the reference photos stored in the "refs" folder). Indexed in
//  Spotlight via IndexedEntity so styles are findable system-wide.
//  Display names come from the style's descriptive title (user rename
//  beats Vision-generated; falls back to "Style n").
//

import AppIntents
import CoreSpotlight
import UIKit

struct StyleEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Luma Style",
        numericFormat: "\(placeholder: .int) Luma styles"
    )
    static let defaultQuery = StyleEntityQuery()

    /// The style id — the Photos local identifier the ref image was imported from.
    var id: String
    /// Human-readable name: the user-set or Vision-generated title,
    /// falling back to "Style 1", "Style 2", … in sorted-id order.
    var name: String
    /// Small JPEG thumbnail for display in Shortcuts / Spotlight.
    var thumbnailData: Data?
    /// Vision classification labels (Spotlight keywords).
    var keywords: [String] = []
    /// Similarity score (0–95) when this entity came from a ranked match.
    var matchScore: Float?

    var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource
        if let matchScore {
            subtitle = "\(Int(matchScore.rounded()))% match"
        } else {
            subtitle = "Luma style"
        }
        if let data = thumbnailData {
            return DisplayRepresentation(
                title: "\(name)",
                subtitle: subtitle,
                image: .init(data: data)
            )
        }
        return DisplayRepresentation(title: "\(name)", subtitle: subtitle)
    }

    /// Spotlight attributes: index the descriptive title and its labels
    /// as keywords so "sunset" finds the style system-wide.
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet(contentType: .image)
        attributes.displayName = name
        attributes.title = name
        var allKeywords = keywords
        allKeywords.append(contentsOf: name.components(separatedBy: " · "))
        attributes.keywords = Array(Set(allKeywords)).sorted()
        attributes.thumbnailData = thumbnailData
        return attributes
    }

    /// Builds entities for all styles currently saved on disk.
    static func allStyles(pipeline: StyleEditPipelineProtocol = EditPipelineProvider.make()) -> [StyleEntity] {
        let images = pipeline.loadStyles(maxWidth: 128)
        let metadata = pipeline.styleMetadata()
        return images.keys.sorted().enumerated().map { index, id in
            let meta = metadata[id]
            return StyleEntity(
                id: id,
                name: meta?.title ?? "Style \(index + 1)",
                thumbnailData: images[id]?.jpegData(compressionQuality: 0.7),
                keywords: meta?.labels ?? []
            )
        }
    }
}

struct StyleEntityQuery: EntityQuery, EnumerableEntityQuery, EntityStringQuery {
    func allEntities() async throws -> [StyleEntity] {
        StyleEntity.allStyles()
    }

    func entities(for identifiers: [String]) async throws -> [StyleEntity] {
        StyleEntity.allStyles().filter { identifiers.contains($0.id) }
    }

    /// Case-insensitive partial match on the style's title (and its
    /// classification labels), so "sunset" finds "Sunset · Beach · Warm tones".
    func entities(matching string: String) async throws -> [StyleEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        return StyleEntity.allStyles().filter { entity in
            entity.name.localizedCaseInsensitiveContains(needle) ||
            entity.keywords.contains { $0.localizedCaseInsensitiveContains(needle) }
        }
    }

    func suggestedEntities() async throws -> [StyleEntity] {
        StyleEntity.allStyles()
    }
}

/// The slice of CSSearchableIndex that style donation uses, expressed as a
/// protocol so unit tests can substitute an in-memory mock and never touch
/// the real on-device Spotlight index (same pattern as Enter Space's
/// SearchableIndexing).
protocol StyleSpotlightIndexing {
    func deleteStyleEntities() async throws
    func indexStyleEntities(_ entities: [StyleEntity]) async throws
}

extension CSSearchableIndex: StyleSpotlightIndexing {
    func deleteStyleEntities() async throws {
        try await deleteAppEntities(ofType: StyleEntity.self)
    }

    func indexStyleEntities(_ entities: [StyleEntity]) async throws {
        try await indexAppEntities(entities)
    }
}

/// Donates the current style list to the Spotlight index. Called on launch
/// and whenever the user updates their styles (add, rename, delete).
enum StyleIndexer {
    /// Testable core: full delete-then-donate refresh of the style list,
    /// so renames and deletions never leave stale entries behind.
    static func reindex(into index: any StyleSpotlightIndexing) async {
        let styles = StyleEntity.allStyles()
        try? await index.deleteStyleEntities()
        guard !styles.isEmpty else { return }
        try? await index.indexStyleEntities(styles)
    }

    /// Fire-and-forget entry point used by the app.
    static func reindex() {
        // The UI tests' styles are scratch fixtures; on the Mac, donating
        // them would put them in the owner's real Spotlight index.
        guard !UITestMode.isActive else { return }
        Task.detached(priority: .background) {
            await reindex(into: CSSearchableIndex.default())
        }
    }
}
