//
//  PresetStore.swift
//  Luma
//
//  Saved looks, and the clipboard for moving one edit onto another photo.
//
//  A style is a *photo* Luma fits a look from. A preset is the look itself —
//  the sliders, already decided. Both live in the shared App Group container
//  so the Photos extension has them too.
//

import Foundation
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Presets")

/// A named recipe.
struct LumaPreset: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var recipe: LumaRecipe
    var createdAt: Date

    init(name: String, recipe: LumaRecipe, id: UUID = UUID(), createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.recipe = recipe
        self.createdAt = createdAt
    }
}

enum PresetStore {

    private static let fileName = "presets.json"
    private static let lock = NSLock()
    static let maximumPresets = 500

    private static var fileURL: URL {
        LumaStorage.root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    static func all() -> [LumaPreset] {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // A preset file that cannot be read is not worth crashing over, and
        // not worth deleting either — a later build may understand it.
        guard let presets = try? decoder.decode([LumaPreset].self, from: data) else {
            logger.error("Preset file present but undecodable")
            return []
        }
        return presets.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    static func save(name: String, recipe: LumaRecipe) -> LumaPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var presets = all()
        // `luma://apply-recipe?preset=` can reach here from any app, so the
        // list is bounded: replacing a name is fine, growing past the cap
        // is not.
        let replacing = presets.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        guard replacing || presets.count < maximumPresets else { return nil }
        // Saving over a name replaces it rather than making a second entry
        // with the same label, which nobody can tell apart afterwards.
        let preset = LumaPreset(name: trimmed, recipe: recipe.sanitized())
        presets.removeAll { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        presets.append(preset)
        write(presets)
        return preset
    }

    static func delete(_ id: UUID) {
        write(all().filter { $0.id != id })
    }

    static func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var presets = all()
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[index].name = trimmed
        write(presets)
    }

    private static func write(_ presets: [LumaPreset]) {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(presets) else { return }
        let url = fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

/// One recipe, held aside to put on another photo.
///
/// Deliberately not `UIPasteboard`: a look is not something the user wants
/// to lose because they copied a phone number in between, and it should
/// reach the Photos extension, which has its own pasteboard rules.
enum RecipeClipboard {

    private static let fileName = "clipboard.json"

    private static var fileURL: URL {
        LumaStorage.root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    static func copy(_ recipe: LumaRecipe) {
        guard let data = try? JSONEncoder().encode(recipe.sanitized()) else { return }
        let url = fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func paste() -> LumaRecipe? {
        guard let data = try? Data(contentsOf: fileURL),
              let recipe = try? JSONDecoder().decode(LumaRecipe.self, from: data) else { return nil }
        guard recipe.isWithinStoredLimits else { return nil }
        return recipe.sanitized()
    }

    static var hasContent: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
