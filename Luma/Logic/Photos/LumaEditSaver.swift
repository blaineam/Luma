//
//  LumaEditSaver.swift
//  Luma
//
//  One place that knows how a Luma edit reaches the photo library, so the
//  card, the batch Save and the App Intents all write the same thing.
//
//  Editing in place goes through `PHContentEditingOutput`, which renders
//  from the untouched original every time and stores the recipe alongside
//  it. Re-saving at a different intensity therefore never stacks an edit on
//  an edit — it re-renders the original with new numbers.
//

import Foundation
import Photos
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "EditSaver")

enum LumaEditSaver {

    /// Key the recipe is mirrored under in Luma's own encrypted metadata
    /// store. `PHAdjustmentData` is the canonical copy — this one exists so
    /// the "previous edits" list can show the sliders without asking Photos
    /// for a content-editing session per thumbnail.
    static let adjustmentsMetadataKey = "LumaAdjustments"
    /// Version-3 mirror: the whole recipe, including masked layers.
    static let recipeMetadataKey = "LumaRecipe"

    /// Saves one style edit. `updateOriginals` chooses between editing the
    /// photo in place (non-destructive, revertible, re-editable) and adding a
    /// new photo to the Luma Edits album.
    ///
    /// This is the single commit point for the free-tier edit allowance: the card, the batch Save and the
    /// in-app paths all arrive here. A photo counts only when an edit is committed to the library, never for
    /// opening the editor. A capped free person editing a NEW photo gets the paywall and a refusal; the
    /// in-progress edit stays in the results model untouched, so nothing is lost.
    static func save(_ style: PhotoStyle,
                     updateOriginals: Bool,
                     completion: @escaping (Bool, Error?) -> Void) {
        guard let assetId = style.assetId else {
            performSave(style, updateOriginals: updateOriginals, completion: completion)
            return
        }
        // The gate is main-actor state; saves usually start on a background queue. The photo is counted here
        // (reserved) so a batch cannot overshoot the cap; saving the same photo again is free.
        DispatchQueue.main.async {
            guard LumaGate.shared.requireEdit(photoID: assetId) else {
                completion(false, LumaEditLimitError())
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                performSave(style, updateOriginals: updateOriginals, completion: completion)
            }
        }
    }

    private static func performSave(_ style: PhotoStyle,
                                    updateOriginals: Bool,
                                    completion: @escaping (Bool, Error?) -> Void) {
        #if DEBUG
        // UI tests: the outcome a test asked for, without the library.
        if UITestMode.isActive {
            let fails = UITestMode.failsSaves
            DispatchQueue.global(qos: .utility).async {
                completion(!fails, fails ? UITestFixtures.saveError : nil)
            }
            return
        }
        #endif
        guard let assetId = style.assetId, let asset = PhotoLibraryManager.shared.asset(id: assetId) else {
            completion(false, LumaPhotoEditorError.notEditable)
            return
        }

        let styleCloudId = PhotoLibraryManager.shared.localId2CloudId([style.refId ?? ""]).first ?? ""
        let payload = LumaEditPayload(recipe: style.recipe,
                                      styleIdentifier: styleCloudId.isEmpty ? nil : styleCloudId,
                                      styleTitle: ImageManager.styleMetadata(folderName: "refs")[style.refId ?? ""]?.title,
                                      intensity: style.intensity)

        // A photo that came back from Ari is what gets developed, not the
        // library original it started as.
        let returned = StudioSource.load(for: style.id)

        if updateOriginals {
            LumaPhotoEditor.apply(payload, to: asset, replacingBase: returned) { result in
                switch result {
                case .success:
                    writeMetadata(payload, for: asset, originalAssetId: nil)
                    PhotoLibraryManager.shared.addPhotoToAlbum(asset: asset, albumName: PhotoLibraryManager.editsAlbumName) { _ in }
                    completion(true, nil)
                case .failure(let error):
                    LumaDiagnostics.log("app: in-place save failed — \(error.localizedDescription)")
                    completion(false, error)
                }
            }
            return
        }

        // Copy path: render the original at full resolution and add a new
        // asset. The recipe still rides along so the copy can be reopened.
        guard let original = returned ?? PhotoLibraryManager.shared.fetchOriginal(for: asset) else {
            LumaDiagnostics.log("app: could not fetch the original for the copy path")
            completion(false, LumaPhotoEditorError.inputUnavailable)
            return
        }
        guard let rendered = LumaRenderer.shared.render(payload.effectiveRecipe, on: original, masks: MaskCache()) else {
            LumaDiagnostics.log("app: render failed on the copy path (\(Int(original.size.width))x\(Int(original.size.height)))")
            completion(false, LumaPhotoEditorError.renderFailed)
            return
        }
        let originalCloudId = PhotoLibraryManager.shared.localId2CloudId([assetId]).first
        PhotoLibraryManager.shared.saveImageToAlbum(image: rendered) { success, error, identifier in
            if success, let identifier, let created = PhotoLibraryManager.shared.asset(id: identifier) {
                writeMetadata(payload, for: created, originalAssetId: originalCloudId)
            } else {
                LumaDiagnostics.log("app: adding the copy to the album failed — \(error?.localizedDescription ?? "no error given")")
            }
            completion(success, error)
        }
    }

    /// Mirrors the recipe into Luma's metadata store, alongside the style and
    /// original-asset links the previous-edits list already relies on.
    static func writeMetadata(_ payload: LumaEditPayload, for asset: PHAsset, originalAssetId: String?) {
        PhotoLibraryManager.shared.addExifMetadata(to: asset, metadata: metadata(for: payload, originalAssetId: originalAssetId))
    }

    /// The mirror entry for one edit — what `writeMetadata` stores and
    /// `recipe(from:)` reads back.
    static func metadata(for payload: LumaEditPayload, originalAssetId: String?) -> [String: Any] {
        var metadata: [String: Any] = [
            "LumaStyleAssetId": payload.styleIdentifier ?? "",
            "LumaIntensity": String(payload.intensity),
            "LumaOriginalAssetId": originalAssetId ?? "",
        ]
        if let encoded = try? JSONEncoder().encode(payload.recipe),
           let json = String(data: encoded, encoding: .utf8) {
            metadata[recipeMetadataKey] = json
        }
        return metadata
    }

    /// Reads a recipe back out of Luma's metadata store, accepting the
    /// version-2 mirror (bare adjustments, no layers) as well.
    static func recipe(from metadata: [String: Any]) -> LumaRecipe? {
        if let json = metadata[recipeMetadataKey] as? String,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(LumaRecipe.self, from: data),
           decoded.isWithinStoredLimits {
            return decoded.sanitized()
        }
        if let json = metadata[adjustmentsMetadataKey] as? String,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(LumaAdjustments.self, from: data) {
            return LumaRecipe(base: decoded.sanitized())
        }
        return nil
    }
}
