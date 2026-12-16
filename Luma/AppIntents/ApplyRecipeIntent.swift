//
//  ApplyRecipeIntent.swift
//  Luma
//
//  Recipes coming in — the other half of the export menu.
//
//  "Apply Style" fits a look from a reference photo. These three take the
//  look already decided, as JSON (see docs-recipe-intent.md): the same
//  sliders the editor shows, written by a Shortcut, by hand, or by Ari
//  from a sentence.
//
//  - Apply Recipe renders a photo through the recipe and returns the file,
//    the way Apply Style does, and can keep the recipe as a preset.
//  - Save Recipe as Preset keeps it without rendering anything.
//  - Edit Recipe in Luma opens the editor on the current card with the
//    recipe live on the sliders — the same door `luma://apply-recipe` uses.
//

import AppIntents
import SwiftUI
import UIKit

struct ApplyRecipeIntent: AppIntent, ProgressReportingIntent, ForegroundContinuableIntent {
    static let title: LocalizedStringResource = "Apply Recipe"
    static let description = IntentDescription(
        "Develops a photo with a Luma recipe — the sliders as JSON — and returns the edited image. Leave Photo empty to develop your most recent photo.",
        categoryName: "Editing",
        resultValueName: "Developed Photo"
    )

    @Parameter(
        title: "Photo",
        description: "The photo to develop — a photo from your library or an image file. Leave empty to use your most recent photo.",
        supportedContentTypes: [.image]
    )
    var photo: IntentFile?

    @Parameter(
        title: "Recipe",
        description: "Luma recipe JSON: an object of sliders such as {\"exposure\": 0.2, \"warmth\": -0.1}, or a full recipe exported from Luma. Sliders are -1 to 1 (0 to 1 for sharpness, definition, noise reduction, defringe and grain).",
        inputOptions: String.IntentInputOptions(multiline: true)
    )
    var recipe: String

    @Parameter(
        title: "Intensity",
        description: "How much of the recipe to apply, 0 to 100. Leave empty for all of it.",
        inclusiveRange: (0, 100)
    )
    var intensity: Double?

    @Parameter(
        title: "Save as Preset",
        description: "Also keep the recipe under this name in the editor's Presets. Leave empty to apply it without saving."
    )
    var presetName: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Develop \(\.$photo) with recipe \(\.$recipe)") {
            \.$intensity
            \.$presetName
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog & ShowsSnippetView {
        // Miller Suite gate (recipe import): an intent is a programmatic way in, so it checks the same entitlement.
        try await LumaSuite.shared.requireForIntent(.recipeImport)
        let pipeline = EditPipelineProvider.make()
        progress.totalUnitCount = 4

        // 1) The recipe first: a bad one should fail before any photo is
        //    fetched or confirmed, with the field named.
        let incoming = try Self.decode(recipe, intensity: intensity)
        progress.completedUnitCount = 1

        // 2) The photo, by the same ladder as Apply Style: explicit, else
        //    the latest behind a confirmation, else continue in the app —
        //    where the recipe waits for the photo picked there.
        let inputFile: IntentFile
        switch await ApplyStyleIntent.resolvePhotoSource(provided: photo, provider: LatestPhotoProviderFactory.make()) {
        case .provided(let file):
            inputFile = file
        case .latest(let latest):
            try await IntentConfirmerFactory.make().confirmLatestPhoto(
                for: self,
                message: String(localized: "Develop your latest photo with \(incoming.title)?"),
                thumbnailData: latest.thumbnailData
            )
            inputFile = IntentFile(data: latest.data, filename: latest.filename)
        case .openApp:
            throw needsToContinueInForegroundError(
                IntentDialog("Luma can't reach your photos from here. Pick a photo in the app and the recipe will be applied to it.")
            ) {
                RecipeInbox.shared.stage(incoming)
                EditPickerRouter.shared.requestEditPicker(styleID: nil)
            }
        }
        // Free-tier edit allowance: a new photo past the monthly cap needs a plan. Same rule as the editor.
        let editPhotoID = try await LumaSuite.shared.requireEditForIntent(photoData: inputFile.data)
        guard let edit = IntentImageNormalizer.normalizedImage(from: inputFile.data) else {
            throw EditPipelineError.invalidImage
        }
        progress.completedUnitCount = 2

        // 3) Render. The recipe's framing is left out: a crop written for
        //    some other photo is not this photo's crop.
        var rendered = incoming.recipe
        rendered.geometry = LumaGeometry()
        let developed = try pipeline.render(recipe: rendered.scaled(by: incoming.intensity / 100), on: edit)
        guard let jpeg = developed.jpegData(compressionQuality: 0.95) else {
            throw EditPipelineError.developFailed
        }
        let baseName = (inputFile.filename as NSString).deletingPathExtension
        let filename = "\(baseName.isEmpty ? "Photo" : baseName) (Luma).jpg"
        let file = IntentFile(data: jpeg, filename: filename, type: .jpeg)
        progress.completedUnitCount = 3

        // 4) Keep it, show it. Saved to Photos for the same reason Apply
        //    Style saves: a bare Siri invocation has nowhere to put a
        //    returned file.
        if let presetName {
            Self.savePreset(named: presetName, recipe: incoming.recipe)
        }
        try await EditedPhotoSaverFactory.make().save(jpegData: jpeg, filename: filename)
        await LumaSuite.shared.recordEditFromIntent(photoID: editPhotoID)
        progress.completedUnitCount = 4

        return .result(
            value: file,
            dialog: IntentDialog("\(Self.savedDialogMessage(title: incoming.title, presetName: presetName))"),
            view: LatestPhotoSnippetView(thumbnailData: ApplyStyleIntent.snippetThumbnailData(from: developed))
        )
    }

