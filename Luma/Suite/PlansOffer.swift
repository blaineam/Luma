//
//  PlansOffer.swift
//  Luma
//
//  Shows Luma's plans on its own, rarely, to someone who keeps saving edits and has bought nothing. The rule is
//  the shared one (MillerSuite, SuiteOffer.swift): the first saved edit earns the first offer, three offers in all,
//  weeks apart, and a quiet week around a review request. The only moments it may appear are when the saved
//  message is closed or the board is empty again, never over a photo being edited.
//

import Foundation
import MillerSuite

@MainActor
enum PlansOffer {
    static let center = makeCenter()

    private static func makeCenter() -> SuiteOfferCenter {
        let center = SuiteOfferCenter(
            policy: SuiteOfferPolicy(appID: LumaSuiteConfig.bundleID, rules: .utility),
            productIDs: [LumaSuiteConfig.lifetimeProductID] + LumaSuiteConfig.ownSubscriptionIDs,
            ownership: {
                await LumaSuite.shared.refresh()
                if LumaSuite.shared.isPro { return .paid }
                if await LumaOwnEntitlement.earlierPurchase() == .unknown { return .unknown }
                return await .check(alreadyPaid: false)
            })
        center.isEnabled = !UITestMode.isActive && !ScreenshotMode.isActive
        return center
    }

    /// An edit reached the Photos library: it counts for the plans offer and for the review request, which keep
    /// out of each other's way.
    static func editSaved() {
        guard center.isEnabled else { return }
        center.finishedSomething()
        AppStoreRatingManager.shared.incrementSignificantActionCount()
        if center.mayAskForReview { AppStoreRatingManager.shared.requestReviewIfAppropriate() }
    }
}
