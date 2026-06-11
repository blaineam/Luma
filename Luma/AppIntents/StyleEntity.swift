//
//  StyleEntity.swift
//  Luma
//
//  App Intents entity representing one of the user's saved Luma styles
//  (the reference photos stored in the "refs" folder). Indexed in
//  Spotlight via IndexedEntity so styles are findable system-wide.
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
    /// Stable, human-readable name ("Style 1", "Style 2", … in sorted-id order).
    var name: String
    /// Small JPEG thumbnail for display in Shortcuts / Spotlight.
    var thumbnailData: Data?

    var displayRepresentation: DisplayRepresentation {
        if let data = thumbnailData {
            return DisplayRepresentation(
                title: "\(name)",
                subtitle: "Luma style",
                image: .init(data: data)
            )
        }
        return DisplayRepresentation(title: "\(name)", subtitle: "Luma style")
    }

    /// Builds entities for all styles currently saved on disk.
    static func allStyles(pipeline: StyleEditPipelineProtocol = EditPipelineProvider.make()) -> [StyleEntity] {
        let images = pipeline.loadStyles(maxWidth: 128)
        return images.keys.sorted().enumerated().map { index, id in
            StyleEntity(
                id: id,
                name: "Style \(index + 1)",
                thumbnailData: images[id]?.jpegData(compressionQuality: 0.7)
            )
        }
    }
}

struct StyleEntityQuery: EntityQuery, EnumerableEntityQuery {
    func allEntities() async throws -> [StyleEntity] {
        StyleEntity.allStyles()
    }

    func entities(for identifiers: [String]) async throws -> [StyleEntity] {
        StyleEntity.allStyles().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [StyleEntity] {
        StyleEntity.allStyles()
    }
}

/// Donates the current style list to the Spotlight index. Called on launch
/// and whenever the user updates their styles.
enum StyleIndexer {
    static func reindex() {
        Task.detached(priority: .background) {
            let styles = StyleEntity.allStyles()
            try? await CSSearchableIndex.default().deleteAppEntities(ofType: StyleEntity.self)
            guard !styles.isEmpty else { return }
            try? await CSSearchableIndex.default().indexAppEntities(styles)
        }
    }
}
