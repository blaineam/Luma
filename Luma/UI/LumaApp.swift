//
//  LumaApp.swift
//  Luma
//
//  Created by Blaine Miller on 1/24/25.
//

import SwiftUI
import StoreKit
import MillerSuite

@main
struct LumaApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // UI tests: scratch store and defaults, seeded fixtures. Must run
        // before anything below reads the store.
        UITestFixtures.prepare()
        #endif
        // The style library moved into the shared App Group container so the
        // Photos editing extension can offer Match a Style. Run the move
        // before anything reads a style — it is idempotent and a no-op once
        // done, and only the app can do it (the extension has its own,
        // unrelated Documents directory).
        LumaStorage.migrateLegacyDocumentsIfNeeded()
        // A photo handed to Ari and never collected does not stay in the
        // shared container past its hour.
        PhotoStudioHandoff.sweepExpired()

        // Track app launch for rating prompt
        if !UITestMode.isActive {
            AppStoreRatingManager.shared.incrementLaunchCount()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .uiTestDefaults()
                // Miller Suite entitlement: first read, plus the StoreKit update listener and the paywall host.
                .task { LumaSuite.shared.start() }
                .lumaSuitePaywallHost()
                .suiteOffer(PlansOffer.center) { LumaPaywallSheet() }
                // Re-read the entitlement whenever the app comes forward (a purchase or subscription
                // change made elsewhere shows up here).
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active { Task { await LumaSuite.shared.refresh() } }
                }
                // luma://photo-studio-return — Ari handing an edited picture
                // back. The receiving side existed and was tested; nothing
                // was listening for the URL, so Ari's Save opened Luma and
                // the picture stayed in the shared container.
                // luma://apply-recipe?recipe=… — a look written outside,
                // by Ari or a Shortcut, landing on the current card's
                // sliders. See docs-recipe-intent.md.
                .onOpenURL { url in
                    if RecipeInbox.shared.receive(url) { return }
                    let taken = PhotoStudioReturn.shared.receive(url)
                    // Host only: the rest of a URL from another app can carry a recipe or an id.
                    LumaDiagnostics.log("opened \(url.host() ?? "unknown host") — picture \(taken ? "received" : "not received")",
                                        category: "studio")
                }
        }
    }
}

private extension View {
    /// The UI tests' scratch defaults suite for every `@AppStorage` below.
    /// A no-op outside UI-test mode, and absent from Release builds.
    @ViewBuilder
    func uiTestDefaults() -> some View {
        #if DEBUG
        if UITestMode.isActive {
            self.defaultAppStorage(LumaSettings.defaults)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
