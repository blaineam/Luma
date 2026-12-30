//
//  LumaSuite.swift
//  Luma
//
//  The Miller Suite freemium layer. One answer to "is this person entitled to
//  Luma's power features?", published to `LumaGate` (which the shared editor
//  views and the Photos extension read).
//
//  Entitled means ANY of:
//    - bought Luma before it went freemium (grandfathered, forever),
//    - owns Luma's own one-time unlock,
//    - holds a Miller Suite / Ultimate subscription that covers Luma.
//
//  Approved gate list (nothing else is ever gated: style matching, the core
//  adjustments, the Photos extension basics and Live Photo / video editing
//  stay free): see `LumaFeature`.
//

import Foundation
import SwiftUI
import StoreKit
import Security
import CryptoKit
import MillerSuite
import os

// MARK: - Configuration

/// The first release that is free to download. Everyone whose original purchase is an earlier build or version paid
/// for Luma and keeps every feature forever, including people who paid for 2.1.0: its download still had a price.
/// Both numbers MUST name the release that goes out together with the free price. Order on release day: price to
/// free first, then release this version, so nobody can pay for a version that counts as free.
let LumaFreemiumFirstBuild = 66

/// The same release as a marketing version, which is what a purchase made on a Mac records.
let LumaFreemiumFirstMacVersion: String? = "2.1.1"

/// Purchases before this moment also count, whatever version they record. TestFlight cannot see a purchase, so
/// there the age of the app's own data is compared with it (see `SuiteGrandfather.testerHadAppBefore`).
let LumaFreeSince = Date(timeIntervalSince1970: 1_797_552_000) // 2026-12-18 00:00 UTC, before the first paywall reached the App Store

/// Set to true if this version has to go out while the download still has a price: then every App Store buyer
/// is unlocked, whatever their version.
let LumaStillPaid = false

enum LumaSuiteConfig {
    /// The app's real bundle id (matches the private registry entry).
    static let bundleID = "com.blainemiller.Luma"
    /// The app's own one-time unlock (to be created in App Store Connect).
    static let lifetimeProductID = "com.blainemiller.Luma.lifetime"
    /// Luma's own standalone plans, in the same subscription group as the Suite plans.
    static let ownSubscriptionIDs = ["com.blainemiller.Luma.pro.monthly", "com.blainemiller.Luma.pro.yearly"]
    static let manageSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!
    static let privacyURL = URL(string: "https://wemiller.com/privacy/")!
}

// MARK: - Luma's own entitlement

/// What Luma contributes to the Suite check: grandfathering or its own lifetime unlock.
struct LumaOwnEntitlement: SuiteAppEntitlement {
    var appID: String { LumaSuiteConfig.bundleID }
    var ownProductIDs: [String] { [LumaSuiteConfig.lifetimeProductID] + LumaSuiteConfig.ownSubscriptionIDs }

    /// Whether this person bought Luma before it went freemium. `.unknown` when the record cannot be read.
    static func earlierPurchase() async -> SuiteGrandfather.Answer {
        await SuiteGrandfather.answer(cutoff: .init(firstFreeBuild: LumaFreemiumFirstBuild,
                                                    firstFreeMacVersion: LumaFreemiumFirstMacVersion,
                                                    freeSince: LumaFreeSince, stillPaid: LumaStillPaid))
    }

    func hasOwnEntitlement() async -> Bool {
        if await Self.earlierPurchase() == .yes { return true }
        for await result in Transaction.currentEntitlements {
            guard case .verified(let tx) = result,
                  tx.productID == LumaSuiteConfig.lifetimeProductID || LumaSuiteConfig.ownSubscriptionIDs.contains(tx.productID),
                  tx.revocationDate == nil else { continue }
            return true
        }
        return false
    }
}

/// Refuses every chain. Used when the bundled Apple root is missing, so nothing is ever trusted by accident.
private struct LumaDenyAllTrust: SuiteTrust {
    func leafKey(chain: [Data], at date: Date) throws -> P256.Signing.PublicKey { throw SuiteError.untrustedChain }
}

// MARK: - The model

@MainActor
final class LumaSuite: ObservableObject {
    static let shared = LumaSuite()

    /// True when every gated feature is available. Mirrors `LumaGate.shared.isPro`.
    @Published private(set) var isPro: Bool

    private let access: SuiteAccess
    private var refreshTask: Task<Void, Never>?
    private var updatesTask: Task<Void, Never>?
    private(set) var hasRefreshed = false

