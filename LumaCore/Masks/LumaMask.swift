//
//  LumaMask.swift
//  Luma
//
//  Where an adjustment applies.
//
//  A mask is described by parameters, never by stored pixels: a gradient is
//  two points, a luminance mask is a range, a subject mask is "ask Vision".
//  That keeps a masked edit the same kind of thing an unmasked one is —
//  small enough to ride along in `PHAdjustmentData`, and re-editable rather
//  than baked.
//

import Foundation
import CoreGraphics

/// A point in image space, 0…1 from the top-left. Normalized so a mask
/// drawn on the preview means the same thing on the full-resolution render.
public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x: Float
    public var y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }

    public func clamped() -> NormalizedPoint {
        NormalizedPoint(x: LumaAdjustments.clamp(x, -0.5, 1.5),
                        y: LumaAdjustments.clamp(y, -0.5, 1.5))
    }
}

/// The kinds of mask Luma can build.
public enum MaskKind: String, Codable, CaseIterable, Sendable {
    /// A ramp between two points — the graduated-filter workhorse.
    case linearGradient
    /// A soft ellipse — a spotlight, or its inverse.
    case radialGradient
    /// A band of the tonal range: "only the shadows", "only the highlights".
    case luminanceRange
    /// A band of hue: "only the blues", "only the skin tones".
    case colorRange
    /// Vision's foreground subject.
    case subject
    /// Everything Vision does *not* consider the subject.
    case background
    /// Vision's person segmentation.
    case people

    public var localizedName: String {
        switch self {
        case .linearGradient: return String(localized: "Linear Gradient")
        case .radialGradient: return String(localized: "Radial Gradient")
        case .luminanceRange: return String(localized: "Luminance Range")
        case .colorRange:     return String(localized: "Color Range")
        case .subject:        return String(localized: "Subject")
        case .background:     return String(localized: "Background")
        case .people:         return String(localized: "People")
        }
    }

    public var symbolName: String {
        switch self {
        case .linearGradient: return "line.diagonal"
        case .radialGradient: return "circle.circle"
        case .luminanceRange: return "circle.lefthalf.filled"
        case .colorRange:     return "paintpalette"
        case .subject:        return "person.and.background.dotted"
        case .background:     return "photo"
        case .people:         return "person.2"
        }
    }

    /// True for masks Vision has to compute from the photo's content.
    public var isContentAware: Bool {
        switch self {
        case .subject, .background, .people: return true
        default: return false
        }
    }

    /// True for masks positioned by dragging on the photo.
    public var isGeometric: Bool {
        self == .linearGradient || self == .radialGradient
    }
}

/// Every mask parameter in one flat struct.
///
/// A flat struct rather than an enum with associated values: it makes the
/// Codable representation stable across kinds (so changing a mask's kind in
/// the editor keeps the settings it shares), and it saves the UI from
/// rebuilding state every time the kind changes.
public struct LumaMask: Codable, Equatable, Sendable {

    public var kind: MaskKind

    // MARK: Gradients

    /// Linear gradient: fully masked at `start`, fully clear at `end`.
    public var start = NormalizedPoint(x: 0.5, y: 0.05)
    public var end = NormalizedPoint(x: 0.5, y: 0.45)
    /// Radial gradient centre and radius (a fraction of the shorter edge).
    public var center = NormalizedPoint(x: 0.5, y: 0.5)
    public var radius: Float = 0.35
    /// How soft the radial edge is, 0…1.
    public var feather: Float = 0.5

    // MARK: Range masks

    /// Tonal band, 0…1, for `luminanceRange`.
    public var rangeLow: Float = 0
    public var rangeHigh: Float = 0.45
    /// How far the band fades out past its edges, in tonal units.
    public var rangeFeather: Float = 0.15

    /// Hue centre in degrees and half-width, for `colorRange`.
    public var hue: Float = 30
    public var hueWidth: Float = 35
    /// Pixels less saturated than this are excluded — without it a colour
    /// mask grabs every grey in the frame.
    public var minSaturation: Float = 0.12

    // MARK: Shared

    public var isInverted = false

    public init(kind: MaskKind) {
        self.kind = kind
        // Sensible starting points per kind, so a freshly added mask does
        // something visible rather than nothing.
        switch kind {
        case .luminanceRange:
            rangeLow = 0
            rangeHigh = 0.4
        case .colorRange:
            hue = 210
            hueWidth = 40
        case .background:
            isInverted = true
        default:
            break
        }
    }

    public func sanitized() -> LumaMask {
        var copy = self
        copy.start = start.clamped()
        copy.end = end.clamped()
        copy.center = center.clamped()
        copy.radius = LumaAdjustments.clamp(radius, 0.02, 2)
        copy.feather = LumaAdjustments.clamp(feather, 0, 1)
        copy.rangeLow = LumaAdjustments.clamp(rangeLow, 0, 1)
        copy.rangeHigh = LumaAdjustments.clamp(rangeHigh, 0, 1)
        if copy.rangeHigh < copy.rangeLow { swap(&copy.rangeLow, &copy.rangeHigh) }
        copy.rangeFeather = LumaAdjustments.clamp(rangeFeather, 0.01, 0.5)
        copy.hue = LumaAdjustments.wrapHue(hue)
        copy.hueWidth = LumaAdjustments.clamp(hueWidth, 3, 180)
        copy.minSaturation = LumaAdjustments.clamp(minSaturation, 0, 1)
        return copy
    }

