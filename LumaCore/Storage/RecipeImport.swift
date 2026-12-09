//
//  RecipeImport.swift
//  Luma
//
//  A recipe coming in from outside — a Shortcut, Ari, a file somebody
//  wrote by hand.
//
//  Luma has exported recipes for a while (XMP, .cube, JSON) and never taken
//  one in. The JSON it writes is `LumaAdjustments` straight from Codable,
//  which is exact but unforgiving: a language model asked for "a moody
//  film look" will happily write `"colorMixer": {"blue": {...}}` instead of
//  an eight-element `bands` array, and a slider at 1.4 that Codable would
//  accept and `sanitized()` would silently clamp. Silent clamping is the
//  wrong answer for a caller that can be told: a recipe that quietly
//  renders differently from what was asked for teaches the model nothing.
//
//  So this decoder is lenient about *shape* (missing keys, the friendlier
//  spellings documented in docs-recipe-intent.md) and strict about
//  *values* (every number in its documented range, every key one Luma
//  knows), and its errors say exactly which field and what the range is.
//

import Foundation

/// Why an incoming recipe was refused. Every case reads as a sentence a
/// caller can act on — these go back to Shortcuts, and to Ari's model.
public enum RecipeImportError: Error, Equatable, LocalizedError {
    case notJSON
    case notAnObject
    case unknownKeys([String])
    case wrongType(field: String, expected: String)
    case outOfRange(field: String, value: Float, range: String)
    case wrongCount(field: String, expected: Int, actual: Int)
    case nothingToApply
    case tooLarge(String)

    public var errorDescription: String? {
        switch self {
        case .notJSON:
            return "The recipe isn't valid JSON."
        case .notAnObject:
            return "The recipe must be a JSON object of Luma adjustments."
        case .unknownKeys(let keys):
            // The keys are the caller's text: bound what is echoed back.
            let list = keys.prefix(8).map { String($0.prefix(40)) }.joined(separator: ", ")
            return "Unknown recipe field\(keys.count == 1 ? "" : "s"): \(list). Luma's sliders are \(RecipeImport.sliderKeys.joined(separator: ", ")); plus blackAndWhite, curves, colorMixer, splitToning."
        case .wrongType(let field, let expected):
            return "\(field) must be \(expected)."
        case .outOfRange(let field, let value, let range):
            return "\(field) is \(RecipeImport.format(value)), outside its range of \(range)."
        case .wrongCount(let field, let expected, let actual):
            return "\(field) needs \(expected) values, not \(actual)."
        case .nothingToApply:
            return "The recipe doesn't change anything — every value is at its default."
        case .tooLarge(let what):
            return "The recipe is too large: \(what)."
        }
    }
}

public enum RecipeImport {

    /// Ceilings on what any app on the device can push in through the
    /// `luma://apply-recipe` URL or the shared-container handoff file. A real
    /// recipe is a few KB; a mask-heavy one well under these.
    public static let maximumRecipeBytes = 1_000_000
    public static let maximumLayers = 32
    public static let maximumRetouchSpots = 200
    public static let maximumNameLength = 80

    /// What came with the recipe besides the sliders.
    public struct Incoming: Equatable, Sendable {
        public var recipe: LumaRecipe
        /// 0…100. A recipe is already the look, so the default is all of it.
        public var intensity: Float
        /// A label for the editor and, when asked, the preset.
        public var name: String?
        /// Who sent it, for the editor's title when there is no name.
        public var source: String?
        /// Also keep it under this name in the editor's Presets.
        public var presetName: String?

        public init(recipe: LumaRecipe, intensity: Float = 100, name: String? = nil, source: String? = nil,
                    presetName: String? = nil) {
            self.recipe = recipe
            self.intensity = intensity
            self.name = name
            self.source = source
            self.presetName = presetName
        }

        /// What the editor shows above the sliders.
        public var title: String {
            if let name, !name.isEmpty { return name }
            if let source, !source.isEmpty { return String(localized: "Recipe from \(source)") }
            return String(localized: "Imported Recipe")
        }
    }

