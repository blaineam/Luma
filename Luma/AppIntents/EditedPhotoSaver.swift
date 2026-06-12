//
//  EditedPhotoSaver.swift
//  Luma
//
//  Persists intent-developed photos into the user's photo library.
//
//  Why this exists (QA: luma.intents.siri-phrase silent no-op, build 11):
//  Apply Style used to end with `return .result(value: file)` only. Shortcuts
//  hands that IntentFile to the next action, but a bare Siri voice invocation
//  has no next action — Siri silently discards a value-only result, so the
//  whole edit completed invisibly: nothing saved, nothing shown. The intent
//  now saves the developed photo to the library through this saver (add-only
//  authorization) and returns a dialog + snippet, so there is always
//  observable output. Save failures THROW — never a silent success.
//

import Photos
import UIKit

/// Abstraction over "save the developed photo to the photo library" so the
/// intent tests can mock it (no Photos entitlement in the test host).
protocol EditedPhotoSaving {
    /// Saves the JPEG to the photo library, returning the new asset's local
    /// identifier when available. Throws `EditPipelineError.saveAccessDenied`
    /// or `.saveFailed` — never fails silently.
    @discardableResult
    func save(jpegData: Data, filename: String) async throws -> String?
}

/// Production implementation backed by PhotoKit.
///
/// Authorization: the *save* only needs add-only access (which full or
/// limited library access also satisfies). Album placement ("Luma Edits",
/// matching the in-app flow) additionally needs full read-write access, so it
/// is strictly best-effort — the photo always lands in the library first.
final class PhotoKitEditedPhotoSaver: EditedPhotoSaving {
    /// Same album the in-app flow saves into (PhotoLibraryManager.albumName).
    static let albumName = "Luma Edits"

    func save(jpegData: Data, filename: String) async throws -> String? {
        try await Self.ensureAddOnlyAuthorization(
            status: PHPhotoLibrary.authorizationStatus(for: .addOnly),
            request: { await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
        )

        // Album operations require full read-write access; with add-only or
        // limited access the creation request alone must succeed.
        let canUseAlbum = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        let existingAlbum = canUseAlbum ? Self.fetchAlbum() : nil

        var localIdentifier: String?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let creation = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = filename
                creation.addResource(with: .photo, data: jpegData, options: options)
                localIdentifier = creation.placeholderForCreatedAsset?.localIdentifier

                guard canUseAlbum, let placeholder = creation.placeholderForCreatedAsset else { return }
                if let existingAlbum {
                    PHAssetCollectionChangeRequest(for: existingAlbum)?
                        .addAssets([placeholder] as NSArray)
                } else {
                    PHAssetCollectionChangeRequest
                        .creationRequestForAssetCollection(withTitle: Self.albumName)
                        .addAssets([placeholder] as NSArray)
                }
            }
        } catch {
            throw EditPipelineError.saveFailed(error.localizedDescription)
        }
        return localIdentifier
    }

    /// Pure authorization ladder, separated from `save` so tests can drive it
    /// with every PHAuthorizationStatus without touching PhotoKit.
    ///
    /// `.notDetermined` attempts the request: when the intent runs with the
    /// app in the foreground the system can prompt; from a background Siri
    /// launch the request resolves denied and we surface a clear error
    /// instead of silently dropping the developed photo.
    static func ensureAddOnlyAuthorization(
        status: PHAuthorizationStatus,
        request: () async -> PHAuthorizationStatus
    ) async throws {
        switch status {
        case .authorized, .limited:
            return
        case .notDetermined:
            let updated = await request()
            guard updated == .authorized || updated == .limited else {
                throw EditPipelineError.saveAccessDenied
            }
        default:
            throw EditPipelineError.saveAccessDenied
        }
    }

    private static func fetchAlbum() -> PHAssetCollection? {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", albumName)
        return PHAssetCollection
            .fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions)
            .firstObject
    }
}

/// Factory the intent resolves its saver from; tests swap in a mock.
enum EditedPhotoSaverFactory {
    static var make: () -> EditedPhotoSaving = { PhotoKitEditedPhotoSaver() }
}
