//
//  LumaEditPayload.swift
//  Luma
//
//  What Luma writes into `PHAdjustmentData`, and how it reads it back.
//
//  This is the piece that makes a Luma edit behave the way an edit made in
//  Photos behaves: the original file is never touched, Photos offers Revert
//  to Original, and re-opening the photo restores the exact sliders instead
//  of starting over from the rendered pixels.
//
//  A note on the limit of this, because it is easy to expect more: there is
//  no public API that writes into the Photos app's *own* Light/Color/B&W
//  sliders — that adjustment format is private to Photos, and a third-party
//  app cannot produce it. What the system does support is exactly what is
//  implemented here: an app's own adjustment payload, round-tripped through
//  Photos, and a Photo Editing Extension that presents that app's controls
//  inside the Photos editing UI. So a Luma edit is non-destructive and
//  re-editable everywhere; the sliders that edit it are Luma's, shown either
//  in Luma or inside Photos via the extension.
//

import Foundation
import Photos
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "EditPayload")

/// The full description of a Luma edit, stored with the asset.
struct LumaEditPayload: Codable, Equatable {

    /// Stable across releases — Photos matches on it to decide whether this
    /// app can re-open its own edit. It must never be regenerated per save.
    static let formatIdentifier = "com.blainemiller.Luma.adjustments"

    /// Bumped when the payload gains something an older build cannot read.
    /// Version 3 added masked layers.
    static let formatVersion = "3"

    /// Versions this build can read. Version 2 stored a bare
    /// `adjustments` object with no layers; it still decodes.
    static let readableVersions: Set<String> = ["2", "3"]

    /// The whole edit: global adjustments plus any masked layers.
    var recipe: LumaRecipe
    /// Cloud identifier of the style photo this look was fitted from.
    var styleIdentifier: String?
    /// The style's display name, so the editor can say what it matched.
    var styleTitle: String?
    /// 0…100, the amount of the recipe actually applied.
    var intensity: Float
    var createdAt: Date

    /// The global half of the recipe. Most callers only care about this.
    var adjustments: LumaAdjustments {
        get { recipe.base }
        set { recipe.base = newValue }
    }

    init(recipe: LumaRecipe,
         styleIdentifier: String? = nil,
         styleTitle: String? = nil,
         intensity: Float = 100,
         createdAt: Date = Date()) {
        self.recipe = recipe
        self.styleIdentifier = styleIdentifier
        self.styleTitle = styleTitle
        self.intensity = LumaAdjustments.clamp(intensity, 0, 100)
        self.createdAt = createdAt
    }

    init(adjustments: LumaAdjustments,
         styleIdentifier: String? = nil,
         styleTitle: String? = nil,
         intensity: Float = 100,
         createdAt: Date = Date()) {
        self.init(recipe: LumaRecipe(base: adjustments),
                  styleIdentifier: styleIdentifier,
                  styleTitle: styleTitle,
                  intensity: intensity,
                  createdAt: createdAt)
    }

    /// The edit as actually rendered: everything scaled by the intensity
    /// slider. Scaling the *parameters* (rather than blending two rendered
    /// images, as Luma used to) is what keeps the result editable.
    var effectiveRecipe: LumaRecipe {
        recipe.scaled(by: intensity / 100).sanitized()
    }

    var effectiveAdjustments: LumaAdjustments {
        effectiveRecipe.base
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case recipe, adjustments, styleIdentifier, styleTitle, intensity, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Version 3 writes `recipe`; version 2 wrote a bare `adjustments`.
        // Reading both is what keeps every edit already in a user's library
        // re-editable after this update.
        if let recipe = try container.decodeIfPresent(LumaRecipe.self, forKey: .recipe) {
            self.recipe = recipe
        } else {
            let legacy = try container.decodeIfPresent(LumaAdjustments.self, forKey: .adjustments) ?? LumaAdjustments()
            self.recipe = LumaRecipe(base: legacy)
        }
        styleIdentifier = try container.decodeIfPresent(String.self, forKey: .styleIdentifier)
        styleTitle = try container.decodeIfPresent(String.self, forKey: .styleTitle)
        intensity = try container.decodeIfPresent(Float.self, forKey: .intensity) ?? 100
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(recipe, forKey: .recipe)
        try container.encode(styleIdentifier, forKey: .styleIdentifier)
        try container.encode(styleTitle, forKey: .styleTitle)
        try container.encode(intensity, forKey: .intensity)
        try container.encode(createdAt, forKey: .createdAt)
    }

    // MARK: - PHAdjustmentData

    func adjustmentData() -> PHAdjustmentData? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else {
            logger.error("Failed to encode adjustment payload")
            return nil
        }
        return PHAdjustmentData(formatIdentifier: Self.formatIdentifier,
                                formatVersion: Self.formatVersion,
                                data: data)
    }

    /// True when `data` is a Luma payload this build can decode. This is the
    /// exact predicate to hand to `PHContentEditingInputRequestOptions`'s
    /// `canHandleAdjustmentData`: answering yes makes Photos hand back the
    /// *original* image plus the payload, which is what non-destructive
    /// re-editing needs.
    static func canDecode(_ data: PHAdjustmentData?) -> Bool {
        guard let data else { return false }
        return data.formatIdentifier == formatIdentifier && readableVersions.contains(data.formatVersion)
    }

    /// Adjustment data travels with a photo, so a photo shared by someone
    /// else can carry a payload this build did not write.
    static let maximumPayloadBytes = 4_000_000
    static let maximumLabelLength = 200

    static func decode(_ adjustmentData: PHAdjustmentData?) -> LumaEditPayload? {
        guard canDecode(adjustmentData), let adjustmentData else { return nil }
        guard adjustmentData.data.count <= maximumPayloadBytes else {
            logger.error("Luma adjustment payload too large; ignored")
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var payload = try? decoder.decode(LumaEditPayload.self, from: adjustmentData.data) else {
            logger.error("Luma adjustment payload present but undecodable")
            return nil
        }
        guard payload.recipe.isWithinStoredLimits else {
            logger.error("Luma adjustment payload has too many layers or spots; ignored")
            return nil
        }
        payload.styleIdentifier = payload.styleIdentifier.map { String($0.prefix(maximumLabelLength)) }
        payload.styleTitle = payload.styleTitle.map { String($0.prefix(maximumLabelLength)) }
        payload.recipe = payload.recipe.sanitized()
        payload.intensity = LumaAdjustments.clamp(payload.intensity, 0, 100)
        return payload
    }
}