    // MARK: - Keys

    /// The scalar sliders, in the order the editor shows them.
    public static let sliderKeys: [String] = LumaAdjustments.sliders.map(\.id)

    /// Everything an adjustments object may carry.
    static let adjustmentKeys: Set<String> = Set(sliderKeys).union([
        "blackAndWhite", "curves", "colorMixer", "splitToning",
    ])

    /// Everything a full recipe object may carry.
    static let recipeKeys: Set<String> = ["geometry", "base", "layers", "retouch"]

    /// Keys a caller may add that are about the recipe rather than in it.
    static let envelopeKeys: Set<String> = ["intensity", "name", "source", "notes", "description", "$schema", "version"]

    static let bandNames: [String] = HueBand.allCases.map { "\($0)" }
    static let curveNames: [String] = ["master", "red", "green", "blue"]

    // MARK: - Decoding

    /// Decodes a recipe from JSON text. See `decode(_ data:)`.
    public static func decode(_ text: String, source: String? = nil) throws -> Incoming {
        guard let data = text.data(using: .utf8) else { throw RecipeImportError.notJSON }
        return try decode(data, source: source)
    }

    /// Decodes either shape Luma documents:
    ///
    /// - bare adjustments: `{"exposure": 0.2, "warmth": -0.1, …}`
    /// - a full recipe: `{"base": {…}, "layers": […], …}`
    ///
    /// Either may add `intensity` (0…100) and `name`. Missing keys mean
    /// "untouched"; unknown keys and out-of-range values are errors.
    public static func decode(_ data: Data, source: String? = nil) throws -> Incoming {
        guard data.count <= maximumRecipeBytes else { throw RecipeImportError.tooLarge("over \(maximumRecipeBytes / 1000) KB") }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw RecipeImportError.notJSON
        }
        guard var object = parsed as? [String: Any] else { throw RecipeImportError.notAnObject }

        // The envelope.
        var intensity: Float = 100
        if let raw = object.removeValue(forKey: "intensity") {
            intensity = try number(raw, field: "intensity")
            try check(intensity, field: "intensity", in: 0...100)
        }
        var name: String?
        if let raw = object.removeValue(forKey: "name") {
            guard let text = raw as? String else { throw RecipeImportError.wrongType(field: "name", expected: "text") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            name = trimmed.isEmpty ? nil : String(trimmed.prefix(maximumNameLength))
        }
        for key in envelopeKeys { object.removeValue(forKey: key) }

        let recipe: LumaRecipe
        let keys = Set(object.keys)
        if !keys.isDisjoint(with: recipeKeys) {
            // A full recipe. Its `base` goes through the same normalising
            // pass as a bare adjustments object; the rest is Luma's own
            // Codable shape, as exported.
            let unknown = keys.subtracting(recipeKeys).sorted()
            guard unknown.isEmpty else { throw RecipeImportError.unknownKeys(unknown) }
            var normalized = object
            if let base = object["base"] {
                guard let baseObject = base as? [String: Any] else {
                    throw RecipeImportError.wrongType(field: "base", expected: "an object of adjustments")
                }
                normalized["base"] = try normalizeAdjustments(baseObject)
            }
            recipe = try codable(LumaRecipe.self, from: normalized)
        } else {
            let adjustments = try codable(LumaAdjustments.self, from: normalizeAdjustments(object))
            recipe = LumaRecipe(base: adjustments)
        }

        try validate(recipe.base)
        guard recipe.layers.count <= maximumLayers else {
            throw RecipeImportError.tooLarge("\(recipe.layers.count) layers, at most \(maximumLayers)")
        }
        guard recipe.retouch.count <= maximumRetouchSpots else {
            throw RecipeImportError.tooLarge("\(recipe.retouch.count) retouch spots, at most \(maximumRetouchSpots)")
        }
        // Layers, retouch and geometry arrive through plain Codable, which
        // range-checks nothing: clamp them as the preset path already does.
        let recipe = recipe.sanitized()
        guard !recipe.isIdentity else { throw RecipeImportError.nothingToApply }
        return Incoming(recipe: recipe, intensity: intensity, name: name, source: source)
    }

