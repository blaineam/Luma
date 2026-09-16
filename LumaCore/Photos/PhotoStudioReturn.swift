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
    private init() {}

    /// The handoff currently out at Ari, and which card sent it.
    ///
    /// Only one can be in flight — you cannot be in two editors — so this is
    /// a single slot rather than a table.
    private var pending: (handoff: String, card: UUID)?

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
            // A return for something this launch did not send — Luma may
            // have been terminated in between. Clear the files rather than
            // leave them; there is no edit left to put them into.
            _ = PhotoStudioHandoff.claimResult(id)
            return false
        }
        guard let image = PhotoStudioHandoff.claimResult(id) else { return false }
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