    /// Decodes the JSON, with the intent's own Intensity winning over any
    /// in the JSON. Errors arrive as `RecipeImportError`, whose text names
    /// the field.
    static func decode(_ json: String, intensity: Double?) throws -> RecipeImport.Incoming {
        var incoming: RecipeImport.Incoming
        do {
            incoming = try RecipeImport.decode(json, source: "Shortcuts")
        } catch let error as RecipeImportError {
            throw RecipeIntentError.badRecipe(error.localizedDescription)
        }
        if let intensity { incoming.intensity = Float(intensity) }
        return incoming
    }

    /// Keeps a recipe as a preset, without its framing — the same rule as
    /// the editor's own Save as Preset.
    @discardableResult
    static func savePreset(named name: String, recipe: LumaRecipe) -> LumaPreset? {
        var travelling = recipe
        travelling.geometry = LumaGeometry()
        return PresetStore.save(name: name, recipe: travelling)
    }

    static func savedDialogMessage(title: String, presetName: String?) -> String {
        if let presetName, !presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "Developed with \(title), saved to your Photos, and kept as the preset \(presetName).")
        }
        return String(localized: "Developed with \(title) and saved to your Photos.")
    }
}

// MARK: - Save Recipe as Preset

struct SaveRecipePresetIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Recipe as Preset"
    static let description = IntentDescription(
        "Keeps a Luma recipe — the sliders as JSON — under a name, so it appears in the editor's Presets.",
        categoryName: "Editing"
    )

    @Parameter(title: "Name", description: "What the preset is called in the editor. Saving over an existing name replaces it.")
    var name: String

    @Parameter(
        title: "Recipe",
        description: "Luma recipe JSON: an object of sliders such as {\"exposure\": 0.2, \"warmth\": -0.1}, or a full recipe exported from Luma. Sliders are -1 to 1 (0 to 1 for sharpness, definition, noise reduction, defringe and grain).",
        inputOptions: String.IntentInputOptions(multiline: true)
    )
    var recipe: String

    static var parameterSummary: some ParameterSummary {
        Summary("Save recipe \(\.$recipe) as \(\.$name)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        try await LumaSuite.shared.requireForIntent(.presets)
        let incoming = try ApplyRecipeIntent.decode(recipe, intensity: nil)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RecipeIntentError.emptyName }
        guard let preset = ApplyRecipeIntent.savePreset(named: trimmed, recipe: incoming.recipe) else {
            throw RecipeIntentError.emptyName
        }
        let count = preset.recipe.base.changedSliderCount
        let message = String(localized: "Saved \(preset.name) to your Presets (\(count) sliders).")
        return .result(value: preset.name, dialog: IntentDialog("\(message)"))
    }
}

// MARK: - Edit Recipe in Luma

struct EditRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Edit Recipe in Luma"
    static let description = IntentDescription(
        "Opens Luma's editor on the photo you are working on with the recipe applied, every slider live. With no photo open, Luma asks you to pick one.",
        categoryName: "Editing"
    )
    static let openAppWhenRun = true

    @Parameter(
        title: "Recipe",
        description: "Luma recipe JSON: an object of sliders such as {\"exposure\": 0.2, \"warmth\": -0.1}, or a full recipe exported from Luma. Sliders are -1 to 1 (0 to 1 for sharpness, definition, noise reduction, defringe and grain).",
        inputOptions: String.IntentInputOptions(multiline: true)
    )
    var recipe: String

    @Parameter(title: "Name", description: "What the editor calls this look. Optional.")
    var name: String?

    @Parameter(
        title: "Intensity",
        description: "How much of the recipe to apply, 0 to 100. Leave empty for all of it.",
        inclusiveRange: (0, 100)
    )
    var intensity: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("Edit recipe \(\.$recipe) in Luma") {
            \.$name
            \.$intensity
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await LumaSuite.shared.requireForIntent(.recipeImport)
        var incoming = try ApplyRecipeIntent.decode(recipe, intensity: intensity)
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            incoming.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        RecipeInbox.shared.stage(incoming)
        return .result()
    }
}

// MARK: - Errors

enum RecipeIntentError: Error, CustomLocalizedStringResourceConvertible {
    case badRecipe(String)
    case emptyName

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .badRecipe(let reason):
            return "Luma couldn't read the recipe. \(reason)"
        case .emptyName:
            return "Give the preset a name."
        }
    }
}
