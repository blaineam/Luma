//
//  StyleLibrary.swift
//  Luma
//
//  Reading the saved styles as the pickers want them.
//
//  Lives in the shared core (and reads the shared App Group container) so
//  the Photos editing extension can offer Match a Style with exactly the
//  same library, names and ordering the app shows.
//

import SwiftUI
import UIKit

enum StyleLibrary {

    /// Every saved style, with its display title, sorted by name.
    ///
    /// `maxWidth` bounds the decode: the editor's grid and the solver both
    /// work from small copies, and loading a library of full-size styles in
    /// an extension is a quick way to get jettisoned.
    static func pickerItems(maxWidth: CGFloat = 512,
                            folderName: String = LumaStorage.styleFolder) -> [StylePickerItem] {
        let images = ImageManager.loadImagesFromDisk(folderName: folderName, maxWidth: maxWidth)
        guard !images.isEmpty else { return [] }
        let metadata = ImageManager.styleMetadata(folderName: folderName)
        let sortedIds = images.keys.sorted()

        return images.map { id, image in
            // "Style n" numbering matches the App Intents entities, so a
            // style referred to by name in a Shortcut is the same one here.
            let fallback = String(localized: "Style \((sortedIds.firstIndex(of: id) ?? 0) + 1)")
            return StylePickerItem(id: id, image: image, score: -1, title: metadata[id]?.title ?? fallback)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

/// Observable wrapper the editor binds to, so the style grid fills in when
/// the disk read finishes instead of blocking the screen on it.
@MainActor
final class StyleLibraryStore: ObservableObject {
    @Published private(set) var items: [StylePickerItem] = []
    @Published private(set) var hasLoaded = false

    private var loader: Task<Void, Never>?

    func load(maxWidth: CGFloat = 512) {
        guard loader == nil else { return }
        loader = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                StyleLibrary.pickerItems(maxWidth: maxWidth)
            }.value
            guard !Task.isCancelled else { return }
            self?.items = loaded
            self?.hasLoaded = true
        }
    }

    deinit { loader?.cancel() }
}
