//
//  HealSpot.swift
//  Luma
//
//  Retouching, kept parametric.
//
//  A blemish removal is the one edit in Luma that is genuinely local pixel
//  work, and the obvious way to build it would be to bake the result. This
//  does not: a spot is a centre, a radius, and where the replacement comes
//  from. Everything else in a recipe is re-editable and this stays that
//  way — you can move a spot a month later, and a recipe with fifty of them
//  is still small enough to ride along in `PHAdjustmentData`.
//

import Foundation
import CoreGraphics

public struct HealSpot: Codable, Equatable, Identifiable, Sendable {

    public var id: UUID
    /// Centre in the framed image, 0…1 from the top-left.
    public var center: NormalizedPoint
    /// Radius as a fraction of the shorter edge.
    public var radius: Float
    /// Where the replacement is taken from, relative to the centre, in the
    /// same normalized units. Chosen automatically when the spot is placed,
    /// and adjustable afterwards.
    public var sourceOffset: NormalizedPoint
    /// How soft the edge is, 0…1. Soft by default — a hard-edged clone
    /// announces itself.
    public var feather: Float

    public init(center: NormalizedPoint,
                radius: Float = 0.04,
                sourceOffset: NormalizedPoint = NormalizedPoint(x: 0.08, y: 0),
                feather: Float = 0.6,
                id: UUID = UUID()) {
        self.id = id
        self.center = center
        self.radius = radius
        self.sourceOffset = sourceOffset
        self.feather = feather
    }

    /// Smallest usable spot: below this the soft edge is the whole spot.
    public static let minimumRadius: Float = 0.005
    public static let maximumRadius: Float = 0.25

    public func sanitized() -> HealSpot {
        var copy = self
        copy.center = NormalizedPoint(x: LumaAdjustments.clamp(center.x, 0, 1),
                                      y: LumaAdjustments.clamp(center.y, 0, 1))
        copy.radius = LumaAdjustments.clamp(radius, Self.minimumRadius, Self.maximumRadius)
        copy.feather = LumaAdjustments.clamp(feather, 0, 1)
        copy.sourceOffset = NormalizedPoint(x: LumaAdjustments.clamp(sourceOffset.x, -1, 1),
                                            y: LumaAdjustments.clamp(sourceOffset.y, -1, 1))
        return copy
    }

    /// True when the replacement would come from the spot itself, which
    /// would copy the blemish over the blemish.
    public var isDegenerate: Bool {
        hypot(sourceOffset.x, sourceOffset.y) < radius * 0.5
    }
}
