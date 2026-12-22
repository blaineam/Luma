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

// MARK: - Configuration

/// The value is the first build number that is NOT paid up-front, i.e. the first freemium
/// build. Everyone whose original purchase is a lower build keeps every feature forever. MUST be set to the
/// first freemium build at release (the paid build shipping today is 64); a wrong value either gives the paid
/// features away or locks out people who paid.
let LumaFreemiumFirstBuild = 65

/// macOS reports the marketing version of the original purchase, not a build. nil means Mac buyers are NOT
/// grandfathered (the package fails closed). MUST be set to the first freemium marketing version (the paid
/// version today is 2.0.4, so for example "2.1.0") before the freemium build ships, or Mac buyers lose features.
let LumaFreemiumFirstMacVersion: String? = "2.1.0"

/// When Luma stopped costing money to download: the start of the free price in App Store Connect. Anyone whose
/// original purchase is earlier paid and keeps everything. TestFlight cannot see that purchase, so there the age
/// of the app's own data stands in for it (see `SuiteGrandfather.testerHadAppBefore`).
let LumaFreeSince = Date(timeIntervalSince1970: 1_797_552_000) // 2026-12-18 00:00 UTC, provisional

/// Luma still costs money to download, so every App Store buyer paid and keeps everything. Set to false only in
/// the release that ships with the free price, together with the real `LumaFreeSince`.
let LumaStillPaid = true

enum LumaSuiteConfig {
    /// The app's real bundle id (matches the private registry entry).
    static let bundleID = "com.blainemiller.Luma"
    /// The app's own one-time unlock (to be created in App Store Connect).
    static let lifetimeProductID = "com.blainemiller.Luma.lifetime"
    /// Luma's own standalone plans, in the same subscription group as the Suite plans.
    static let ownSubscriptionIDs = ["com.blainemiller.Luma.pro.monthly", "com.blainemiller.Luma.pro.yearly"]
    /// Shared keychain group (without the team prefix, which is read at runtime).
    static let keychainGroup = "com.blainemiller.suite.entitlement"
    static let keychainService = "suite"
    static let cloudContainer = "iCloud.com.blainemiller.suite"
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

        // One rule for every app (MillerSuite): sandbox purchases count only in a build installed with a sandbox receipt
        // (TestFlight, App Review), so a Suite bought in another app's TestFlight build unlocks this one too.
        let environments = SuiteEnvironment.forThisBuild
        let verifier = SuiteVerifier(trust: trust, allowedBundleIDs: catalog.sellingBundleIDs.union([LumaSuiteConfig.bundleID]),
                                     acceptedEnvironments: environments)

        let keychain = KeychainEntitlementStore(accessGroup: Self.keychainAccessGroup(), service: LumaSuiteConfig.keychainService)
        // CKContainer traps when the container is not provisioned for the running build: never in tests or screenshots.
        let stores: [SuiteEntitlementStore] = (ScreenshotMode.isActive || LumaGate.debugForcesPro)
            ? [keychain]
            : [keychain, CloudKitEntitlementStore(containerID: LumaSuiteConfig.cloudContainer)]

        access = SuiteAccess(verifier: verifier, stores: stores,
                             own: StoreKitSuiteSource(bundleID: LumaSuiteConfig.bundleID), catalog: catalog)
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

    // MARK: Keychain group

    /// The shared keychain group needs the team prefix. It is read from the app's own default group by writing one
    /// probe item, so no build setting has to be threaded through.
    private static func keychainAccessGroup() -> String? {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "LumaSuitePrefixProbe",
            kSecAttrAccount as String: "probe",
        ]
        var query = base
        query[kSecReturnAttributes as String] = true
        var out: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound {
            var add = base
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            add[kSecReturnAttributes as String] = true
            status = SecItemAdd(add as CFDictionary, &out)
        }
        guard status == errSecSuccess, let attrs = out as? [String: Any],
              let group = attrs[kSecAttrAccessGroup as String] as? String,
              let team = group.split(separator: ".").first, !team.isEmpty else { return nil }
        return "\(team).\(LumaSuiteConfig.keychainGroup)"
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