    // MARK: - Shape

    /// Rewrites the friendlier spellings into Luma's Codable shape and
    /// refuses keys Luma does not have.
    static func normalizeAdjustments(_ object: [String: Any]) throws -> [String: Any] {
        let unknown = Set(object.keys).subtracting(adjustmentKeys).sorted()
        guard unknown.isEmpty else { throw RecipeImportError.unknownKeys(unknown) }

        var out = object

        for key in sliderKeys {
            guard let raw = object[key] else { continue }
            out[key] = try number(raw, field: key)
        }

        if let raw = object["blackAndWhite"] {
            switch raw {
            case let flag as Bool: out["blackAndWhite"] = flag
            case let value as NSNumber: out["blackAndWhite"] = value.doubleValue != 0
            default: throw RecipeImportError.wrongType(field: "blackAndWhite", expected: "true or false")
            }
        }

        if let raw = object["colorMixer"] {
            out["colorMixer"] = try normalizeColorMixer(raw)
        }

        if let raw = object["curves"] {
            out["curves"] = try normalizeCurves(raw)
        }

        if let raw = object["splitToning"] {
            guard let toning = raw as? [String: Any] else {
                throw RecipeImportError.wrongType(field: "splitToning", expected: "an object")
            }
            let allowed: Set<String> = ["shadowHue", "shadowStrength", "highlightHue", "highlightStrength", "balance"]
            let unknown = Set(toning.keys).subtracting(allowed).sorted()
            guard unknown.isEmpty else { throw RecipeImportError.unknownKeys(unknown.map { "splitToning.\($0)" }) }
            // Luma's own Codable wants every key, so a partial object is
            // laid over a complete default one.
            var normalized: [String: Any] = ["shadowHue": 0, "shadowStrength": 0, "highlightHue": 0,
                                             "highlightStrength": 0, "balance": 0]
            for (key, value) in toning {
                normalized[key] = try number(value, field: "splitToning.\(key)")
            }
            out["splitToning"] = normalized
        }

        return out
    }

    /// `{"bands": [8 × {hue, saturation, luminance}]}` as exported, an
    /// eight-element array, or the readable form keyed by band name:
    /// `{"blue": {"saturation": -0.3}, "orange": {"luminance": 0.1}}`.
    static func normalizeColorMixer(_ raw: Any) throws -> [String: Any] {
        func band(_ value: Any, field: String) throws -> [String: Any] {
            guard let object = value as? [String: Any] else {
                throw RecipeImportError.wrongType(field: field, expected: "an object with hue, saturation and luminance")
            }
            let allowed: Set<String> = ["hue", "saturation", "luminance"]
            let unknown = Set(object.keys).subtracting(allowed).sorted()
            guard unknown.isEmpty else { throw RecipeImportError.unknownKeys(unknown.map { "\(field).\($0)" }) }
            var out: [String: Any] = ["hue": 0, "saturation": 0, "luminance": 0]
            for (key, value) in object { out[key] = try number(value, field: "\(field).\(key)") }
            return out
        }
        let identityBand: [String: Any] = ["hue": 0, "saturation": 0, "luminance": 0]

        if let array = raw as? [Any] {
            guard array.count == bandNames.count else {
                throw RecipeImportError.wrongCount(field: "colorMixer", expected: bandNames.count, actual: array.count)
            }
            return ["bands": try array.enumerated().map { try band($0.element, field: "colorMixer.\(bandNames[$0.offset])") }]
        }
        guard let object = raw as? [String: Any] else {
            throw RecipeImportError.wrongType(field: "colorMixer", expected: "an object keyed by band name")
        }
        if let bands = object["bands"] {
            guard object.count == 1 else {
                throw RecipeImportError.unknownKeys(object.keys.filter { $0 != "bands" }.sorted().map { "colorMixer.\($0)" })
            }
            return try normalizeColorMixer(bands)
        }
        let unknown = Set(object.keys).subtracting(bandNames).sorted()
        guard unknown.isEmpty else { throw RecipeImportError.unknownKeys(unknown.map { "colorMixer.\($0)" }) }
        return ["bands": try bandNames.map { name -> [String: Any] in
            guard let value = object[name] else { return identityBand }
            return try band(value, field: "colorMixer.\(name)")
        }]
    }

