//
//  PhotoQuality.swift
//  Luma
//
//  What makes one frame the keeper.
//
//  This tries to judge a photo the way a person judging photos does: is the
//  subject sharp *where it matters*, is the moment any good, is it composed,
//  is the exposure right. It is still measurement rather than taste, and the
//  pick is always a suggestion — but "sharpest frame" is not what anyone
//  means by the best one.
//
//  The important structural idea is that factors are **optional and
//  reweighted**. The previous version scored `sharpness * 0.7 + exposure *
//  0.3` whenever Vision found no face, which is every photo of a dog, a bird,
//  a landscape or a plate of food — so for most of the world the answer was
//  "whichever frame has the most edge contrast anywhere in it", and a photo
//  with a crisp background behind a blurred pet won. Now each factor is
//  contributed only when it could actually be measured, and the weights are
//  renormalized over what is present. A pet photo is judged on the things
//  that apply to a pet photo.
//

import Foundation
import CoreGraphics

struct PhotoQuality: Equatable {

    // MARK: - Focus

    /// Laplacian variance over the whole frame, normalized 0…1.
    var sharpness: Float
    /// The same measure taken *inside the subject* — nil when nothing
    /// subject-like was found. This is the one that answers "is the dog
    /// sharp", which is rarely the same question as "is the photo sharp".
    var subjectSharpness: Float?
    /// Sharpness in the eye region. Nil when no such region was found.
    ///
    /// Weighted highest of the focus measures because it is what a person
    /// looks at first and the fault nothing downstream can repair.
    var eyeSharpness: Float?
    /// Whether `eyeSharpness` is really the eyes — a detected face, or
    /// animal eye joints Vision was confident about — or a guessed head
    /// region. A guess is still worth measuring, but it must not be
    /// presented as "Eyes": a dog photographed in profile with its eyes
    /// behind its fur was being told its eyes were tack sharp.
    var eyesAreReal: Bool = false
    /// How directional the blur is inside the subject, 0…1, where 1 is
    /// strongly one-directional. Camera shake and a moving subject smear
    /// along an axis; defocus does not, so this separates "missed focus"
    /// from "moved". Both are bad, but motion is the one that looks wrong
    /// rather than soft.
    var motionBlur: Float

    // MARK: - The moment

    /// Vision's face capture quality — eyes open, in focus, usable
    /// expression — for the best face. People only.
    var faceQuality: Float?
    /// Smiling and eyes open, from face landmarks. People only.
    var expression: Float?
    /// How close the subject is to facing the camera, 0…1. People only:
    /// Vision gives head pose for faces and nothing equivalent for animals.
    var gaze: Float?

    // MARK: - The frame

    /// Placement, size and whether the subject runs off the edge. 0…1.
    var composition: Float
    /// Fraction of the frame the subject occupies, 0…1.
    var subjectCoverage: Float
    /// How much is crushed to black or blown to white, 0…1.
    var clipping: Float
    /// Spread of the tonal range, 0…1.
    var contrast: Float

    // MARK: - What was found

    var faceCount: Int
    var animalCount: Int
    /// True when a subject region was located at all — by segmentation,
    /// animal detection or a face.
    var hasSubject: Bool

    init(sharpness: Float,
         subjectSharpness: Float? = nil,
         eyeSharpness: Float? = nil,
         eyesAreReal: Bool = false,
         motionBlur: Float = 0,
         faceQuality: Float? = nil,
         expression: Float? = nil,
         gaze: Float? = nil,
         composition: Float = 0.5,
         subjectCoverage: Float = 0,
         clipping: Float,
         contrast: Float,
         faceCount: Int = 0,
         animalCount: Int = 0,
         hasSubject: Bool = false) {
        self.sharpness = sharpness
        self.subjectSharpness = subjectSharpness
        self.eyeSharpness = eyeSharpness
        self.eyesAreReal = eyesAreReal
        self.motionBlur = motionBlur
        self.faceQuality = faceQuality
        self.expression = expression
        self.gaze = gaze
        self.composition = composition
        self.subjectCoverage = subjectCoverage
        self.clipping = clipping
        self.contrast = contrast
        self.faceCount = faceCount
        self.animalCount = animalCount
        self.hasSubject = hasSubject
    }

