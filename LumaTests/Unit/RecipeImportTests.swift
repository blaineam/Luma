//
//  RecipeImportTests.swift
//  LumaTests
//
//  Recipes coming in from outside: both documented shapes, the friendlier
//  spellings, every refusal naming its field, the URL both ways, and the
//  inbox handing one recipe to one card, once.
//

import XCTest
@testable import Luma

final class RecipeImportTests: XCTestCase {

    // MARK: - Shapes

    func testBareAdjustmentsDecode() throws {
        let incoming = try RecipeImport.decode(#"{"exposure": 0.2, "warmth": -0.1, "grain": 0.3, "blackAndWhite": true}"#)
        XCTAssertEqual(incoming.recipe.base.exposure, 0.2, accuracy: 1e-6)
        XCTAssertEqual(incoming.recipe.base.warmth, -0.1, accuracy: 1e-6)
        XCTAssertEqual(incoming.recipe.base.grain, 0.3, accuracy: 1e-6)
        XCTAssertTrue(incoming.recipe.base.blackAndWhite)
        XCTAssertEqual(incoming.recipe.base.contrast, 0, "a missing slider is untouched")
        XCTAssertEqual(incoming.intensity, 100)
        XCTAssertNil(incoming.name)
        XCTAssertTrue(incoming.recipe.geometry.isIdentity)
        XCTAssertTrue(incoming.recipe.layers.isEmpty)
    }

    func testFullRecipeDecodes_asExported() throws {
        var base = LumaAdjustments()
        base.contrast = 0.4
        base.splitToning.shadowHue = 210
        base.splitToning.shadowStrength = 0.3
        base.colorMixer[.blue].saturation = -0.5
        base.curves.master = ToneCurvePoints(values: [0, 0.2, 0.5, 0.8, 1])
        let data = try JSONEncoder().encode(LumaRecipe(base: base))

        let incoming = try RecipeImport.decode(data)
        XCTAssertEqual(incoming.recipe.base, base, "Luma's own export reads back exactly")
    }

    func testBareAdjustmentsJSONExport_readsBack() throws {
        var adjustments = LumaAdjustments()
        adjustments.vibrance = 0.25
        adjustments.vignette = -0.3
        let json = try XCTUnwrap(adjustments.toJSONString())
        XCTAssertEqual(try RecipeImport.decode(json).recipe.base, adjustments)
    }

    func testEnvelope_intensityAndName() throws {
        let incoming = try RecipeImport.decode(#"{"name": " Moody Film ", "intensity": 60, "contrast": 0.3}"#, source: "Ari")
        XCTAssertEqual(incoming.name, "Moody Film")
        XCTAssertEqual(incoming.intensity, 60)
        XCTAssertEqual(incoming.title, "Moody Film")
        XCTAssertEqual(RecipeImport.Incoming(recipe: incoming.recipe, source: "Ari").title, "Recipe from Ari")
    }

    func testColorMixer_keyedByBandName() throws {
        let incoming = try RecipeImport.decode(#"{"colorMixer": {"blue": {"saturation": -0.4}, "orange": {"luminance": 0.2, "hue": 0.1}}}"#)
        let mixer = incoming.recipe.base.colorMixer
        XCTAssertEqual(mixer[.blue].saturation, -0.4, accuracy: 1e-6)
        XCTAssertEqual(mixer[.orange].luminance, 0.2, accuracy: 1e-6)
        XCTAssertEqual(mixer[.orange].hue, 0.1, accuracy: 1e-6)
        XCTAssertTrue(mixer[.red].isIdentity)
        XCTAssertEqual(mixer.bands.count, 8)
    }

    func testColorMixer_eightBandArray() throws {
        let bands = (0..<8).map { #"{"hue": 0, "saturation": \#(Float($0) / 10), "luminance": 0}"# }.joined(separator: ",")
        let incoming = try RecipeImport.decode(#"{"colorMixer": [\#(bands)]}"#)
        XCTAssertEqual(incoming.recipe.base.colorMixer[.magenta].saturation, 0.7, accuracy: 1e-6)
    }

    func testCurves_fiveNumbers() throws {
        let incoming = try RecipeImport.decode(#"{"curves": {"master": [0, 0.22, 0.5, 0.78, 1], "red": {"values": [0, 0.25, 0.5, 0.75, 0.9]}}}"#)
        XCTAssertEqual(incoming.recipe.base.curves.master.values, [0, 0.22, 0.5, 0.78, 1])
        XCTAssertEqual(incoming.recipe.base.curves.red.values[4], 0.9, accuracy: 1e-6)
        XCTAssertTrue(incoming.recipe.base.curves.green.isIdentity)
    }

    // MARK: - Refusals

    private func refusal(_ json: String) -> RecipeImportError? {
        do {
            _ = try RecipeImport.decode(json)
            return nil
        } catch let error as RecipeImportError {
            return error
        } catch {
            return nil
        }
    }

    func testOutOfRange_namesFieldAndRange() {
        XCTAssertEqual(refusal(#"{"contrast": 1.4}"#), .outOfRange(field: "contrast", value: 1.4, range: "-1…1"))
        XCTAssertEqual(refusal(#"{"grain": -0.2}"#), .outOfRange(field: "grain", value: -0.2, range: "0…1"))
        XCTAssertEqual(refusal(#"{"splitToning": {"shadowHue": 400, "shadowStrength": 0.2}}"#),
                       .outOfRange(field: "splitToning.shadowHue", value: 400, range: "0…360"))
        XCTAssertEqual(refusal(#"{"colorMixer": {"red": {"hue": 2}}}"#),
                       .outOfRange(field: "colorMixer.red.hue", value: 2, range: "-1…1"))
        XCTAssertEqual(refusal(#"{"curves": {"master": [0, 0.25, 0.5, 0.75, 1.5]}}"#),
                       .outOfRange(field: "curves.master", value: 1.5, range: "0…1"))
        XCTAssertEqual(refusal(#"{"intensity": 140, "contrast": 0.1}"#),
                       .outOfRange(field: "intensity", value: 140, range: "0…100"))
        XCTAssertEqual(RecipeImportError.outOfRange(field: "contrast", value: 1.4, range: "-1…1").errorDescription,
                       "contrast is 1.4, outside its range of -1…1.")
    }

    func testUnknownKeys_areRefusedWithTheList() {
        XCTAssertEqual(refusal(#"{"saturaton": 0.2, "exposure": 0.1}"#), .unknownKeys(["saturaton"]))
        XCTAssertEqual(refusal(#"{"colorMixer": {"teal": {"hue": 0.1}}}"#), .unknownKeys(["colorMixer.teal"]))
        XCTAssertEqual(refusal(#"{"base": {"exposure": 0.1}, "masks": []}"#), .unknownKeys(["masks"]))
        let text = RecipeImportError.unknownKeys(["saturaton"]).errorDescription ?? ""
        XCTAssertTrue(text.contains("saturaton"))
        XCTAssertTrue(text.contains("saturation"), "the refusal lists what Luma does have")
    }

    func testWrongShapes_areRefused() {
        XCTAssertEqual(refusal("not json"), .notJSON)
        XCTAssertEqual(refusal("[1, 2]"), .notAnObject)
        XCTAssertEqual(refusal(#"{"exposure": "bright"}"#), .wrongType(field: "exposure", expected: "a number"))
        XCTAssertEqual(refusal(#"{"exposure": true}"#), .wrongType(field: "exposure", expected: "a number"))
        XCTAssertEqual(refusal(#"{"curves": {"master": [0, 1]}}"#), .wrongCount(field: "curves.master", expected: 5, actual: 2))
        XCTAssertEqual(refusal(#"{"colorMixer": [{"hue": 0}]}"#), .wrongCount(field: "colorMixer", expected: 8, actual: 1))
        XCTAssertEqual(refusal(#"{"blackAndWhite": "yes"}"#), .wrongType(field: "blackAndWhite", expected: "true or false"))
    }

    func testIdentityRecipe_isRefused() {
        XCTAssertEqual(refusal("{}"), .nothingToApply)
        XCTAssertEqual(refusal(#"{"exposure": 0, "name": "Nothing"}"#), .nothingToApply)
    }

    // MARK: - The URL

    func testURL_roundTrips() throws {
        let json = #"{"exposure": 0.2, "warmth": -0.15}"#
        let url = try XCTUnwrap(RecipeImport.url(recipeJSON: json, intensity: 80, name: "Golden Hour", source: "Ari"))
        XCTAssertEqual(url.scheme, "luma")
        XCTAssertEqual(url.host(), "apply-recipe")

        let incoming = try XCTUnwrap(try RecipeImport.incoming(from: url))
        XCTAssertEqual(incoming.recipe.base.exposure, 0.2, accuracy: 1e-6)
        XCTAssertEqual(incoming.recipe.base.warmth, -0.15, accuracy: 1e-6)
        XCTAssertEqual(incoming.intensity, 80)
        XCTAssertEqual(incoming.name, "Golden Hour")
        XCTAssertEqual(incoming.source, "Ari")
    }

    func testURL_presetFlagAndName() throws {
        let json = #"{"exposure": 0.2}"#
        let flagged = try XCTUnwrap(try RecipeImport.incoming(from: XCTUnwrap(RecipeImport.url(recipeJSON: json, name: "Golden Hour", preset: "1"))))
        XCTAssertEqual(flagged.presetName, "Golden Hour", "preset=1 keeps it under the recipe's own title")
        let named = try XCTUnwrap(try RecipeImport.incoming(from: XCTUnwrap(RecipeImport.url(recipeJSON: json, preset: "Mine"))))
        XCTAssertEqual(named.presetName, "Mine")
        let plain = try XCTUnwrap(try RecipeImport.incoming(from: XCTUnwrap(RecipeImport.url(recipeJSON: json))))
        XCTAssertNil(plain.presetName)
    }

    @MainActor
    func testInbox_keepsAPresetWhenAsked() throws {
        for preset in PresetStore.all() { PresetStore.delete(preset.id) }
        defer { for preset in PresetStore.all() { PresetStore.delete(preset.id) } }
        let inbox = RecipeInbox()
        inbox.receive(try XCTUnwrap(RecipeImport.url(recipeJSON: #"{"exposure": 0.2, "name": "Kept"}"#, source: "Ari", preset: "1")))
        XCTAssertEqual(PresetStore.all().map(\.name), ["Kept"])
        XCTAssertEqual(PresetStore.all().first?.recipe.base.exposure ?? 0, 0.2, accuracy: 1e-6)
        XCTAssertNotNil(inbox.pending, "kept and still delivered to a card")
    }

    func testURL_otherRoutesAreNotOurs() throws {
        XCTAssertNil(try RecipeImport.incoming(from: URL(string: "luma://photo-studio-return?handoff=abc")!))
        XCTAssertNil(try RecipeImport.incoming(from: URL(string: "ari://apply-recipe?recipe=%7B%7D")!))
    }

    func testURL_badRecipeThrows() {
        let url = URL(string: "luma://apply-recipe?recipe=%7B%22contrast%22%3A%203%7D")!
        XCTAssertThrowsError(try RecipeImport.incoming(from: url)) { error in
            XCTAssertEqual(error as? RecipeImportError, .outOfRange(field: "contrast", value: 3, range: "-1…1"))
        }
        XCTAssertThrowsError(try RecipeImport.incoming(from: URL(string: "luma://apply-recipe")!)) { error in
            XCTAssertEqual(error as? RecipeImportError, .notJSON)
        }
    }

    func testURL_handoffReadsTheSharedContainerOnce() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecipeImportTests-\(UUID().uuidString)", isDirectory: true)
        let folder = container.appendingPathComponent("PhotoStudioHandoff", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        PhotoStudioHandoff.containerOverride = container
        defer {
            PhotoStudioHandoff.containerOverride = nil
            try? FileManager.default.removeItem(at: container)
        }
        let id = "0123456789abcdef"
        let file = folder.appendingPathComponent("\(id).recipe.json")
        try Data(#"{"name": "From a file", "shadows": 0.3}"#.utf8).write(to: file)

        let url = URL(string: "luma://apply-recipe?handoff=\(id)&source=Ari")!
        let incoming = try XCTUnwrap(try RecipeImport.incoming(from: url))
        XCTAssertEqual(incoming.recipe.base.shadows, 0.3, accuracy: 1e-6)
        XCTAssertEqual(incoming.name, "From a file")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "read once, then removed")
        XCTAssertThrowsError(try RecipeImport.incoming(from: url), "a second open finds nothing")
        XCTAssertThrowsError(try RecipeImport.incoming(from: URL(string: "luma://apply-recipe?handoff=../etc")!))
    }

    // MARK: - The inbox

    @MainActor
    func testInbox_handsOneRecipeToOneCardOnce() throws {
        let inbox = RecipeInbox()
        let url = try XCTUnwrap(RecipeImport.url(recipeJSON: #"{"exposure": 0.5}"#, name: "Bright"))
        XCTAssertTrue(inbox.receive(url))
        XCTAssertNotNil(inbox.pending)
        XCTAssertNil(inbox.delivery)

        let card = UUID()
        let other = UUID()
        inbox.assign(to: card)
        XCTAssertNil(inbox.pending)
        XCTAssertNil(inbox.take(for: other), "another card cannot take it")
        let taken = try XCTUnwrap(inbox.take(for: card))
        XCTAssertEqual(taken.name, "Bright")
        XCTAssertNil(inbox.take(for: card), "taken once")
        XCTAssertNil(inbox.failure)
    }

    @MainActor
    func testInbox_badURLSetsFailure_andIsStillOurs() {
        let inbox = RecipeInbox()
        XCTAssertTrue(inbox.receive(URL(string: "luma://apply-recipe?recipe=%7B%22contrast%22%3A%203%7D")!))
        XCTAssertNil(inbox.pending)
        XCTAssertEqual(inbox.failure, "contrast is 3, outside its range of -1…1.")
        XCTAssertFalse(inbox.receive(URL(string: "luma://photo-studio-return?handoff=abc")!))
    }

    @MainActor
    func testInbox_newerArrivalReplacesWaiting() throws {
        let inbox = RecipeInbox()
        inbox.receive(try XCTUnwrap(RecipeImport.url(recipeJSON: #"{"exposure": 0.5}"#, name: "First")))
        inbox.assign(to: UUID())
        inbox.receive(try XCTUnwrap(RecipeImport.url(recipeJSON: #"{"exposure": 0.1}"#, name: "Second")))
        XCTAssertNil(inbox.delivery, "the earlier delivery is withdrawn")
        XCTAssertEqual(inbox.pending?.name, "Second")
    }

    // MARK: - Hostile input

    func testOversizedRecipeIsRefused() {
        let padding = String(repeating: "a", count: RecipeImport.maximumRecipeBytes)
        XCTAssertThrowsError(try RecipeImport.decode(#"{"exposure": 0.2, "name": ""# + padding + #""}"#)) {
            guard case RecipeImportError.tooLarge = $0 else { return XCTFail("\($0)") }
        }
    }

    func testTooManyLayersAreRefused() {
        let layers = Array(repeating: MaskedLayer(mask: LumaMask(kind: .linearGradient)), count: RecipeImport.maximumLayers + 1)
        var recipe = LumaRecipe(); recipe.base.exposure = 0.2; recipe.layers = layers
        let data = try! JSONEncoder().encode(recipe)
        XCTAssertThrowsError(try RecipeImport.decode(data)) {
            guard case RecipeImportError.tooLarge = $0 else { return XCTFail("\($0)") }
        }
    }

    func testNameIsCapped() throws {
        let long = String(repeating: "x", count: 500)
        let incoming = try RecipeImport.decode(#"{"exposure": 0.2, "name": ""# + long + #""}"#)
        XCTAssertEqual(incoming.name?.count, RecipeImport.maximumNameLength)
    }

    func testSourceIsCapped() throws {
        let json = #"{"exposure": 0.2}"#
        let long = String(repeating: "s", count: 5000)
        var components = URLComponents(string: "luma://apply-recipe")!
        components.queryItems = [URLQueryItem(name: "recipe", value: json), URLQueryItem(name: "source", value: long)]
        let incoming = try XCTUnwrap(try RecipeImport.incoming(from: try XCTUnwrap(components.url)))
        XCTAssertEqual(incoming.source?.count, RecipeImport.maximumNameLength)
    }

    func testUnknownKeyErrorDoesNotEchoUnboundedText() {
        let keys = (0..<50).map { String(repeating: "k", count: 500) + "\($0)" }
        let text = RecipeImportError.unknownKeys(keys).errorDescription ?? ""
        XCTAssertLessThan(text.count, 1500)
    }
}
