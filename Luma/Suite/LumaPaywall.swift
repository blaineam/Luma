//
//  LumaPaywall.swift
//  Luma
//
//  Luma's face of the Miller Suite: the themed paywall and the Settings page.
//  The lock chip, lock panel and gate modifiers live in `LumaGate.swift`
//  (shared with the Photos extension). Prices never appear here; StoreKit
//  supplies them.
//

import SwiftUI
import MillerSuite

// MARK: - Theme and content

enum LumaPaywall {
    /// Derived from Luma's look: the cool aperture-teal AccentColor (display-P3 0.30, 0.71, 0.78, hue about
    /// 188 degrees) over the neutral dark "photo ground" the editor uses. Every colour sits outside hue 32-68
    /// (no yellow, gold or amber).
    static let theme = SuiteTheme(
        background: ["#0C1012", "#16252A"],
        surface: "#1A2A2F",
        surfaceStroke: "#2C474F",
        accent: ["#4FC3D6", "#2E94AB"],
        textPrimary: "#F1F8F9",
        textSecondary: "#9DB8BE",
        onAccent: "#04171C",
        cornerRadius: 16,
        surfaceStyle: .glass,
        motion: .full,
        haptics: true,
        titleDesign: .rounded,
        bodyDesign: .standard)

    @MainActor
    static var content: SuitePaywallContent {
        SuitePaywallContent(
            appName: "Luma",
            headline: String(localized: "Luma, with every tool switched on"),
            covers: String(localized: "Included in Ultimate and Miller Suite"),
            features: [
                .init(title: LumaFeature.unlimitedEdits.title,
                      detail: String(localized: "Edit as many photos as you like. Free includes 10 photos a month."),
                      symbol: LumaFeature.unlimitedEdits.symbol),
                .init(title: LumaFeature.culling.title,
                      detail: String(localized: "Sort a whole shoot, find the sharpest frames and keep only the best."),
                      symbol: LumaFeature.culling.symbol),
                .init(title: LumaFeature.masks.title,
                      detail: String(localized: "Limit any adjustment to a gradient, a colour range or just the subject."),
                      symbol: LumaFeature.masks.symbol),
                .init(title: LumaFeature.retouch.title,
                      detail: String(localized: "Remove blemishes and dust, or rebuild a spot from the texture around it."),
                      symbol: LumaFeature.retouch.symbol),
                .init(title: LumaFeature.lensTools.title,
                      detail: String(localized: "Correct lens distortion, chromatic aberration and colour fringing."),
                      symbol: LumaFeature.lensTools.symbol),
                .init(title: String(localized: "Presets and recipes"),
                      detail: String(localized: "Keep your looks as presets and bring in recipes from Shortcuts and Ari."),
                      symbol: LumaFeature.presets.symbol),
                .init(title: LumaFeature.photoStudio.title,
                      detail: String(localized: "Send a photo to Ari Photo Studio to take something out, then bring it back."),
                      symbol: LumaFeature.photoStudio.symbol),
            ],
            hero: AnyViewBox(LumaPaywallHero()),
            termsURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"),
            privacyURL: LumaSuiteConfig.privacyURL)
    }
}

/// Luma's own artwork: an aperture on a cool glass disc with the power tools orbiting it.
struct LumaPaywallHero: View {
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                RadialGradient(colors: [Color(red: 0.31, green: 0.76, blue: 0.84).opacity(0.5), Color(red: 0.05, green: 0.1, blue: 0.12).opacity(0)],
                               center: .center, startRadius: 4, endRadius: size * 0.75)
                Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1).frame(width: size * 0.86, height: size * 0.86)
                let symbols = LumaFeature.allCases.map(\.symbol)
                ForEach(Array(symbols.enumerated()), id: \.offset) { index, symbol in
                    let angle = Double(index) / Double(symbols.count) * 2 * .pi - .pi / 2
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.09, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: size * 0.17, height: size * 0.17)
                        .background(Circle().fill(.white.opacity(0.12)))
                        .offset(x: cos(angle) * size * 0.43, y: sin(angle) * size * 0.43)
                }
                Image(systemName: "camera.aperture")
                    .font(.system(size: size * 0.3, weight: .light))
                    .foregroundStyle(.white)
                    .frame(width: size * 0.42, height: size * 0.42)
                    .background(Circle().fill(.white.opacity(0.1)))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Paywall sheet

/// The themed paywall as a sheet. Purchases refresh the entitlement and close it.
@MainActor
struct LumaPaywallSheet: View {
    @State private var model = SuitePaywallModel(bundleID: LumaSuiteConfig.bundleID, family: .utility,
                                                 lifetimeProductID: LumaSuiteConfig.lifetimeProductID,
                                                 ownSubscriptionIDs: LumaSuiteConfig.ownSubscriptionIDs, ownName: "Luma")
    @Environment(\.dismiss) private var dismiss

    init() {
        #if CAPTURE_STOREKIT
        // Capture rig only (never set in a shipping build): serves product prices from a local StoreKit test file.
        SuiteCaptureStoreKit.start(path: ProcessInfo.processInfo.environment["SUITE_STOREKIT"] ?? "")
        #endif
    }

    var body: some View {
        SuitePaywallView(model: model, content: LumaPaywall.content, theme: LumaPaywall.theme)
            .onAppear { PlansOffer.center.plansOpened() }
            .task {
                model.onPurchased = {
                    await LumaSuite.shared.refresh()
                    if LumaGate.shared.isPro { dismiss() }
                }
            }
    }
}

// MARK: - Settings row

/// Settings, "Miller Suite": the status when entitled, otherwise what it unlocks and how to get it.
@MainActor
struct LumaSuiteSettingsPage: View {
    @ObservedObject private var gate = LumaGate.shared
    @State private var showingPaywall = false
    private let content = LumaPaywall.content

    var body: some View {
        List {
            if gate.isPro {
                Section {
                    Label(String(localized: "You have Luma Pro"), systemImage: "checkmark.seal.fill")
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityIdentifier("lumaSuiteStatus")
                    Text(String(localized: "Every Luma feature is unlocked on this device."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Link(destination: LumaSuiteConfig.manageSubscriptionsURL) {
                        Label(String(localized: "Manage subscription"), systemImage: "creditcard")
                    }
                }
            } else {
                if let left = gate.freeEditsRemaining {
                    Section {
                        Label(String(localized: "\(left) of \(LumaGate.freeEditsPerMonth) free edits left this month"), systemImage: "infinity")
                            .font(.subheadline)
                            .accessibilityIdentifier("lumaFreeEditsLeft")
                        Text(String(localized: "Opening a photo is always free. A photo only counts when you save an edit, and editing it again this month costs nothing more."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    LumaPaywallHero().frame(height: 150)
                    Text(content.headline).font(.headline)
                    Text(content.covers).font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    ForEach(content.features) { feature in
                        Label(feature.title, systemImage: feature.symbol).font(.subheadline)
                    }
                }
                Section {
                    Button(String(localized: "See options")) { showingPaywall = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("lumaSuiteSeeOptions")
                }
            }
            Section {
                Text(SuiteCopy.supportNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(SuiteCopy.accessibilityID)
            }
        }
        .navigationTitle(Text(String(localized: "Miller Suite")))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingPaywall) { LumaPaywallSheet() }
        .task { await LumaSuite.shared.refresh() }
        .onAppear { PlansOffer.center.plansOpened() }
    }
}