    /// `{"master": {"values": [5 numbers]}}` as exported, or the readable
    /// `{"master": [0, 0.22, 0.5, 0.78, 1]}`.
    static func normalizeCurves(_ raw: Any) throws -> [String: Any] {
        guard let object = raw as? [String: Any] else {
            throw RecipeImportError.wrongType(field: "curves", expected: "an object with master, red, green or blue")
        }
        let unknown = Set(object.keys).subtracting(curveNames).sorted()
        guard unknown.isEmpty else { throw RecipeImportError.unknownKeys(unknown.map { "curves.\($0)" }) }
        var out: [String: Any] = Dictionary(uniqueKeysWithValues: curveNames.map {
            ($0, ["values": ToneCurvePoints.identityValues] as [String: Any])
        })
        for (name, value) in object {
            let field = "curves.\(name)"
            let values: [Any]
            if let array = value as? [Any] {
                values = array
            } else if let wrapped = value as? [String: Any], let array = wrapped["values"] as? [Any], wrapped.count == 1 {
                values = array
            } else {
                throw RecipeImportError.wrongType(field: field, expected: "five numbers")
            }
            guard values.count == 5 else {
                throw RecipeImportError.wrongCount(field: field, expected: 5, actual: values.count)
            }
            out[name] = ["values": try values.map { try number($0, field: field) }]
        }
        return out
    }

    // MARK: - Values

    static func number(_ raw: Any, field: String) throws -> Float {
        // JSONSerialization hands back NSNumber for every number — and for
        // booleans, which would otherwise read as 0 and 1.
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else {
            throw RecipeImportError.wrongType(field: field, expected: "a number")
        }
        let float = value.floatValue
        guard float.isFinite else { throw RecipeImportError.wrongType(field: field, expected: "a finite number") }
        return float
    }

    static func check(_ value: Float, field: String, in range: ClosedRange<Float>) throws {
        guard range.contains(value) else {
            throw RecipeImportError.outOfRange(field: field, value: value, range: describe(range))
        }
    }

    /// Every number in its documented range. Decoding already made the
    /// shape right; this is what keeps `sanitized()` from having anything
    /// to quietly fix.
    static func validate(_ adjustments: LumaAdjustments) throws {
        for slider in LumaAdjustments.sliders {
            try check(adjustments[keyPath: slider.keyPath], field: slider.id, in: slider.range)
        }
        for (band, name) in zip(adjustments.colorMixer.bands, bandNames) {
            try check(band.hue, field: "colorMixer.\(name).hue", in: -1...1)
            try check(band.saturation, field: "colorMixer.\(name).saturation", in: -1...1)
            try check(band.luminance, field: "colorMixer.\(name).luminance", in: -1...1)
        }
        let toning = adjustments.splitToning
        try check(toning.shadowHue, field: "splitToning.shadowHue", in: 0...360)
        try check(toning.highlightHue, field: "splitToning.highlightHue", in: 0...360)
        try check(toning.shadowStrength, field: "splitToning.shadowStrength", in: 0...1)
        try check(toning.highlightStrength, field: "splitToning.highlightStrength", in: 0...1)
        try check(toning.balance, field: "splitToning.balance", in: -1...1)
        let curves = [("master", adjustments.curves.master), ("red", adjustments.curves.red),
                      ("green", adjustments.curves.green), ("blue", adjustments.curves.blue)]
        for (name, curve) in curves {
            for value in curve.values {
                try check(value, field: "curves.\(name)", in: 0...1)
            }
        }
    }

