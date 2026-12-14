//
//  LumaGate.swift
//  Luma
//
//  The seam between Luma's power features and the Miller Suite freemium layer.
//
//  This file compiles into the app AND the Photos editing extension, so it
//  imports nothing from the Suite package. The app's `LumaSuite` decides who
//  is entitled (grandfathered buyer, Luma's own unlock, Miller Suite) and
//  publishes the answer here; the shared views only ask this gate. The answer
//  is mirrored into the shared App Group defaults, which is how the Photos
//  extension (it cannot read the Suite's keychain group or StoreKit
//  purchases) learns it.
//
//  Approved gate list, power features only. Style matching, the core
//  adjustments, the Photos extension basics and Live Photo / video editing are
//  never gated. See `LumaFeature`.
//

import SwiftUI

// MARK: - What is gated

/// The approved gate list. Adding a case here is a product decision.
enum LumaFeature: String, CaseIterable, Identifiable {
    case culling, masks, retouch, lensTools, presets, recipeImport, photoStudio, unlimitedEdits

    var id: String { rawValue }

    var title: String {
        switch self {
        case .culling:      return String(localized: "Culling and review")
        case .masks:        return String(localized: "Masks")
        case .retouch:      return String(localized: "Heal and retouch")
        case .lensTools:    return String(localized: "Lens tools")
        case .presets:      return String(localized: "Saved presets")
        case .recipeImport: return String(localized: "Recipe import")
        case .photoStudio:  return String(localized: "Hand-off to Ari")
        case .unlimitedEdits: return String(localized: "Unlimited edits")
        }
    }

    var symbol: String {
        switch self {
        case .culling:      return "square.stack.3d.down.right"
        case .masks:        return "theatermasks"
        case .retouch:      return "bandage"
        case .lensTools:    return "camera.aperture"
        case .presets:      return "square.stack"
        case .recipeImport: return "square.and.arrow.down.on.square"
        case .photoStudio:  return "wand.and.stars"
        case .unlimitedEdits: return "infinity"
        }
    }
}

// MARK: - Free edit allowance

/// The free tier's monthly allowance of distinct edited photos. The app's `SuiteMonthlyQuota` (Miller Suite package)
/// conforms; this file cannot import the package because it also compiles into the Photos extension.
protocol LumaEditQuota: AnyObject {
    var limit: Int { get }
    var used: Int { get }
    var remaining: Int { get }
    func allows(_ itemID: String) -> Bool
    @discardableResult func consume(_ itemID: String) -> Bool
}

/// Pure decision logic for the free edit allowance, so it can be tested without the singleton or StoreKit.
/// Entitled people (or a missing quota, as in the Photos extension) are never capped.
struct LumaEditMeter {
    let quota: LumaEditQuota?
    let isEntitled: Bool

    /// Whether this photo may be committed: entitled, already counted this month, or room left. Counts nothing.
    func allows(_ photoID: String) -> Bool {
        guard !isEntitled, let quota else { return true }
        return quota.allows(photoID)
    }

    /// Counts the photo. False only when the person is capped and the photo is new this month.
    @discardableResult
    func commit(_ photoID: String) -> Bool {
        guard !isEntitled, let quota else { return true }
        return quota.consume(photoID)
    }

    /// Free edits left this month, or nil when the person is entitled (nothing to show).
    var remaining: Int? {
        guard !isEntitled, let quota else { return nil }
        return quota.remaining
    }
}

/// Thrown when a save is refused because the free allowance is spent. The paywall is presented separately.
struct LumaEditLimitError: LocalizedError {
    var errorDescription: String? { LumaGate.editLimitMessage }
}

// MARK: - The gate

@MainActor
final class LumaGate: ObservableObject {
    static let shared = LumaGate()

    /// Shared with the Photos extension through the App Group.
    nonisolated static let lastKnownProKey = "LumaSuite.lastKnownPro"

    /// True when every gated feature is available.
    @Published private(set) var isPro: Bool
    /// Set by `require`; the app's paywall host presents it.
    @Published var paywallRequestedFor: LumaFeature?

    /// The app installs these. Both stay nil in the extension, which can show
    /// the lock but cannot sell anything.
    var makePaywall: (() -> AnyView)?

    /// Free photos a person may edit per calendar month before needing a plan.
    nonisolated static let freeEditsPerMonth = 10
    /// The app installs the quota (key "luma.edits"). Nil in the extension, whose basics are never capped.
    var editQuota: LumaEditQuota? { didSet { refreshEditsRemaining() } }
    /// Free edits left this month; nil when entitled or no quota. Drives the quiet counter in Settings.
    @Published private(set) var freeEditsRemaining: Int?

