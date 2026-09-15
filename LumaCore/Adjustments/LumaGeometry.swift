//
//  LumaGeometry.swift
//  Luma
//
//  Reframing: crop, straighten, perspective, rotate and mirror.
//
//  Like everything else in a `LumaRecipe` this is parameters, not pixels —
//  a crop is a rectangle in normalized coordinates, so it means the same
//  thing on the 1600px preview and on the full-resolution render, and it
//  can be loosened again later. Nothing here is destructive.
//

import Foundation
import CoreGraphics
import ImageIO

public struct LumaGeometry: Codable, Equatable, Sendable {

    /// Crop rectangle in the straightened image's space: 0…1 from the
    /// top-left, so it survives any change of resolution.
    public var cropX: Float = 0
    public var cropY: Float = 0
    public var cropWidth: Float = 1
    public var cropHeight: Float = 1

    /// Fine rotation in degrees, −45…45.
    public var straighten: Float = 0

    /// Whole quarter turns, 0…3, applied before everything else.
    public var quarterTurns: Int = 0
    public var isMirrored: Bool = false

    /// Keystone correction, −1…1 each. Positive vertical widens the top
    /// (the correction for shooting upward at a building).
    public var verticalPerspective: Float = 0
    public var horizontalPerspective: Float = 0

    /// Lens distortion, −1…1. Positive straightens the outward bow of
    /// barrel distortion (what a wide lens does); negative corrects
    /// pincushion. Zero at the centre by construction, so the sharpest
    /// part of the frame is never moved.
    public var distortion: Float = 0

    public init() {}

    public static let identity = LumaGeometry()

    public var isIdentity: Bool { self == LumaGeometry.identity }

    /// True when only the framing is untouched — the straighten and
    /// perspective controls can still be doing something.
    public var isFullFrame: Bool {
        cropX == 0 && cropY == 0 && cropWidth == 1 && cropHeight == 1
    }

    public var cropRect: CGRect {
        CGRect(x: CGFloat(cropX), y: CGFloat(cropY),
               width: CGFloat(cropWidth), height: CGFloat(cropHeight))
    }

    public mutating func setCropRect(_ rect: CGRect) {
        cropX = Float(rect.origin.x)
        cropY = Float(rect.origin.y)
        cropWidth = Float(rect.width)
        cropHeight = Float(rect.height)
    }

    /// The smallest crop we allow. Below this the handles overlap and the
    /// render is mostly interpolation anyway.
    public static let minimumCropFraction: Float = 0.05

    public func sanitized() -> LumaGeometry {
        var copy = self
        copy.straighten = LumaAdjustments.clamp(straighten, -45, 45)
        copy.quarterTurns = ((quarterTurns % 4) + 4) % 4
        copy.verticalPerspective = LumaAdjustments.clampUnit(verticalPerspective)
        copy.horizontalPerspective = LumaAdjustments.clampUnit(horizontalPerspective)
        copy.distortion = LumaAdjustments.clampUnit(distortion)

        copy.cropWidth = LumaAdjustments.clamp(cropWidth, Self.minimumCropFraction, 1)
        copy.cropHeight = LumaAdjustments.clamp(cropHeight, Self.minimumCropFraction, 1)
        copy.cropX = LumaAdjustments.clamp(cropX, 0, 1 - copy.cropWidth)
        copy.cropY = LumaAdjustments.clamp(cropY, 0, 1 - copy.cropHeight)
        return copy
    }

    /// Scales the *reframing* toward none.
    ///
    /// The intensity control fades a look; it must not un-crop a photo
    /// halfway, which would be a different picture rather than a weaker
    /// version of the same one. Straighten and perspective are corrections
    /// too, not effects. So geometry is deliberately unaffected by it.
    public func scaled(by amount: Float) -> LumaGeometry { self }

    /// The EXIF orientation that expresses the quarter turns and mirroring.
    public var orientation: CGImagePropertyOrientation {
        switch (quarterTurns, isMirrored) {
        case (0, false): return .up
        case (1, false): return .right
        case (2, false): return .down
        case (3, false): return .left
        case (0, true):  return .upMirrored
        case (1, true):  return .rightMirrored
        case (2, true):  return .downMirrored
        default:         return .leftMirrored
        }
    }

    // MARK: - Aspect presets

    public enum AspectPreset: String, CaseIterable, Identifiable, Sendable {
        case freeform, original, square, fourThree, threeTwo, sixteenNine

        public var id: String { rawValue }

        public var localizedName: String {
            switch self {
            case .freeform:    return String(localized: "Freeform")
            case .original:    return String(localized: "Original")
            case .square:      return String(localized: "Square")
            case .fourThree:   return String(localized: "4:3")
            case .threeTwo:    return String(localized: "3:2")
            case .sixteenNine: return String(localized: "16:9")
            }
        }

        /// Width ÷ height, or nil when the crop is unconstrained.
        public func ratio(sourceAspect: CGFloat) -> CGFloat? {
            switch self {
            case .freeform:    return nil
            case .original:    return sourceAspect
            case .square:      return 1
            case .fourThree:   return 4.0 / 3.0
            case .threeTwo:    return 3.0 / 2.0
            case .sixteenNine: return 16.0 / 9.0
            }
        }
    }

    /// The largest centred crop with the given aspect ratio.
    ///
    /// `sourceAspect` is the width ÷ height of the image the crop sits in,
    /// because a normalized rectangle is square in normalized space but not
    /// on a photo that isn't.
    public mutating func applyAspect(_ preset: AspectPreset, sourceAspect: CGFloat) {
        guard let ratio = preset.ratio(sourceAspect: sourceAspect) else { return }
        // Work in pixel proportions, then normalize back.
        let targetNormalizedRatio = ratio / sourceAspect
        var width: CGFloat = 1
        var height = width / targetNormalizedRatio
        if height > 1 {
            height = 1
            width = height * targetNormalizedRatio
        }
        setCropRect(CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height))
    }
}
