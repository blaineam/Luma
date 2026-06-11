//
//  LumaShortcuts.swift
//  Luma
//
//  App Shortcuts surfaced in Spotlight / Siri without user setup.
//

import AppIntents

struct LumaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ApplyStyleIntent(),
            phrases: [
                "Edit with \(.applicationName)",
                "Develop a photo with \(.applicationName)",
                "Apply a \(.applicationName) style",
            ],
            shortTitle: "Edit with Luma",
            systemImageName: "wand.and.stars"
        )
    }
}