    var canPurchase: Bool { makePaywall != nil }

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: LumaStorage.appGroupIdentifier) ?? .standard
    }

    private init() {
        // Start from the last answer so an entitled person never sees a locked flash at launch.
        isPro = Self.defaults.bool(forKey: Self.lastKnownProKey) || Self.debugForcesPro
    }

    /// Called by the app's `LumaSuite` with the real answer.
    func apply(isPro value: Bool) {
        let effective = value || Self.debugForcesPro
        if isPro != effective { isPro = effective }
        Self.defaults.set(value, forKey: Self.lastKnownProKey)
        refreshEditsRemaining()
    }

    // MARK: Free edits

    private var meter: LumaEditMeter { LumaEditMeter(quota: editQuota, isEntitled: isPro) }

    private func refreshEditsRemaining() {
        let value = meter.remaining
        if freeEditsRemaining != value { freeEditsRemaining = value }
    }

    /// Non-UI check: may this photo be committed? Nothing is counted and no paywall is shown.
    func canEdit(photoID: String) -> Bool { meter.allows(photoID) }

    /// The one gate before a photo is committed to the library. Counts the photo (a photo already counted this
    /// month is free again). When capped and the photo is new, presents the paywall and returns false; the
    /// caller leaves the person's in-progress edit untouched.
    @discardableResult
    func requireEdit(photoID: String) -> Bool {
        let ok = meter.commit(photoID)
        refreshEditsRemaining()
        if !ok { paywallRequestedFor = .unlimitedEdits }
        return ok
    }

    /// Counts a photo after a successful non-UI save. Never presents the paywall.
    func recordEdit(photoID: String) {
        meter.commit(photoID)
        refreshEditsRemaining()
    }

    /// What a save or an intent reports when the free allowance is spent.
    nonisolated static var editLimitMessage: String {
        String(localized: "You've edited your \(freeEditsPerMonth) free photos this month. Subscribe to Miller Suite or unlock Luma to keep editing, or wait until next month. Open Luma and choose Settings, then Miller Suite, to see the options.")
    }

    /// True when the feature is available. Otherwise asks the host to show the paywall and returns false.
    @discardableResult
    func require(_ feature: LumaFeature) -> Bool {
        if isPro { return true }
        paywallRequestedFor = feature
        return false
    }

    /// For App Intents and other non-UI starts. The app's `LumaSuite` waits for its first real answer
    /// before this is asked; the extension never calls it.
    var isEntitledNow: Bool { isPro }

    /// What an intent or a URL reports when it is locked.
    nonisolated static func lockedMessage(for feature: LumaFeature) -> String {
        if feature == .unlimitedEdits { return editLimitMessage }
        return String(localized: "\(feature.title) needs Miller Suite or the Luma unlock. Open Luma and choose Settings, then Miller Suite, to see the options.")
    }

    #if DEBUG
    /// UI tests, unit tests and local runs: `LUMA_SUITE_FORCE_PRO=1` in the environment or
    /// `-LUMA_SUITE_FORCE_PRO` as an argument. Test hosts and UI-test launches are pro as well.
    /// Compiled out of release builds.
    nonisolated static var debugForcesPro: Bool {
        let info = ProcessInfo.processInfo
        if info.environment["LUMA_SUITE_FORCE_PRO"] == "1" { return true }
        if info.arguments.contains("-LUMA_SUITE_FORCE_PRO") { return true }
        if info.environment["XCTestConfigurationFilePath"] != nil { return true }
        return UITestMode.isActive
    }
    #else
    nonisolated static var debugForcesPro: Bool { false }
    #endif
}

// MARK: - Lock chip and panel

/// The small "Miller Suite" lock chip shown where a locked feature would be.
struct LumaLockChip: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.fill")
            Text(String(localized: "Miller Suite"))
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
        .foregroundStyle(Color.accentColor)
        .accessibilityElement(children: .combine)
    }
}

/// What a locked surface shows in place of the feature.
@MainActor
struct LumaLockedPanel: View {
    let feature: LumaFeature
    @ObservedObject private var gate = LumaGate.shared
    @State private var showingPaywall = false

    var body: some View {
        VStack(spacing: 10) {
            LumaLockChip()
            Image(systemName: feature.symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(String(localized: "\(feature.title) is included with Miller Suite"))
                .font(.headline)
                .multilineTextAlignment(.center)
            if gate.canPurchase {
                Text(String(localized: "Subscribe once for every Miller app, or unlock Luma on its own with a one-time purchase."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(String(localized: "See options")) { showingPaywall = true }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("lumaLockSeeOptions")
            } else {
                Text(String(localized: "Open Luma and choose Settings, then Miller Suite, to see the options."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("lumaLockedPanel-\(feature.rawValue)")
        .sheet(isPresented: $showingPaywall) { gate.makePaywall?() }
    }
}

/// A compact locked row, for one control inside an otherwise free screen.
@MainActor
struct LumaLockedRow: View {
    let feature: LumaFeature
    var title: String
    @ObservedObject private var gate = LumaGate.shared
    @State private var showingPaywall = false

    var body: some View {
        Button {
            if gate.canPurchase { showingPaywall = true }
        } label: {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                LumaLockChip()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Included with Miller Suite"))
        .accessibilityIdentifier("lumaLockedRow-\(title)")
        .sheet(isPresented: $showingPaywall) { gate.makePaywall?() }
    }
}

// MARK: - Modifiers

@MainActor
private struct LumaProGate: ViewModifier {
    let feature: LumaFeature
    @ObservedObject private var gate = LumaGate.shared

    func body(content: Content) -> some View {
        if gate.isPro {
            content
        } else {
            LumaLockedPanel(feature: feature)
        }
    }
}

@MainActor
private struct LumaPaywallHost: ViewModifier {
    @ObservedObject private var gate = LumaGate.shared

    func body(content: Content) -> some View {
        content.sheet(item: $gate.paywallRequestedFor) { _ in gate.makePaywall?() }
    }
}

extension View {
    /// Replaces this surface with the lock panel until the person is entitled. Existing buyers see no change.
    func requiresLumaPro(_ feature: LumaFeature) -> some View {
        modifier(LumaProGate(feature: feature))
    }

    /// Presents the paywall when `LumaGate.shared.require(_:)` fails. Apply once near the root of the app.
    func lumaSuitePaywallHost() -> some View {
        modifier(LumaPaywallHost())
    }
}