    // MARK: - Helpers

    static func codable<T: Decodable>(_ type: T.Type, from object: [String: Any]) throws -> T {
        do {
            let data = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw RecipeImportError.notAnObject
        }
    }

    static func describe(_ range: ClosedRange<Float>) -> String {
        "\(format(range.lowerBound))…\(format(range.upperBound))"
    }

    static func format(_ value: Float) -> String {
        if value == value.rounded() && abs(value) < 1_000_000 { return String(Int(value)) }
        return String(format: "%.3g", value)
    }
}

// MARK: - The URL

extension RecipeImport {

    /// `luma://apply-recipe` — the door Ari (or any app) opens.
    ///
    /// Two ways to carry the recipe, so a caller can pick by size:
    ///
    /// - `recipe=<JSON>` inline in the query (percent-encoded; a flat
    ///   adjustments object is a few hundred bytes, which every URL opener
    ///   handles).
    /// - `handoff=<id>` naming `PhotoStudioHandoff/<id>.recipe.json` in the
    ///   shared App Group container the Photo Studio handoff already uses,
    ///   for a full recipe with masks that would not fit a URL.
    ///
    /// Plus `intensity` (0…100), `name`, `source` (who sent it), and
    /// `preset` — `1` to keep the recipe under its name in Presets, or a
    /// name to keep it under.
    public static let host = "apply-recipe"

    /// Nil when the URL is not an apply-recipe URL at all; throws when it
    /// is one and the recipe in it is bad.
    public static func incoming(from url: URL) throws -> Incoming? {
        guard url.scheme == "luma", (url.host() ?? "") == host else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value.flatMap { $0.isEmpty ? nil : $0 }
        }

        let source = value("source").map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength)) }
        var incoming: Incoming
        if let json = value("recipe") {
            guard json.utf8.count <= maximumRecipeBytes else { throw RecipeImportError.tooLarge("over \(maximumRecipeBytes / 1000) KB") }
            incoming = try decode(json, source: source)
        } else if let id = value("handoff") {
            guard let data = PhotoStudioHandoff.claimRecipe(id) else { throw RecipeImportError.notJSON }
            incoming = try decode(data, source: source)
        } else {
            throw RecipeImportError.notJSON
        }

        // The query's own fields win over the JSON's envelope: they are
        // what the caller decided last.
        if let text = value("intensity") {
            guard let intensity = Float(text), intensity.isFinite else {
                throw RecipeImportError.wrongType(field: "intensity", expected: "a number")
            }
            try check(intensity, field: "intensity", in: 0...100)
            incoming.intensity = intensity
        }
        if let name = value("name") {
            incoming.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength))
        }
        if let preset = value("preset")?.trimmingCharacters(in: .whitespacesAndNewlines), !preset.isEmpty {
            let flags: Set<String> = ["1", "true", "yes"]
            incoming.presetName = flags.contains(preset.lowercased()) ? incoming.title : String(preset.prefix(maximumNameLength))
        }
        return incoming
    }

    /// Builds the URL a caller opens. Here so the two ends cannot drift,
    /// and so a test can round-trip it.
    public static func url(recipeJSON: String, intensity: Float? = nil, name: String? = nil, source: String? = nil,
                           preset: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = "luma"
        components.host = host
        var items = [URLQueryItem(name: "recipe", value: recipeJSON)]
        if let intensity { items.append(URLQueryItem(name: "intensity", value: format(intensity))) }
        if let name, !name.isEmpty { items.append(URLQueryItem(name: "name", value: name)) }
        if let source, !source.isEmpty { items.append(URLQueryItem(name: "source", value: source)) }
        if let preset, !preset.isEmpty { items.append(URLQueryItem(name: "preset", value: preset)) }
        components.queryItems = items
        return components.url
    }
}
