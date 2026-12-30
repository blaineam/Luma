//
//  PaywallContent.swift
//  Luma
//
//  What Luma's paywall shows. Buying stays in the app's own store.
//

import SwiftUI
import MillerSuite

extension SuiteShowcaseStyle {
    static let luma = SuiteShowcaseStyle(always: .dark, SuiteTheme(background: ["#0A1216", "#10262E"], surface: "#17303A", surfaceStroke: "#374D56", accent: ["#0A7C92", "#1F63B8"],
                                  textPrimary: "#ffffff", textSecondary: "#A6C4CB", titleDesign: .rounded))
}

extension SuiteShowcaseContent {
    /// - Parameters:
    ///   - thanks: takes the place of the "free for everyone" line, for example for someone who bought the app before it went free.
    ///   - freePick: only for an app that gives one pack away, and only until it is used.
    @MainActor static func luma(thanks: String? = nil, freePick: FreePick? = nil) -> SuiteShowcaseContent {
        func picture(_ name: String, from: CGFloat = 520) -> AnyViewBox { AnyViewBox(PaywallPicture(narrow: "Paywall-\(name)", wide: "Paywall-\(name)-wide", from: from)) }
        return SuiteShowcaseContent(
            appName: "Luma",
            headline: String(localized: "Every look,\nevery photo"),
            subheadline: String(localized: "Unlimited edits, with masks, retouching and presets of your own."),
            hero: picture("hero"),
            sections: [
                .card(.init(title: String(localized: "Edit as many as you like"),
                            detail: String(localized: "Free covers 10 photos a month."),
                            artHeight: 206, art: picture("edit-as-many-as-you-like"))),
                .card(.init(title: String(localized: "Change only what you choose"),
                            detail: String(localized: "Mask the sky, the subject or a range of color."),
                            artHeight: 216, art: picture("change-only-what-you-choose"))),
                .pair(.init(title: String(localized: "Fix the small things"), detail: String(localized: "Take out dust and blemishes."), artHeight: 168, art: picture("fix-the-small-things", from: 300)),
                      .init(title: String(localized: "Straighten the lens"), detail: String(localized: "Correct distortion and color fringing."), artHeight: 168, art: picture("straighten-the-lens", from: 300))),
                .card(.init(title: String(localized: "Keep the best of the shoot"),
                            detail: String(localized: "Luma finds the sharpest frame in every set."),
                            artHeight: 196, art: picture("keep-the-best-of-the-shoot"))),
                .card(.init(title: String(localized: "Save your own looks"),
                            detail: String(localized: "Presets, and recipes from Shortcuts."),
                            artHeight: 190, art: picture("save-your-own-looks"))),
            ],
            featured: ["com.blainemiller.Luma.pro.monthly", "com.blainemiller.Luma.pro.yearly", "com.blainemiller.Luma.lifetime"],
            preselected: "com.blainemiller.Luma.pro.yearly",
            bundlesTitle: String(localized: "Or unlock every app I make"),
            bundles: [
                .init(tier: .suite, title: String(localized: "Miller Suite"), detail: String(localized: "Luma and every utility."),
                      art: AnyViewBox(PaywallBundles.wall(.suite, own: "com.blainemiller.Luma", colors: [Color(red: 0.247, green: 0.420, blue: 1.000), Color(red: 0.059, green: 0.639, blue: 0.780)]))),
                .init(tier: .ultimate, title: String(localized: "Ultimate"), detail: String(localized: "Every app and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.ultimate, own: "com.blainemiller.Luma", colors: [Color(red: 0.247, green: 0.420, blue: 1.000), Color(red: 0.627, green: 0.169, blue: 0.878)]))),
            ],
            freeNote: thanks ?? String(localized: "Free for everyone: match a look you love on 10 photos a month."),
            freePick: freePick,
            termsURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            privacyURL: URL(string: "https://wemiller.com/privacy/")!)
    }
}