    /// One factor of the judgement: what it measured, and how much it counts.
    struct Factor: Equatable {
        var name: String
        var value: Float
        var weight: Float
    }

    /// Everything that could actually be measured about this photo.
    ///
    /// Weights are relative, not absolute — `score` renormalizes over
    /// whichever factors are present, so a photo with no face is not quietly
    /// judged on a different scale from one with a face. That silent rescale
    /// is exactly what made every non-human photo a sharpness contest.
    var factors: [Factor] {
        var result: [Factor] = []

        // Focus, most specific first. When a subject was found the whole
        // frame's sharpness stops counting for much: a sharp background is
        // not a point in a photo's favour when the subject is soft.
        if let eyeSharpness {
            // Named for what was actually measured, and trusted accordingly.
            result.append(Factor(name: eyesAreReal
                                 ? String(localized: "Eyes")
                                 : String(localized: "Head"),
                                 value: eyeSharpness,
                                 weight: eyesAreReal ? 3.0 : 1.5))
        }
        if let subjectSharpness {
            result.append(Factor(name: String(localized: "Subject focus"), value: subjectSharpness, weight: 2.5))
            result.append(Factor(name: String(localized: "Overall focus"), value: sharpness, weight: 0.5))
        } else {
            // No subject: the frame itself is the subject, so its sharpness
            // is the whole focus judgement.
            result.append(Factor(name: String(localized: "Focus"), value: sharpness, weight: 2.5))
        }
        result.append(Factor(name: String(localized: "No motion blur"), value: 1 - motionBlur, weight: 1.5))

        // The moment.
        if let faceQuality {
            result.append(Factor(name: String(localized: "Face capture"), value: faceQuality, weight: 2.5))
        }
        if let expression {
            result.append(Factor(name: String(localized: "Expression"), value: expression, weight: 1.5))
        }
        if let gaze {
            result.append(Factor(name: String(localized: "Looking at camera"), value: gaze, weight: 1.0))
        }

        // The frame.
        result.append(Factor(name: String(localized: "Composition"), value: composition, weight: 1.0))
        result.append(Factor(name: String(localized: "Exposure"), value: exposure, weight: 1.0))
        return result
    }

    /// Clipping and contrast as one number. Weighted low on purpose: Luma
    /// has sliders for both, and a fault you can fix afterwards should not
    /// outvote one you cannot.
    var exposure: Float {
        (1 - clipping) * 0.7 + contrast * 0.3
    }

    /// One number for ordering a group: the weighted mean of whatever could
    /// be measured.
    var score: Float {
        let present = factors
        let total = present.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return 0 }
        return present.reduce(0) { $0 + $1.value * $1.weight } / total
    }

    /// The factor doing the most to hold this photo back — what a person
    /// would say if you asked why it is not the pick.
    var weakestFactor: Factor? {
        factors.filter { $0.weight >= 1 }.min { ($0.value, -$0.weight) < ($1.value, -$1.weight) }
    }

    /// A short reason, for showing next to the pick rather than a bare number.
    var summary: String {
        if let eyeSharpness, eyesAreReal, eyeSharpness < 0.3 {
            return String(localized: "Eyes soft")
        }
        if motionBlur > 0.55 {
            return String(localized: "Motion blur")
        }
        if let subjectSharpness, subjectSharpness < 0.3 {
            return String(localized: "Subject soft")
        }
        if let faceQuality, faceQuality < 0.35 {
            return String(localized: "Faces look poor")
        }
        if let expression, expression < 0.3 {
            return String(localized: "Eyes closed")
        }
        if sharpness < 0.3 && subjectSharpness == nil {
            return String(localized: "Soft")
        }
        if clipping > 0.25 {
            return String(localized: "Heavily clipped")
        }
        if let eyeSharpness, eyesAreReal, eyeSharpness > 0.6 {
            return String(localized: "Sharp eyes")
        }
        if let subjectSharpness, subjectSharpness > 0.6 {
            return String(localized: "Subject sharp")
        }
        if let faceQuality, faceQuality > 0.6, sharpness > 0.5 {
            return String(localized: "Sharp, good faces")
        }
        if sharpness > 0.6 {
            return String(localized: "Sharp")
        }
        return String(localized: "Usable")
    }

    /// What Luma thinks it is looking at — shown so the judgement is
    /// legible rather than a number out of nowhere.
    var subjectDescription: String {
        if faceCount > 1 { return String(localized: "\(faceCount) people") }
        if faceCount == 1 { return String(localized: "Portrait") }
        if animalCount > 1 { return String(localized: "\(animalCount) animals") }
        if animalCount == 1 { return String(localized: "Animal") }
        if hasSubject { return String(localized: "Subject") }
        return String(localized: "Scene")
    }
}

