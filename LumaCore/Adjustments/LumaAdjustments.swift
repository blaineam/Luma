//
//  LumaAdjustments.swift
//  Luma
//
//  The parametric edit Luma produces instead of a baked LUT.
//
//  Every knob here is a value a person can see, understand and drag later —
//  which is the whole point: matching a style yields a *recipe*, not a
//  flattened pixel result. The Light/Color/Detail/Effects groups mirror the
//  Photos app's own adjustment vocabulary so the two read the same way; the
//  curve, colour mixer and split-toning groups are the "developer sliders"
//  Photomator-class editors expose on top of that.
//

import Foundation
import CoreGraphics

/// The eight hue bands the colour mixer works in — the same division
/// Lightroom/Photomator use, so the controls are familiar.
public enum HueBand: Int, CaseIterable, Codable, Sendable {
    case red, orange, yellow, green, aqua, blue, purple, magenta

    /// Centre hue in degrees.
    public var centerDegrees: Float {
        switch self {
        case .red:     return 0
        case .orange:  return 30
        case .yellow:  return 60
        case .green:   return 120
        case .aqua:    return 180
        case .blue:    return 240
        case .purple:  return 270
        case .magenta: return 300
        }
    }

    public var localizedName: String {
        switch self {
        case .red:     return String(localized: "Red")
        case .orange:  return String(localized: "Orange")
        case .yellow:  return String(localized: "Yellow")
        case .green:   return String(localized: "Green")
        case .aqua:    return String(localized: "Aqua")
        case .blue:    return String(localized: "Blue")
        case .purple:  return String(localized: "Purple")
        case .magenta: return String(localized: "Magenta")
        }
    }
}

/// Per-band hue/saturation/luminance offsets, all in −1…1.
public struct ColorMixerBand: Codable, Equatable, Sendable {
    public var hue: Float = 0
    public var saturation: Float = 0
    public var luminance: Float = 0

    public init(hue: Float = 0, saturation: Float = 0, luminance: Float = 0) {
        self.hue = hue
        self.saturation = saturation
        self.luminance = luminance
    }

    public var isIdentity: Bool { hue == 0 && saturation == 0 && luminance == 0 }
}

/// Eight-band hue/saturation/luminance mixer.
public struct ColorMixer: Codable, Equatable, Sendable {
    public var bands: [ColorMixerBand]

    public init(bands: [ColorMixerBand] = Array(repeating: ColorMixerBand(), count: HueBand.allCases.count)) {
        // Tolerate short/long arrays from older payloads.
        var normalized = bands
        let expected = HueBand.allCases.count
        if normalized.count < expected {
            normalized.append(contentsOf: Array(repeating: ColorMixerBand(), count: expected - normalized.count))
        } else if normalized.count > expected {
            normalized = Array(normalized.prefix(expected))
        }
        self.bands = normalized
    }

    public subscript(band: HueBand) -> ColorMixerBand {
        get { bands[band.rawValue] }
        set { bands[band.rawValue] = newValue }
    }

    public var isIdentity: Bool { bands.allSatisfy(\.isIdentity) }
}

/// Split toning: a hue pushed into the shadows and another into the highlights.
public struct SplitToning: Codable, Equatable, Sendable {
    /// 0…360
    public var shadowHue: Float = 0
    /// 0…1
    public var shadowStrength: Float = 0
    /// 0…360
    public var highlightHue: Float = 0
    /// 0…1
    public var highlightStrength: Float = 0
    /// −1…1 — moves the shadow/highlight split point.
    public var balance: Float = 0

    public init() {}

    public var isIdentity: Bool { shadowStrength == 0 && highlightStrength == 0 }
}

/// A five-point curve (values at input 0, ¼, ½, ¾, 1), evaluated with a
/// monotone cubic interpolant so dragging one point never introduces a
/// wobble elsewhere.
public struct ToneCurvePoints: Codable, Equatable, Sendable {
    public static let identityValues: [Float] = [0, 0.25, 0.5, 0.75, 1]

