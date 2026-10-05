//
//  CullFiler.swift
//  Luma
//
//  Files a cull result where Photos can show it: the picks in one album
//  (best-first), optionally favourited, and the rest in a second album for a
//  review pass. Nothing is ever deleted — the library interface below has no
//  way to delete, on purpose.
//
//  Split out of `CullingModel` so the filing order, the options and the
//  failure reporting can be tested against a fake library.
//

import Foundation

/// The two things culling is allowed to do to a photo library.
protocol CullFilingLibrary {
    /// Marks photos as Favourites; completes with how many were changed.
    func favourite(ids: [String], completion: @escaping (Int) -> Void)
    /// Adds photos to a named album (created if needed), preserving order.
    func addPhotos(ids: [String], toAlbum name: String, completion: @escaping (Bool) -> Void)
}

extension PhotoLibraryManager: CullFilingLibrary {}

enum CullFiler {

    /// Files `keepers` (best-first) and `rejects` according to `options`,
    /// and reports what was actually done.
    static func file(keepers: [String],
                     rejects: [String],
                     options: CullTagOptions,
                     names: (keepers: String, rejects: String),
                     library: CullFilingLibrary,
                     completion: @escaping (CullTagResult) -> Void) {
        var result = CullTagResult()
        guard options.changesAnything, !keepers.isEmpty || !rejects.isEmpty else {
            return completion(result)
        }

        func finish() {
            completion(result)
        }

        func tagRejects() {
            guard options.tagRejects, !rejects.isEmpty else { return finish() }
            library.addPhotos(ids: rejects, toAlbum: names.rejects) { added in
                if added {
                    result.rejectsTagged = rejects.count
                    result.rejectAlbum = names.rejects
                } else {
                    result.failure = String(localized: "Luma couldn't create the album for the photos it didn't pick.")
                }
                finish()
            }
        }

        func favouriteKeepers() {
            guard options.favouriteKeepers, !keepers.isEmpty else { return tagRejects() }
            library.favourite(ids: keepers) { count in
                result.keepersFavourited = count
                tagRejects()
            }
        }

        guard options.tagKeepers, !keepers.isEmpty else {
            favouriteKeepers()
            return
        }
        library.addPhotos(ids: keepers, toAlbum: names.keepers) { added in
            if added {
                result.keepersTagged = keepers.count
                result.keeperAlbum = names.keepers
            } else {
                result.failure = String(localized: "Luma couldn't create the album for its picks.")
            }
            favouriteKeepers()
        }
    }
}
