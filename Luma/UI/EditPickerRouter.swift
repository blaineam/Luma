//
//  EditPickerRouter.swift
//  Luma
//
//  Lets App Intents land the app in "pick a photo to edit" mode: the Siri
//  fallback for Apply Style (no Photos access, or an empty library) opens
//  Luma and asks ContentView to present the edits picker, optionally
//  carrying the style chosen in the intent so the picked photos develop
//  with it instead of auto-matching.
//
//  Main-thread only: written from intent foreground-continuations (which run
//  on the main actor) and read by SwiftUI.
//

import Foundation
import Combine

final class EditPickerRouter: ObservableObject {
    static let shared = EditPickerRouter()

    /// Style id chosen in the intent (nil = auto-match), consumed per batch.
    @Published private(set) var pendingStyleID: String?
    /// Flipped true when an intent asks the app to open the edits picker.
    @Published var editPickerRequested = false

    func requestEditPicker(styleID: String?) {
        pendingStyleID = styleID
        editPickerRequested = true
    }

    /// Returns (and clears) the pending style for the next picked batch.
    func consumePendingStyle() -> String? {
        defer { pendingStyleID = nil }
        return pendingStyleID
    }
}
