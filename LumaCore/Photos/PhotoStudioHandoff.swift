//
//  PhotoStudioHandoff.swift
//  Luma
//
//  Sending a photo to Ari Helper's Photo Studio.
//
//  The two apps do different jobs on purpose. Luma is a developing room: it
//  measures a photograph and adjusts it, and every edit is a parameter that
//  can be read back, changed and reversed. Nothing it does invents content —
//  even content-aware fill rebuilds a spot from the texture that is already
//  in the frame, which is what spotting a print has always meant.
//
//  Ari's Photo Studio is a generative editor. Removing a whole object and
//  having something plausible appear behind it is a different kind of
//  operation, and one Luma should not quietly start doing: a photograph that
//  has had content invented in it is no longer a record of what was there,
//  and the app should not blur that line on the user's behalf.
//
//  So the line is drawn between the apps rather than inside one of them, and
//  this is the door between. Luma writes the frame into a container both can
//  read and opens Ari on it; what happens after belongs to Ari.
//
//  **This needs the other half to exist.** Ari must handle
//  `ari://photo-studio?handoff=<id>` and carry the shared App Group. Until
//  it does, `isAvailable` is false and nothing about the door is shown —
//  offering a route to a place that cannot receive you is worse than not
//  offering it.
//

import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma",
                            category: "PhotoStudioHandoff")

enum PhotoStudioHandoff {

    /// The container both apps can reach.
    ///
    /// Neither app's existing group will do: Luma's is its own and Ari's
    /// belongs to Mi Speaks. A third one, named for the thing it carries,
    /// keeps either app's private storage out of the other's reach.
    static let sharedGroup = "group.com.blainemiller.photostudio"
    /// Ari's URL scheme. Luma must also list it in `LSApplicationQueriesSchemes`
    /// or `canOpenURL` answers false whatever is installed.
    static let scheme = "ari"

    /// Where handed-over frames live inside the shared container.
    private static let folder = "PhotoStudioHandoff"

    /// Luma's own scheme, so a finished picture can come back.
    ///
    /// One-way was the wrong call. "Saving to Photos is a complete outcome"
    /// is true only if the trip to the other app was the last thing you
    /// meant to do — and it usually is not. You went to Ari to remove
    /// something and then wanted to carry on grading, which means coming
    /// back to the edit you left rather than starting again from a new
    /// asset in the library.
    static let returnScheme = "luma"

    /// How long a handed-over frame is kept.
    ///
    /// The receiving app copies what it needs immediately, so this only has
    /// to outlive the app switch. Photographs are large and a folder of
    /// forgotten ones in a shared container is the user's disk, not ours.
    static let lifetime: TimeInterval = 60 * 60

    /// Whether the door leads anywhere: the container exists and Ari is here.
    ///
    /// The "can Ari be opened" half is passed in rather than asked directly.
    /// `UIApplication.shared` does not exist in an app extension, and this
    /// file compiles into the Photos extension along with the rest of
    /// LumaCore — so reaching for it here would stop the extension building
    /// to serve a feature the extension cannot use anyway.
    static func isAvailable(canOpen: (URL) -> Bool) -> Bool {
        // The UI tests never hand off, and must not look the shared
        // container up: on the Mac that is the real one.
        guard !UITestMode.isActive else { return false }
        guard container != nil else { return false }
        guard let probe = URL(string: "\(scheme)://") else { return false }
        return canOpen(probe)
    }

