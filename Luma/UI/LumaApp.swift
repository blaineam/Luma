//
//  LumaApp.swift
//  Luma
//
//  Created by Blaine Miller on 1/24/25.
//

import SwiftUI
import StoreKit

@main
struct LumaApp: App {
    init() {
        // The style library moved into the shared App Group container so the
        // Photos editing extension can offer Match a Style. Run the move
        // before anything reads a style — it is idempotent and a no-op once
        // done, and only the app can do it (the extension has its own,
        // unrelated Documents directory).
        LumaStorage.migrateLegacyDocumentsIfNeeded()

        // Track app launch for rating prompt
        AppStoreRatingManager.shared.incrementLaunchCount()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // luma://photo-studio-return — Ari handing an edited picture
                // back. The receiving side existed and was tested; nothing
                // was listening for the URL, so Ari's Save opened Luma and
                // the picture stayed in the shared container.
                .onOpenURL { url in
                    let taken = PhotoStudioReturn.shared.receive(url)
                    LumaDiagnostics.log("opened \(url.host() ?? url.absoluteString) — picture \(taken ? "received" : "not received")",
                                        category: "studio")
                }
        }
    }
}
