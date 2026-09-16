//
//  StudioSource.swift
//  Luma
//
//  The photo a card is developed from, once Ari has worked on it.
//

import UIKit
import Photos

/// Where a card's source comes from.
///
/// Normally that is the asset in the Photos library. After a round trip to
/// Ari's Photo Studio it is the picture Ari sent back — kept here at full
/// size, per card — and everything that reads a card's source has to agree
/// on that. The first version wrote the returned picture into the card's
/// thumbnail store only: the card's small image changed, while the editor,
/// the re-render and both save paths kept reading the library original, so
/// the removal vanished the moment anything was done with it.
enum StudioSource {
    private static let folder = "studio"

    static func store(_ image: UIImage, for card: UUID) {
        ImageManager.saveImagesToDisk([card.uuidString: image], folderName: folder)
    }

    static func load(for card: UUID) -> UIImage? {
        ImageManager.loadImagesFromDisk(folderName: folder, ids: [card.uuidString]).first?.value
    }

    static func forget(_ card: UUID) {
        _ = ImageManager.removeImageFromDisk(id: card.uuidString, folderName: folder)
    }

    static func forgetAll() {
        ImageManager.clearImagesOnDisk(folderName: folder)
    }

    /// The card's source at full size: Ari's picture if there is one, then
    /// the library original, then the working copy Luma keeps.
    static func source(for style: PhotoStyle, targetSize: CGSize? = nil) -> UIImage? {
        if let returned = load(for: style.id) {
            return returned
        }
        if let asset = PhotoLibraryManager.shared.asset(id: style.assetId ?? "") {
            return PhotoLibraryManager.shared.fetchOriginal(for: asset, targetSize: targetSize)
        }
        return ImageManager.loadImagesFromDisk(folderName: "edits", ids: [style.id.uuidString]).first?.value
            ?? style.edit
    }
}