    public var values: [Float]

    public init(values: [Float] = ToneCurvePoints.identityValues) {
        var v = values
        if v.count != 5 { v = ToneCurvePoints.identityValues }
        self.values = v
    }

    public var isIdentity: Bool { values == ToneCurvePoints.identityValues }

    /// Monotone cubic (Fritsch–Carlson) evaluation at `x` in 0…1.
    public func value(at x: Float) -> Float {
        let xs: [Float] = [0, 0.25, 0.5, 0.75, 1]
        let ys = values
        let clampedX = min(max(x, 0), 1)
        if clampedX <= 0 { return ys[0] }
        if clampedX >= 1 { return ys[4] }

        // Secant slopes.
        var deltas = [Float](repeating: 0, count: 4)
        for i in 0..<4 { deltas[i] = (ys[i + 1] - ys[i]) / (xs[i + 1] - xs[i]) }

        // Tangents, then the Fritsch–Carlson monotonicity fix.
        var m = [Float](repeating: 0, count: 5)
        m[0] = deltas[0]
        m[4] = deltas[3]
        for i in 1..<4 {
            m[i] = (deltas[i - 1] * deltas[i] <= 0) ? 0 : (deltas[i - 1] + deltas[i]) / 2
        }
        for i in 0..<4 where deltas[i] == 0 {
            m[i] = 0
            m[i + 1] = 0
        }
        for i in 0..<4 where deltas[i] != 0 {
            let a = m[i] / deltas[i]
            let b = m[i + 1] / deltas[i]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                m[i] = t * a * deltas[i]
                m[i + 1] = t * b * deltas[i]
            }
        }

        let i = min(Int(clampedX * 4), 3)
        let h = xs[i + 1] - xs[i]
        let t = (clampedX - xs[i]) / h
        let t2 = t * t
        let t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1
        let h10 = t3 - 2 * t2 + t
        let h01 = -2 * t3 + 3 * t2
        let h11 = t3 - t2
        return h00 * ys[i] + h10 * h * m[i] + h01 * ys[i + 1] + h11 * h * m[i + 1]
    }

    /// Pulls the curve `amount` (0…1) of the way back toward the identity.
    public func scaled(by amount: Float) -> ToneCurvePoints {
        guard amount != 1 else { return self }
        let identity = ToneCurvePoints.identityValues
        return ToneCurvePoints(values: (0..<5).map { identity[$0] + (values[$0] - identity[$0]) * amount })
    }
}

/// Master plus per-channel curves.
public struct ToneCurves: Codable, Equatable, Sendable {
    public var master = ToneCurvePoints()
    public var red = ToneCurvePoints()
    public var green = ToneCurvePoints()
    public var blue = ToneCurvePoints()

    public init() {}

    public var isIdentity: Bool {
        master.isIdentity && red.isIdentity && green.isIdentity && blue.isIdentity
    }

    public func scaled(by amount: Float) -> ToneCurves {
        var copy = ToneCurves()
        copy.master = master.scaled(by: amount)
        copy.red = red.scaled(by: amount)
        copy.green = green.scaled(by: amount)
        copy.blue = blue.scaled(by: amount)
        return copy
    }
}

/// The full, re-editable recipe for one photo.
///
/// Scalar conventions: bipolar sliders are −1…1 with 0 meaning "untouched";
/// unipolar sliders (sharpness, definition, noise reduction, grain) are 0…1.
/// Keeping every knob in a normalized domain is what lets the style solver
/// optimize over them and lets the intensity slider scale the whole recipe
/// toward the identity in one line.
public struct LumaAdjustments: Codable, Equatable, Sendable {

    // MARK: Light

    /// ±1 maps to ±3 EV.
    public var exposure: Float = 0
    public var brilliance: Float = 0
    public var highlights: Float = 0
    public var shadows: Float = 0
    public var contrast: Float = 0
    public var brightness: Float = 0
    public var blackPoint: Float = 0
    public var whitePoint: Float = 0