    /// The Vision mask this kind needs, if any. `background` uses the
    /// subject mask inverted, which is why it is not its own request.
    public var visionSource: MaskKind? {
        switch kind {
        case .subject, .background: return .subject
        case .people: return .people
        default: return nil
        }
    }
}

/// One masked adjustment layer: a mask, and the recipe that applies through it.
public struct MaskedLayer: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String?
    public var mask: LumaMask
    public var adjustments: LumaAdjustments
    /// 0…1 — how much of the layer comes through, on top of the mask itself.
    public var opacity: Float
    public var isEnabled: Bool

    public init(mask: LumaMask,
                id: UUID = UUID(),
                name: String? = nil,
                adjustments: LumaAdjustments = LumaAdjustments(),
                opacity: Float = 1,
                isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.mask = mask
        self.adjustments = adjustments
        self.opacity = opacity
        self.isEnabled = isEnabled
    }

    public var displayName: String {
        if let name, !name.isEmpty { return name }
        return mask.kind.localizedName
    }

    /// True when this layer would change nothing, so the renderer can skip
    /// it — including the Vision request a content-aware mask would cost.
    public var isNoOp: Bool {
        !isEnabled || opacity <= 0 || adjustments.isIdentity
    }

    public func sanitized() -> MaskedLayer {
        var copy = self
        copy.mask = mask.sanitized()
        copy.adjustments = adjustments.sanitized()
        copy.opacity = LumaAdjustments.clamp(opacity, 0, 1)
        return copy
    }

    public func scaled(by amount: Float) -> MaskedLayer {
        var copy = self
        copy.adjustments = adjustments.scaled(by: amount)
        return copy
    }
}

/// The whole edit: a global recipe plus any number of masked layers.
public struct LumaRecipe: Codable, Equatable, Sendable {
    /// Reframing — crop, straighten, perspective. Applied before anything
    /// else, so every later stage sees the picture the user sees.
    public var geometry: LumaGeometry
    public var base: LumaAdjustments
    public var layers: [MaskedLayer]
    /// Retouch spots, applied straight after reframing so the grade runs
    /// evenly over the repairs.
    public var retouch: [HealSpot]

    public init(geometry: LumaGeometry = LumaGeometry(),
                base: LumaAdjustments = LumaAdjustments(),
                layers: [MaskedLayer] = [],
                retouch: [HealSpot] = []) {
        self.geometry = geometry
        self.base = base
        self.layers = layers
        self.retouch = retouch
    }

    public static let identity = LumaRecipe()

    /// Ceilings for a recipe read back from storage a third party can reach
    /// (the adjustment data riding on a photo that was shared or AirDropped,
    /// the clipboard file). Far above anything the editor produces, so a real
    /// edit never meets them; they only stop a crafted payload asking the
    /// renderer for thousands of mask passes.
    public static let storedLayerLimit = 128
    public static let storedRetouchLimit = 1000

    public var isWithinStoredLimits: Bool {
        layers.count <= Self.storedLayerLimit && retouch.count <= Self.storedRetouchLimit
    }

    public var isIdentity: Bool {
        geometry.isIdentity && base.isIdentity && layers.allSatisfy(\.isNoOp) && activeRetouch.isEmpty
    }

    /// Layers that will actually be rendered.
    public var activeLayers: [MaskedLayer] {
        layers.filter { !$0.isNoOp }
    }

    /// Spots that will actually change pixels. A spot whose source overlaps
    /// itself would clone the blemish over the blemish, so it is dropped
    /// rather than rendered as a no-op.
    public var activeRetouch: [HealSpot] {
        retouch.map { $0.sanitized() }.filter { !$0.isDegenerate }
    }

    public func sanitized() -> LumaRecipe {
        LumaRecipe(geometry: geometry.sanitized(),
                   base: base.sanitized(),
                   layers: layers.map { $0.sanitized() },
                   retouch: retouch.map { $0.sanitized() })
    }

    /// Scales the whole edit toward "no edit" — the intensity control, which
    /// dims the masked layers by exactly as much as the global sliders.
    public func scaled(by amount: Float) -> LumaRecipe {
        let t = LumaAdjustments.clamp(amount.isFinite ? amount : 1, 0, 1)
        guard t != 1 else { return self }
        // Geometry rides through untouched even at zero: intensity fades a
        // look, and half-cropping a photo is a different picture rather
        // than a weaker version of the same one.
        // Retouch rides through with geometry, and for the same reason: a
        // blemish is either gone or it is not. Half a repair is a smudge.
        guard t != 0 else { return LumaRecipe(geometry: geometry, retouch: retouch) }
        return LumaRecipe(geometry: geometry,
                          base: base.scaled(by: t),
                          layers: layers.map { $0.scaled(by: t) },
                          retouch: retouch)
    }

    // Decoding tolerates a missing `layers`, so a recipe written before
    // masks existed still reads.
    private enum CodingKeys: String, CodingKey { case geometry, base, layers, retouch }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        geometry = try container.decodeIfPresent(LumaGeometry.self, forKey: .geometry) ?? LumaGeometry()
        base = try container.decodeIfPresent(LumaAdjustments.self, forKey: .base) ?? LumaAdjustments()
        layers = try container.decodeIfPresent([MaskedLayer].self, forKey: .layers) ?? []
        retouch = try container.decodeIfPresent([HealSpot].self, forKey: .retouch) ?? []
    }
}
