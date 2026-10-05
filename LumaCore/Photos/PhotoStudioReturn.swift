//
//  PhotoStudioReturn.swift
//  Luma
//
//  Bringing a picture back from Ari's Photo Studio.
//
//  The first version of the handoff was one-way, on the reasoning that Ari
//  saving to Photos is a complete outcome. It is not, and the reason is
//  simple: you go to the other app to remove something and then want to
//  carry on grading. Ending up with a new asset in the library and the edit
//  you left still sitting in Luma is two pictures and no finished one.
//
//  What comes back is pixels, not a recipe. Luma's edits are parameters, so
//  the returned frame replaces the card's *source* and every adjustment
//  still applies on top — the grade survives the trip.
//

import Foundation
import UIKit
import Combine

@MainActor
final class PhotoStudioReturn: ObservableObject {

    static let shared = PhotoStudioReturn()
    private convenience init() { self.init(defaults: .standard) }

    /// Where the in-flight handoff is remembered. `.standard` in the app;
    /// tests pass their own suite.
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The handoff currently out at Ari, and which card sent it.
    ///
    /// Only one can be in flight — you cannot be in two editors — so this is
    /// a single slot rather than a table.
    ///
    /// Kept in defaults as well as memory: iOS may close Luma while you are
    /// in Ari — the studio is heavy, and Luma is in the background — and a
    /// return that arrives at a fresh launch has to know where it belongs.
    private(set) var pending: (handoff: String, card: UUID)? {
        get {
            guard let stored = defaults.dictionary(forKey: Self.pendingKey),
                  let handoff = stored["handoff"] as? String,
                  let card = (stored["card"] as? String).flatMap(UUID.init(uuidString:))
            else { return nil }
            return (handoff, card)
        }
        set {
            if let newValue {
                defaults.set(["handoff": newValue.handoff,
                                           "card": newValue.card.uuidString],
                                          forKey: Self.pendingKey)
            } else {
                defaults.removeObject(forKey: Self.pendingKey)
            }
        }
    }
    private static let pendingKey = "PhotoStudioReturn.pending"

    /// A picture that has come back and not yet been taken.
    @Published private(set) var returned: (card: UUID, image: UIImage)?

    func willHandOff(handoff: String, from card: UUID) {
        pending = (handoff, card)
    }

    /// Reads a return URL. True when it was one and a picture was waiting.
    @discardableResult
    func receive(_ url: URL) -> Bool {
        guard let id = PhotoStudioHandoff.returningHandoff(from: url) else { return false }
        guard let pending, pending.handoff == id else {
            LumaDiagnostics.log("return \(id) does not match the handoff in flight (\(pending?.handoff ?? "none"))",
                                category: "studio")
            // A return for something this launch did not send — Luma may
            // have been terminated in between. Clear the files rather than
            // leave them; there is no edit left to put them into.
            _ = PhotoStudioHandoff.claimResult(id)
            return false
        }
        guard let image = PhotoStudioHandoff.claimResult(id) else {
            LumaDiagnostics.log("return \(id) had no result file", category: "studio")
            return false
        }
        LumaDiagnostics.log("return \(id): \(Int(image.size.width * image.scale))x\(Int(image.size.height * image.scale))",
                            category: "studio")
        returned = (pending.card, image)
        self.pending = nil
        return true
    }

    /// Takes the picture, once.
    func take(for card: UUID) -> UIImage? {
        guard let returned, returned.card == card else { return nil }
        self.returned = nil
        return returned.image
    }
}