    // MARK: Color

    public var saturation: Float = 0
    public var vibrance: Float = 0
    public var warmth: Float = 0
    public var tint: Float = 0

    // MARK: Detail

    public var sharpness: Float = 0
    public var definition: Float = 0
    public var noiseReduction: Float = 0

    /// Lateral chromatic aberration, −1…1. A lens focuses red and blue at
    /// slightly different magnifications, so high-contrast edges near the
    /// corners grow coloured fringes; this scales the two channels back
    /// against each other.
    public var chromaticAberration: Float = 0
    /// Desaturates what is left of a fringe, 0…1. Works on the colours
    /// fringing actually produces — violet and cyan — rather than on
    /// saturated colour generally, so a purple flower survives it.
    public var defringe: Float = 0

    // MARK: Effects

    public var vignette: Float = 0
    public var grain: Float = 0

    /// Converts to black and white *after* the colour mixer, so the mixer's
    /// per-band luminance becomes the channel mix — the same relationship a
    /// darkroom print has to the filters used to make it, and the same one
    /// Lightroom's B&W panel has to its HSL panel.
    public var blackAndWhite: Bool = false

    // MARK: Developer controls

    public var curves = ToneCurves()
    public var colorMixer = ColorMixer()
    public var splitToning = SplitToning()

    public init() {}

    public static let identity = LumaAdjustments()