    private static var container: URL? {
        containerOverride ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: sharedGroup)
    }

    /// Test seam: a folder standing in for the shared App Group container,
    /// which an unsigned test host does not have. Never set by the app.
    static var containerOverride: URL?

    /// What Luma writes beside the image, so the other side knows what it has.
    struct Manifest: Codable {
        /// Where it came from, for the receiving app's own labelling.
        var sourceApp: String = "Luma Editor"
        /// The Photos asset, when the frame came from the library — so Ari
        /// can save back over the original rather than creating a duplicate.
        var assetIdentifier: String?
        /// What the user was trying to do, so Ari can open on the right tool.
        var intent: Intent
        /// The URL that brings the finished picture back here. Ari writes
        /// `<id>-result.heic` beside the original and opens this.
        var returnURL: String?
        var createdAt: Date = Date()

        enum Intent: String, Codable {
            /// Remove something, generatively.
            case removeObject
            /// Anything else; open the studio and let them choose.
            case open
        }
    }

    enum HandoffError: LocalizedError {
        case unavailable
        case cannotEncode
        case cannotWrite(String)

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return String(localized: "Ari Helper's Photo Studio isn't available on this device.")
            case .cannotEncode:
                return String(localized: "Luma couldn't prepare this photo to hand over.")
            case .cannotWrite(let reason):
                return reason
            }
        }
    }

    /// Writes a frame into the shared container and returns the URL that
    /// opens it in Ari.
    ///
    /// Returns the URL rather than opening it: the decision to leave the app
    /// belongs to the view that has the user's attention, not to this.
    @discardableResult
    static func prepare(_ image: UIImage,
                        assetIdentifier: String? = nil,
                        intent: Manifest.Intent = .removeObject) throws -> (url: URL, id: String) {
        guard let container else { throw HandoffError.unavailable }
        guard let data = image.heicData() ?? image.jpegData(compressionQuality: 0.95) else {
            throw HandoffError.cannotEncode
        }

        let directory = container.appendingPathComponent(folder, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            sweep(directory)

            let id = UUID().uuidString
            let manifest = Manifest(assetIdentifier: assetIdentifier,
                                    intent: intent,
                                    returnURL: "\(returnScheme)://photo-studio-return?handoff=\(id)")
            try data.write(to: directory.appendingPathComponent("\(id).heic"),
                           options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try Self.manifestEncoder.encode(manifest)
                .write(to: directory.appendingPathComponent("\(id).json"),
                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])

            guard var components = URLComponents(string: "\(scheme)://photo-studio") else {
                throw HandoffError.unavailable
            }
            components.queryItems = [URLQueryItem(name: "handoff", value: id)]
            guard let url = components.url else { throw HandoffError.unavailable }
            return (url, id)
        } catch let error as HandoffError {
            throw error
        } catch {
            throw HandoffError.cannotWrite(error.localizedDescription)
        }
    }

    /// Reads a picture Ari sent back, and clears the handover.
    ///
    /// Returns nil when there is no result — which is the ordinary case if
    /// someone went to Ari, changed their mind, and came back by hand.
    static func claimResult(_ id: String) -> UIImage? {
        guard isSafe(id), let container else { return nil }
        let directory = container.appendingPathComponent(folder, isDirectory: true)
        let resultURL = directory.appendingPathComponent("\(id)-result.heic")
        guard let data = try? Data(contentsOf: resultURL),
              let image = UIImage(data: data) else { return nil }

        try? FileManager.default.removeItem(at: resultURL)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).heic"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).json"))
        return image
    }

    /// A recipe another app left beside the pictures, for
    /// `luma://apply-recipe?handoff=<id>` — the route for a recipe too big
    /// to travel in a URL. Read once and removed.
    static func claimRecipe(_ id: String) -> Data? {
        guard isSafe(id), let container else { return nil }
        let url = container.appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("\(id).recipe.json")
        // Size first: any app in the group can leave this file, and it is
        // read whole into memory.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        defer { try? FileManager.default.removeItem(at: url) }
        guard size <= RecipeImport.maximumRecipeBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return data
    }

    /// The handoff id in a return URL, if it is one.
    static func returningHandoff(from url: URL) -> String? {
        guard url.scheme == returnScheme,
              (url.host() ?? "") == "photo-studio-return",
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "handoff" })?.value,
              isSafe(id) else { return nil }
        return id
    }

    /// Only a plain identifier, never a path.
    ///
    /// The id arrives from a URL any app on the device can open, and both
    /// sides DELETE what they read — so an unchecked `../../…` would remove
    /// a file elsewhere in the shared container.
    private static func isSafe(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isHexDigit || $0 == "-" }
    }

    /// ISO 8601 dates, as the contract says.
    ///
    /// A plain JSONEncoder writes a Date as a bare number, Ari reads dates as
    /// ISO 8601 strings, and that one mismatched field failed the *whole*
    /// manifest — so the return URL never arrived and every save from Ari
    /// went to the Photos library instead of back here.
    static let manifestEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    /// Clears handed-over photos that have outlived `lifetime`, without
    /// sending anything. `prepare` only sweeps when another handoff starts, so
    /// a photo sent to Ari and abandoned would otherwise sit in the shared
    /// container — a full-resolution original, location data included — until
    /// the next handoff, which may be never. The app calls this at launch.
    static func sweepExpired() {
        guard !UITestMode.isActive, !LumaStorage.isHostingTests || containerOverride != nil,
              let container else { return }
        sweep(container.appendingPathComponent(folder, isDirectory: true))
    }

    /// Removes handovers old enough that nobody is coming back for them.
    private static func sweep(_ directory: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-lifetime)
        for entry in entries {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            guard let modified, modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: entry)
        }
    }
}

private extension UIImage {
    /// HEIC where the device supports it, so a large frame does not cost a
    /// JPEG's quality on the way across.
    func heicData() -> Data? {
        guard let cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, "public.heic" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImageDestinationLossyCompressionQuality: 0.95
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
