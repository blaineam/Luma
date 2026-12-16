//
//  RecipeInbox.swift
//  Luma
//
//  Where a recipe from outside waits for a photo.
//
//  `luma://apply-recipe` and the "Edit Recipe in Luma" shortcut both end
//  here: the recipe is parked, the board picks the card it belongs on, and
//  that card takes it into its editor. Two steps rather than one because
//  the URL arrives at the app and the editor belongs to a card — and the
//  card the recipe is meant for may not have been picked yet. A recipe
//  that arrives at an empty board waits for the first developed photo.
//

import Foundation
import Combine

@MainActor
final class RecipeInbox: ObservableObject {

    static let shared = RecipeInbox()

    init() {}

    /// A recipe waiting for the board to choose its card.
    @Published private(set) var pending: RecipeImport.Incoming?

    /// A recipe assigned to a card and not yet taken into its editor.
    @Published private(set) var delivery: (card: UUID, incoming: RecipeImport.Incoming)?

    /// Why the last URL was refused, for an alert. Cleared by the view.
    @Published var failure: String?

    /// Reads an apply-recipe URL. True when it was one — a bad recipe is
    /// still this inbox's to answer, and sets `failure` for the alert.
    @discardableResult
    func receive(_ url: URL) -> Bool {
        do {
            guard let incoming = try RecipeImport.incoming(from: url) else { return false }
            // Miller Suite gate: a recipe from a URL (Ari, a Shortcut) is recipe import. Answered, not applied.
            guard LumaGate.shared.isPro else {
                LumaDiagnostics.log("recipe refused: recipe import is locked", category: "recipe")
                failure = LumaGate.lockedMessage(for: .recipeImport)
                return true
            }
            LumaDiagnostics.log("recipe arrived: \(incoming.title), \(incoming.recipe.base.changedSliderCount) sliders, intensity \(Int(incoming.intensity))",
                                category: "recipe")
            stage(incoming)
        } catch {
            LumaDiagnostics.log("recipe refused: \(error.localizedDescription)", category: "recipe")
            failure = error.localizedDescription
        }
        return true
    }

    /// Parks a recipe for the board. A newer arrival replaces an older one
    /// still waiting: the caller changed their mind, and two looks cannot
    /// both land on one photo.
    ///
    /// A recipe asked to be kept is kept now, not when a card takes it: the
    /// preset is the caller's, whichever photo it ends up on.
    func stage(_ incoming: RecipeImport.Incoming) {
        if let presetName = incoming.presetName {
            var travelling = incoming.recipe
            travelling.geometry = LumaGeometry()
            if PresetStore.save(name: presetName, recipe: travelling) != nil {
                LumaDiagnostics.log("kept as preset \(presetName)", category: "recipe")
            }
        }
        delivery = nil
        pending = incoming
    }

    /// The board has chosen the card.
    func assign(to card: UUID) {
        guard let pending else { return }
        self.pending = nil
        delivery = (card, pending)
    }

    /// Takes the recipe, once, into the card's editor.
    func take(for card: UUID) -> RecipeImport.Incoming? {
        guard let delivery, delivery.card == card else { return nil }
        self.delivery = nil
        return delivery.incoming
    }

    /// Drops whatever is waiting.
    func clear() {
        pending = nil
        delivery = nil
    }
}
