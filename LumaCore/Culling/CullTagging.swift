//
//  CullTagging.swift
//  Luma
//
//  How a cull result reaches the Photos app.
//
//  The constraint that shapes all of this: PhotoKit gives a third-party app
//  exactly two ways to mark a photo — albums, and the Favourite flag. There
//  are no keywords, captions or tags to write. So albums are the mechanism,
//  and the design question is how to use them without turning someone's
//  library into a filing cabinet they did not ask for.
//
//  The answers here: two albums, not a growing pile of them; keepers first
//  in the album so the batch reads best-first; and the Favourite flag left
//  alone by default, because it is the user's own signal and not Luma's to
//  spend.
//

import Foundation

struct CullTagOptions: Equatable, Codable {

    /// Collect the picks in an album.
    var tagKeepers = true
    /// Collect the rest in a second album, for a review pass.
    var tagRejects = true
    /// Also mark the picks as Favourites.
    ///
    /// Off by default, and deliberately so. Favourites is a signal the
    /// person maintains themselves; a culling tool that fills it with every
    /// burst it processed has taken something over rather than helped.
    var favouriteKeepers = false
    /// Give this session its own pair of albums instead of adding to the
    /// running ones.
    ///
    /// Off by default: one album per cull would be tidy for a week and
    /// unusable by the end of a month.
    var separateAlbumPerSession = false

    static let keeperAlbum = "Luma Keepers"
    static let rejectAlbum = "Luma Culled"

    /// Album names for a run. The date goes *after* the stable prefix so
    /// sessions sort together in Photos rather than scattering through an
    /// alphabetical list.
    func albumNames(for date: Date = Date()) -> (keepers: String, rejects: String) {
        guard separateAlbumPerSession else {
            return (Self.keeperAlbum, Self.rejectAlbum)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let stamp = formatter.string(from: date)
        return ("\(Self.keeperAlbum) \(stamp)", "\(Self.rejectAlbum) \(stamp)")
    }

    /// What the button is about to do, in a sentence — so nobody has to
    /// press it to find out.
    var summary: String {
        var parts: [String] = []
        if tagKeepers { parts.append(String(localized: "picks go to an album")) }
        if favouriteKeepers { parts.append(String(localized: "picks are favourited")) }
        if tagRejects { parts.append(String(localized: "the rest go to a review album")) }
        guard !parts.isEmpty else {
            return String(localized: "Nothing will be changed in your library.")
        }
        return parts.joined(separator: String(localized: ", ")) + String(localized: ". Nothing is deleted.")
    }

    var changesAnything: Bool { tagKeepers || tagRejects || favouriteKeepers }

    // MARK: - Persistence

    private static let key = "LumaCullTagOptions"

    static func load(from defaults: UserDefaults = .standard) -> CullTagOptions {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(CullTagOptions.self, from: data) else {
            return CullTagOptions()
        }
        return decoded
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// What a tagging pass actually did, so the result can be described rather
/// than assumed.
struct CullTagResult: Equatable {
    var keepersTagged = 0
    var rejectsTagged = 0
    var keepersFavourited = 0
    var keeperAlbum: String?
    var rejectAlbum: String?
    var failure: String?

    var didAnything: Bool {
        keepersTagged > 0 || rejectsTagged > 0 || keepersFavourited > 0
    }

    var message: String {
        if let failure { return failure }
        guard didAnything else {
            return String(localized: "Nothing was changed in your library.")
        }
        var lines: [String] = []
        if keepersTagged > 0, let keeperAlbum {
            lines.append(String(localized: "\(keepersTagged) picks are in “\(keeperAlbum)”, best first."))
        }
        if keepersFavourited > 0 {
            lines.append(String(localized: "\(keepersFavourited) were also favourited."))
        }
        if rejectsTagged > 0, let rejectAlbum {
            lines.append(String(localized: "\(rejectsTagged) others are in “\(rejectAlbum)” to look through."))
        }
        lines.append(String(localized: "Nothing was deleted."))
        return lines.joined(separator: " ")
    }
}