/// One photo considered for culling.
struct CullCandidate: Identifiable, Equatable {
    /// Photo library local identifier.
    let id: String
    var quality: PhotoQuality
    /// When it was taken. Grouping uses this: appearance alone chains a
    /// whole day into one blob, because consecutive scenes often look alike.
    var captureDate: Date?
    /// Set by the grouping pass; candidates sharing a group are near
    /// duplicates of each other.
    var groupIndex: Int = 0
    /// The pick for its group — overridable, because this is a suggestion.
    var isKeeper: Bool = false
    /// True once a person has chosen the keeper themselves, so a re-analysis
    /// does not quietly overrule them.
    var isManualPick: Bool = false
}

/// A set of near-duplicate frames and the one Luma would keep.
struct CullGroup: Identifiable, Equatable {
    let id: Int
    var candidates: [CullCandidate]

    var keeper: CullCandidate? { candidates.first { $0.isKeeper } }
    var rejects: [CullCandidate] { candidates.filter { !$0.isKeeper } }
    /// A group of one is not a decision — nothing to cull.
    var isDecision: Bool { candidates.count > 1 }

    /// Ordered best first, which is the order the keepers album is written in.
    var ranked: [CullCandidate] {
        candidates.sorted { $0.quality.score > $1.quality.score }
    }

    /// How clear-cut the pick was. A group whose top two are within a
    /// whisker of each other is one worth looking at yourself.
    var margin: Float {
        let scores = candidates.map(\.quality.score).sorted(by: >)
        guard scores.count > 1 else { return 1 }
        return scores[0] - scores[1]
    }

    var isCloseCall: Bool { isDecision && margin < 0.04 }

    /// One candidate's factors, rescaled against the rest of the group.
    ///
    /// Absolute scores are useless for the job this screen does. A decent
    /// photo scores 0.9+ on nearly everything — the sharpness curve
    /// saturates, exposure is usually fine — so a set of nine frames all
    /// showed bars in the high nineties and the reader learned nothing about
    /// which to keep. The question is never "is this a good photo", it is
    /// "which of these is the best one", so each factor is stretched across
    /// the range the group actually spans: 0 is the weakest frame here, 1 is
    /// the strongest.
    ///
    /// Where the group genuinely does not vary — every frame equally sharp —
    /// the factor is reported as tied rather than stretched into a
    /// difference that is not there.
    func comparativeFactors(for candidate: CullCandidate) -> [(factor: PhotoQuality.Factor, relative: Float?)] {
        let mine = candidate.quality.factors
        guard candidates.count > 1 else { return mine.map { ($0, nil) } }

        return mine.map { factor in
            let peers = candidates.compactMap { other in
                other.quality.factors.first { $0.name == factor.name }?.value
            }
            guard let low = peers.min(), let high = peers.max() else { return (factor, nil) }
            // A spread this small is noise in the measurement, not a
            // difference anyone could see.
            guard high - low > 0.02 else { return (factor, nil) }
            return (factor, (factor.value - low) / (high - low))
        }
    }

    /// When the group was taken, for labelling it.
    var date: Date? {
        candidates.compactMap(\.captureDate).min()
    }
}
