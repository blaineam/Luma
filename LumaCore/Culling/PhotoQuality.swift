//
//  PhotoQuality.swift
//  Luma
//
//  What makes one frame of a burst the keeper.
//
//  Culling is not a taste judgement and this does not pretend to make one.
//  It measures the things that are actually measurable — is it sharp, are
//  the faces good, is the exposure salvageable — and leaves everything else
//  to the person. The score exists to put the likely keeper first, not to
//  be right about which photo is better.
//

import Foundation
import CoreGraphics

struct PhotoQuality: Equatable {

    /// Normalized 0…1. Laplacian variance of the luminance: a sharp photo
    /// has strong second derivatives, a soft one does not.
    var sharpness: Float
    /// Vision's face capture quality — eyes open, in focus, a usable
    /// expression — for the best face in the frame. Nil when there is no
    /// face, which is not the same as a bad one.
    var faceQuality: Float?
    /// How much of the frame is crushed to black or blown to white, 0…1.
    var clipping: Float
    /// Spread of the tonal range, 0…1. A flat, foggy frame scores low.
    var contrast: Float
    /// How many faces Vision found.
    var faceCount: Int

    /// One number for ordering a group.
    ///
    /// Sharpness dominates because it is the one fault that cannot be
    /// fixed later — exposure and contrast are sliders away, and Luma has
    /// those sliders. When there are faces, their quality carries as much
    /// weight as sharpness: a technically sharp photo of someone blinking
    /// is not the keeper.
    var score: Float {
        let exposure = (1 - clipping) * 0.7 + contrast * 0.3
        guard let faceQuality else {
            return sharpness * 0.7 + exposure * 0.3
        }
        return sharpness * 0.4 + faceQuality * 0.4 + exposure * 0.2
    }

    /// A short reason, for showing next to the pick rather than a bare number.
    var summary: String {
        if let faceQuality, faceQuality < 0.35 {
            return String(localized: "Faces look poor")
        }
        if sharpness < 0.3 {
            return String(localized: "Soft")
        }
        if clipping > 0.25 {
            return String(localized: "Heavily clipped")
        }
        if let faceQuality, faceQuality > 0.6, sharpness > 0.5 {
            return String(localized: "Sharp, good faces")
        }
        if sharpness > 0.6 {
            return String(localized: "Sharp")
        }
        return String(localized: "Usable")
    }
}

/// One photo considered for culling.
struct CullCandidate: Identifiable, Equatable {
    /// Photo library local identifier.
    let id: String
    var quality: PhotoQuality
    /// Set by the grouping pass; candidates sharing a group are near
    /// duplicates of each other.
    var groupIndex: Int = 0
    /// The pick for its group — overridable, because this is a suggestion.
    var isKeeper: Bool = false
}

/// A set of near-duplicate frames and the one Luma would keep.
struct CullGroup: Identifiable, Equatable {
    let id: Int
    var candidates: [CullCandidate]

    var keeper: CullCandidate? { candidates.first { $0.isKeeper } }
    var rejects: [CullCandidate] { candidates.filter { !$0.isKeeper } }
    /// A group of one is not a decision — nothing to cull.
    var isDecision: Bool { candidates.count > 1 }
}