    // Decoding tolerates missing keys so a recipe written by an earlier
    // build — which had no `blackAndWhite` — still reads.
    private enum CodingKeys: String, CodingKey {
        case exposure, brilliance, highlights, shadows, contrast, brightness
        case blackPoint, whitePoint, saturation, vibrance, warmth, tint
        case sharpness, definition, noiseReduction, vignette, grain, blackAndWhite
        case chromaticAberration, defringe
        case curves, colorMixer, splitToning
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys) throws -> Float {
            try container.decodeIfPresent(Float.self, forKey: key) ?? 0
        }
        exposure = try value(.exposure)
        brilliance = try value(.brilliance)
        highlights = try value(.highlights)
        shadows = try value(.shadows)
        contrast = try value(.contrast)
        brightness = try value(.brightness)
        blackPoint = try value(.blackPoint)
        whitePoint = try value(.whitePoint)
        saturation = try value(.saturation)
        vibrance = try value(.vibrance)
        warmth = try value(.warmth)
        tint = try value(.tint)
        sharpness = try value(.sharpness)
        definition = try value(.definition)
        noiseReduction = try value(.noiseReduction)
        chromaticAberration = try value(.chromaticAberration)
        defringe = try value(.defringe)
        vignette = try value(.vignette)
        grain = try value(.grain)
        blackAndWhite = try container.decodeIfPresent(Bool.self, forKey: .blackAndWhite) ?? false
        curves = try container.decodeIfPresent(ToneCurves.self, forKey: .curves) ?? ToneCurves()
        colorMixer = try container.decodeIfPresent(ColorMixer.self, forKey: .colorMixer) ?? ColorMixer()
        splitToning = try container.decodeIfPresent(SplitToning.self, forKey: .splitToning) ?? SplitToning()
    }

    public var isIdentity: Bool { self == LumaAdjustments.identity }

    /// True when the colour half of the recipe does something.
    var hasColorWork: Bool {
        blackAndWhite || !colorMixer.isIdentity || !splitToning.isIdentity
    }

    // MARK: Slider metadata

    /// The groups the editor renders, in order.
    public enum Group: String, CaseIterable, Sendable {
        case light, color, detail, effects

        public var localizedName: String {
            switch self {
            case .light:   return String(localized: "Light")
            case .color:   return String(localized: "Color")
            case .detail:  return String(localized: "Detail")
            case .effects: return String(localized: "Effects")
            }
        }
    }

    /// Every scalar slider, addressable by key path so the editor UI, the
    /// solver and the reset affordances all agree on one list.
    public struct Slider: Identifiable {
        public let id: String
        public let keyPath: WritableKeyPath<LumaAdjustments, Float>
        public let group: Group
        public let localizedName: String
        public let symbolName: String
        /// True for −1…1 sliders, false for 0…1 sliders.
        public let isBipolar: Bool

        public var range: ClosedRange<Float> { isBipolar ? -1...1 : 0...1 }
    }

    public static let sliders: [Slider] = [
        .init(id: "exposure", keyPath: \.exposure, group: .light,
              localizedName: String(localized: "Exposure"), symbolName: "plusminus.circle", isBipolar: true),
        .init(id: "brilliance", keyPath: \.brilliance, group: .light,
              localizedName: String(localized: "Brilliance"), symbolName: "wand.and.rays", isBipolar: true),
        .init(id: "highlights", keyPath: \.highlights, group: .light,
              localizedName: String(localized: "Highlights"), symbolName: "sun.max", isBipolar: true),
        .init(id: "shadows", keyPath: \.shadows, group: .light,
              localizedName: String(localized: "Shadows"), symbolName: "moon", isBipolar: true),
        .init(id: "contrast", keyPath: \.contrast, group: .light,
              localizedName: String(localized: "Contrast"), symbolName: "circle.lefthalf.filled", isBipolar: true),
        .init(id: "brightness", keyPath: \.brightness, group: .light,
              localizedName: String(localized: "Brightness"), symbolName: "sun.min", isBipolar: true),
        .init(id: "blackPoint", keyPath: \.blackPoint, group: .light,
              localizedName: String(localized: "Black Point"), symbolName: "circle.fill", isBipolar: true),
        .init(id: "whitePoint", keyPath: \.whitePoint, group: .light,
              localizedName: String(localized: "White Point"), symbolName: "circle", isBipolar: true),
        .init(id: "saturation", keyPath: \.saturation, group: .color,
              localizedName: String(localized: "Saturation"), symbolName: "drop.fill", isBipolar: true),
        .init(id: "vibrance", keyPath: \.vibrance, group: .color,
              localizedName: String(localized: "Vibrance"), symbolName: "drop", isBipolar: true),
        .init(id: "warmth", keyPath: \.warmth, group: .color,
              localizedName: String(localized: "Warmth"), symbolName: "thermometer.medium", isBipolar: true),
        .init(id: "tint", keyPath: \.tint, group: .color,
              localizedName: String(localized: "Tint"), symbolName: "eyedropper.halffull", isBipolar: true),
        .init(id: "sharpness", keyPath: \.sharpness, group: .detail,
              localizedName: String(localized: "Sharpness"), symbolName: "triangle", isBipolar: false),
        .init(id: "definition", keyPath: \.definition, group: .detail,
              localizedName: String(localized: "Definition"), symbolName: "square.stack.3d.up", isBipolar: false),
        .init(id: "noiseReduction", keyPath: \.noiseReduction, group: .detail,
              localizedName: String(localized: "Noise Reduction"), symbolName: "aqi.medium", isBipolar: false),
        .init(id: "chromaticAberration", keyPath: \.chromaticAberration, group: .detail,
              localizedName: String(localized: "Chromatic Aberration"), symbolName: "circle.hexagonpath", isBipolar: true),
        .init(id: "defringe", keyPath: \.defringe, group: .detail,
              localizedName: String(localized: "Defringe"), symbolName: "scribble", isBipolar: false),
        .init(id: "vignette", keyPath: \.vignette, group: .effects,
              localizedName: String(localized: "Vignette"), symbolName: "circle.dashed", isBipolar: true),
        .init(id: "grain", keyPath: \.grain, group: .effects,
              localizedName: String(localized: "Grain"), symbolName: "circle.grid.3x3.fill", isBipolar: false),
    ]

    public static func sliders(in group: Group) -> [Slider] {
        sliders.filter { $0.group == group }
    }

    // MARK: Whole-recipe operations

    /// Clamps every scalar into its documented range and drops non-finite
    /// values. The solver and any decoded payload go through this, so a bad
    /// number can never reach the renderer.
    public func sanitized() -> LumaAdjustments {
        var copy = self
        for slider in LumaAdjustments.sliders {
            let raw = copy[keyPath: slider.keyPath]
            let safe = raw.isFinite ? raw : 0
            copy[keyPath: slider.keyPath] = min(max(safe, slider.range.lowerBound), slider.range.upperBound)
        }
        copy.curves = ToneCurves(sanitizing: curves)
        copy.colorMixer = ColorMixer(bands: colorMixer.bands.map {
            ColorMixerBand(hue: Self.clampUnit($0.hue),
                           saturation: Self.clampUnit($0.saturation),
                           luminance: Self.clampUnit($0.luminance))
        })
        copy.splitToning.shadowHue = Self.wrapHue(splitToning.shadowHue)
        copy.splitToning.highlightHue = Self.wrapHue(splitToning.highlightHue)
        copy.splitToning.shadowStrength = Self.clamp(splitToning.shadowStrength, 0, 1)
        copy.splitToning.highlightStrength = Self.clamp(splitToning.highlightStrength, 0, 1)
        copy.splitToning.balance = Self.clampUnit(splitToning.balance)
        return copy
    }

    /// Scales the entire recipe toward "no edit" — this is what the
    /// intensity slider drives. Unlike blending two rendered images, the
    /// result is still a recipe the user can keep tuning.
    public func scaled(by amount: Float) -> LumaAdjustments {
        let t = Self.clamp(amount.isFinite ? amount : 1, 0, 1)
        guard t != 1 else { return self }
        // Zero intensity means "no edit at all", including the hues that a
        // strength of zero would otherwise leave hanging around.
        guard t != 0 else { return .identity }
        var copy = self
        for slider in LumaAdjustments.sliders {
            copy[keyPath: slider.keyPath] = self[keyPath: slider.keyPath] * t
        }
        copy.curves = curves.scaled(by: t)
        copy.colorMixer = ColorMixer(bands: colorMixer.bands.map {
            ColorMixerBand(hue: $0.hue * t, saturation: $0.saturation * t, luminance: $0.luminance * t)
        })
        copy.splitToning.shadowStrength = splitToning.shadowStrength * t
        copy.splitToning.highlightStrength = splitToning.highlightStrength * t
        // Black and white is a decision, not a degree. Half a monochrome
        // conversion is a desaturated photo, which is a different look
        // rather than a weaker version of this one.
        copy.blackAndWhite = blackAndWhite
        return copy
    }

    /// Count of non-default scalar sliders — used for the "12 adjustments"
    /// style summary line in the editor.
    public var changedSliderCount: Int {
        LumaAdjustments.sliders.filter { self[keyPath: $0.keyPath] != 0 }.count
    }

    // MARK: Numeric helpers

    static func clamp(_ value: Float, _ low: Float, _ high: Float) -> Float {
        guard value.isFinite else { return low <= 0 && high >= 0 ? 0 : low }
        return min(max(value, low), high)
    }

    static func clampUnit(_ value: Float) -> Float { clamp(value, -1, 1) }

    static func wrapHue(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        let wrapped = value.truncatingRemainder(dividingBy: 360)
        return wrapped < 0 ? wrapped + 360 : wrapped
    }
}

private extension ToneCurves {
    init(sanitizing source: ToneCurves) {
        self.init()
        master = ToneCurvePoints(values: source.master.values.map { LumaAdjustments.clamp($0, 0, 1) })
        red = ToneCurvePoints(values: source.red.values.map { LumaAdjustments.clamp($0, 0, 1) })
        green = ToneCurvePoints(values: source.green.values.map { LumaAdjustments.clamp($0, 0, 1) })
        blue = ToneCurvePoints(values: source.blue.values.map { LumaAdjustments.clamp($0, 0, 1) })
    }
}
