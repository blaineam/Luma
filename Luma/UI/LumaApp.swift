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
        // Track app launch for rating prompt
        AppStoreRatingManager.shared.incrementLaunchCount()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
