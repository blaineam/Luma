//
//  LumaDesign.swift
//  Luma
//
//  The design language, written down.
//
//  Luma is a tool for looking at photographs, and the interface's job is to
//  get out of the way of that. Four rules, each with a reason, because a
//  rule without one gets broken the first time it is inconvenient:
//
//  1. **The photo is the subject.** Nothing floats over an image that does
//     not have to. Controls live in defined bands above and below it.
//
//  2. **Photo surfaces are a neutral dark.** Not fashion: a bright surround
//     makes an image read darker and flatter than it is, so you over-brighten
//     to compensate and the edit is wrong everywhere else. Every serious
//     editor surrounds the picture with neutral grey for the same reason.
//     Chrome-only screens follow the system appearance.
//
//  3. **One accent, earned.** Exactly one action on screen is the accented
//     one — the thing you most likely came here to do. Everything else is
//     monochrome or material. The old toolbar had blue, orange, green and
//     teal buttons side by side, which made "Save" and "Styles" look equally
//     important, which is to say neither did.
//
//  4. **One scale for everything.** Spacing, radii and control heights come
//     from these tables. Rows line up because they are built from the same
//     numbers, not because someone nudged a padding until it looked right.
//

import SwiftUI

enum LumaDesign {

    // MARK: - Spacing

    /// A 4-point scale. Anything between two steps is a step.
    enum Space {
        /// 4 — between a label and its own value.
        static let hairline: CGFloat = 4
        /// 8 — inside a control.
        static let tight: CGFloat = 8
        /// 12 — between related controls.
        static let snug: CGFloat = 12
        /// 16 — the standard gutter, and between unrelated controls.
        static let regular: CGFloat = 16
        /// 24 — between sections.
        static let loose: CGFloat = 24
        /// 32 — around an empty state.
        static let wide: CGFloat = 32
    }

    // MARK: - Shape

    enum Radius {
        /// 8 — chips, small tiles.
        static let small: CGFloat = 8
        /// 12 — controls, thumbnails.
        static let medium: CGFloat = 12
        /// 16 — cards.
        static let large: CGFloat = 16
    }

    /// Minimum tap target. Below this a control is a nuisance on a phone
    /// held in one hand, which is how a phone is held.
    static let minimumTarget: CGFloat = 44

    // MARK: - Surfaces

    /// The ground behind a photograph.
    ///
    /// A fixed neutral rather than a system colour: the point is that it does
    /// not change with appearance, because the reason for it — not biasing
    /// how you read the picture's exposure — does not change either.
    static let photoGround = Color(red: 0.11, green: 0.11, blue: 0.12)
    /// A panel sitting on the photo ground.
    static let panelOnPhotoGround = Color(red: 0.16, green: 0.16, blue: 0.17)
    /// Text on the photo ground.
    static let onPhotoGround = Color(white: 0.96)
    static let secondaryOnPhotoGround = Color(white: 0.64)

    // MARK: - Type

    enum Face {
        /// A screen's own name.
        static let title = Font.title3.weight(.semibold)
        /// A section within a screen.
        static let section = Font.subheadline.weight(.semibold)
        /// A control's label.
        static let control = Font.subheadline
        /// A value, always monospaced so it does not jitter while dragging.
        static let value = Font.subheadline.monospacedDigit()
        /// Supporting text.
        static let caption = Font.caption
    }
}

// MARK: - Shared controls

/// The one accented action on a screen.
struct StudioPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(LumaDesign.Face.control.weight(.semibold))
            .padding(.horizontal, LumaDesign.Space.regular)
            .frame(height: LumaDesign.minimumTarget)
            .frame(maxWidth: .infinity)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: LumaDesign.Radius.medium))
            .foregroundStyle(.white)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Everything that is not the primary action.
struct StudioSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(LumaDesign.Face.control)
            .padding(.horizontal, LumaDesign.Space.snug)
            .frame(height: LumaDesign.minimumTarget)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: LumaDesign.Radius.medium))
            .foregroundStyle(.primary)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    /// Puts a view on the neutral ground photographs are judged against.
    ///
    /// Deliberately only a background. Pairing it with
    /// `.environment(\.colorScheme, .dark)` seems right — dark ground, dark
    /// controls — but that modifier does not stay where it is put: applied
    /// to the preview it darkened the navigation bar, the slider panel and
    /// the section strip as well, turning the whole editor dark in light
    /// mode. Only the ground behind the photo should be fixed; the chrome
    /// follows the system, because that is what the person chose.
    func lumaPhotoGround() -> some View {
        background(LumaDesign.photoGround)
    }
}

/// A labelled step in the workflow, for the places that need to say where
/// you are rather than assume you remember.
struct StudioStageLabel: View {
    let symbol: String
    let title: String
    var detail: String?

    var body: some View {
        HStack(spacing: LumaDesign.Space.tight) {
            Image(systemName: symbol)
                .font(.footnote)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(LumaDesign.Face.section)
                if let detail {
                    Text(detail)
                        .font(LumaDesign.Face.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