    private init() {
        isPro = LumaGate.shared.isPro

        let trust: SuiteTrust
        if let url = Bundle.main.url(forResource: "AppleRootCA-G3", withExtension: "cer"),
           let der = try? Data(contentsOf: url) {
            trust = AppleChainTrust(rootCertificateDER: der)
        } else {
            trust = LumaDenyAllTrust()
        }

        let catalog: SuiteCatalog
        if let url = Bundle.main.url(forResource: "MillerSuiteRegistry", withExtension: "json"),
           let data = try? Data(contentsOf: url), let loaded = try? SuiteCatalog(registryJSON: data) {
            catalog = loaded
        } else {
            catalog = SuiteCatalog()   // private registry absent: the Suite covers nothing, own unlock still works
        }

        // MillerSuite picks the environments and the shared stores, the same way in every app: TestFlight and App
        // Review purchases count there, an App Store install takes real ones only.
        let verifier = SuiteVerifier.forThisBuild(trust: trust, allowedBundleIDs: catalog.sellingBundleIDs.union([LumaSuiteConfig.bundleID]))

        // Tests and screenshot runs stay off iCloud.
        let stores = SuiteSharing.stores(cloud: !(ScreenshotMode.isActive || LumaGate.debugForcesPro))
        #if DEBUG
        for problem in SuiteSharing.configurationProblems() {
            Logger(subsystem: LumaSuiteConfig.bundleID, category: "suite").warning("\(problem, privacy: .public)")
        }
        #endif

        access = SuiteAccess(verifier: verifier, stores: stores,
                             own: StoreKitSuiteSource(bundleID: LumaSuiteConfig.bundleID), catalog: catalog)
    }

    // MARK: Paywall

    /// What the paywall must not sell: the app's own unlock to anyone who already has it, and the bundles to members.
    func paywallOwnership() async -> PaywallOwnership {
        await refresh()
        let membership = await access.current
        let covered = await access.covers(bundleID: LumaSuiteConfig.bundleID)
        return await PaywallOwnership.read(earlierBuyer: await LumaOwnEntitlement.earlierPurchase() == .yes,
                                           membership: membership, covered: covered)
    }

    // MARK: Refresh

    /// Call at launch. Also starts the StoreKit update listener (once) and installs the paywall into the gate.
    func start() {
        if LumaGate.shared.editQuota == nil {
            LumaGate.shared.editQuota = SuiteMonthlyQuota(key: "luma.edits", limit: LumaGate.freeEditsPerMonth)
        }
        LumaGate.shared.makePaywall = { AnyView(LumaPaywallSheet()) }
        if updatesTask == nil {
            updatesTask = Task { [weak self] in
                for await update in Transaction.updates {
                    if case .verified(let tx) = update { await tx.finish() }
                    await self?.refresh()
                }
            }
        }
        Task { await refresh() }
    }

    /// Re-reads every source. Concurrent callers share one pass.
    func refresh() async {
        if let refreshTask { await refreshTask.value; return }
        let task = Task { await self.performRefresh() }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    private func performRefresh() async {
        if LumaGate.debugForcesPro { setPro(true); return }
        _ = await access.refresh()
        var pro = await access.isUnlocked(for: LumaOwnEntitlement())
        if !pro && isPro, await LumaOwnEntitlement.earlierPurchase() == .unknown {
            // Could not read or verify the purchase record (offline, App Store unreachable): keep what we knew
            // rather than locking out someone who paid.
            pro = true
        }
        setPro(pro)
    }

    private func setPro(_ value: Bool) {
        hasRefreshed = true
        LumaGate.shared.apply(isPro: value)
        if isPro != LumaGate.shared.isPro { isPro = LumaGate.shared.isPro }
    }

    // MARK: Gate for non-UI starts

    /// For App Intents and URL starts: waits for the first real answer, then throws when locked.
    func requireForIntent(_ feature: LumaFeature) async throws {
        if !hasRefreshed { await refresh() }
        guard LumaGate.shared.isPro else { throw LumaSuiteLockedError(feature: feature) }
    }

    /// For App Intents that save an edited photo. Intents carry file data, not a library id, so the photo is
    /// identified by a hash of its bytes. Throws when the person is capped and the photo is new this month;
    /// nothing is counted here (call `recordEditFromIntent` after the save succeeds).
    func requireEditForIntent(photoData: Data) async throws -> String {
        if !hasRefreshed { await refresh() }
        let id = Self.photoID(forData: photoData)
        guard LumaGate.shared.canEdit(photoID: id) else { throw LumaSuiteLockedError(feature: .unlimitedEdits) }
        return id
    }

    func recordEditFromIntent(photoID: String) {
        LumaGate.shared.recordEdit(photoID: photoID)
    }

    nonisolated static func photoID(forData data: Data) -> String {
        "data:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

}

/// Thrown by a locked App Intent. The text is localized and tells the person where the options are.
struct LumaSuiteLockedError: Error, CustomLocalizedStringResourceConvertible {
    let feature: LumaFeature

    var localizedStringResource: LocalizedStringResource {
        "\(LumaGate.lockedMessage(for: feature))"
    }
}

extension SuiteMonthlyQuota: LumaEditQuota {}
