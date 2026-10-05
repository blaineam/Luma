//
//  LumaPhotoEditor.swift
//  Luma
//
//  The Photos round-trip: read an asset's original plus any Luma recipe
//  already on it, render a new one, and write both back as a
//  non-destructive edit.
//
//  Everything here goes through `PHContentEditingInput` /
//  `PHContentEditingOutput`, which is the system's own non-destructive edit
//  path — the same one the Photos app and its editing extensions use. The
//  original stays untouched, Revert to Original keeps working, and the
//  adjustment payload travels with the asset through iCloud Photos.
//

import Foundation
import Photos
import CoreImage
import ImageIO
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "PhotoEditor")

enum LumaPhotoEditorError: LocalizedError {
    case notEditable
    case inputUnavailable
    case imageUnreadable
    case renderFailed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .notEditable:
            return String(localized: "This photo can't be edited in place — it may be shared, or in a read-only album.")
        case .inputUnavailable:
            return String(localized: "Luma couldn't open the original photo. If it lives in iCloud, check your connection and try again.")
        case .imageUnreadable:
            return String(localized: "Luma couldn't read the original image data.")
        case .renderFailed:
            return String(localized: "Luma couldn't render the adjustments for this photo.")
        case .writeFailed(let reason):
            return String(localized: "Luma couldn't save the edit: \(reason)")
        }
    }
}

/// What a Luma edit is made of, once it has been read back off an asset.
struct LoadedEdit {
    let input: PHContentEditingInput
    /// The recipe already stored on the asset, if Luma made the last edit.
    let payload: LumaEditPayload?
    /// The original image, RAW-developed when the asset is a RAW capture.
    let baseImage: CIImage
    /// True when `baseImage` is a photo that came back from Ari rather than
    /// the asset's own original.
    var replacesOriginal = false
}

enum LumaPhotoEditor {

    /// Opens an asset for editing.
    ///
    /// The `canHandleAdjustmentData` answer is the whole trick: saying yes to
    /// our own payload makes Photos hand back the *original* image and the
    /// stored parameters, so a second edit starts from the untouched capture
    /// rather than stacking on top of the last render. Saying no to anyone
    /// else's payload makes Photos hand back their rendered result, which is
    /// the correct base to keep editing from.
    static func load(asset: PHAsset,
                     networkAccessAllowed: Bool = true,
                     completion: @escaping (Result<LoadedEdit, Error>) -> Void) {
        guard asset.canPerform(.content) else {
            completion(.failure(LumaPhotoEditorError.notEditable))
            return
        }

        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = networkAccessAllowed
        options.canHandleAdjustmentData = { LumaEditPayload.canDecode($0) }

        asset.requestContentEditingInput(with: options) { input, info in
            guard let input else {
                let underlying = info[PHContentEditingInputErrorKey] as? Error
                LumaDiagnostics.log("app: content editing input unavailable — \(underlying?.localizedDescription ?? "no error given")")
                completion(.failure(underlying ?? LumaPhotoEditorError.inputUnavailable))
                return
            }
            guard let base = baseImage(for: input) else {
                LumaDiagnostics.log("app: original unreadable — url=\(input.fullSizeImageURL?.lastPathComponent ?? "nil") type=\(input.uniformTypeIdentifier ?? "nil")")
                completion(.failure(LumaPhotoEditorError.imageUnreadable))
                return
            }
            completion(.success(LoadedEdit(input: input,
                                           payload: LumaEditPayload.decode(input.adjustmentData),
                                           baseImage: base)))
        }
    }

    /// The image the adjustments apply to. RAW captures are developed
    /// through `CIRAWFilter`, so the sliders act on sensor data with the
    /// full highlight headroom rather than on a baked preview.
    static func baseImage(for input: PHContentEditingInput) -> CIImage? {
        guard let url = input.fullSizeImageURL else {
            // A few kinds only vend a display image, which is already upright.
            return input.displaySizeImage.flatMap { LumaImageLoader.ciImage(from: $0) }
        }
        guard let loaded = LumaImageLoader.load(contentsOf: url, typeIdentifier: input.uniformTypeIdentifier) else {
            return nil
        }
        // Orientation is applied only if the loader has not already done it.
        // `CIRAWFilter` develops a DNG *and* orients it; applying
        // `fullSizeImageOrientation` on top turned every ProRAW capture
        // through a second quarter turn — which is what rotated saved
        // photos, and then made the rendered file's shape disagree with the
        // asset so Photos refused it outright.
        guard !loaded.isUpright else { return loaded.image }
        return loaded.image.oriented(forExifOrientation: input.fullSizeImageOrientation)
    }

    /// Renders `payload` onto the asset's original and stores both the
    /// pixels and the recipe.
    static func save(_ payload: LumaEditPayload,
                     for asset: PHAsset,
                     using loaded: LoadedEdit,
                     completion: @escaping (Result<Void, Error>) -> Void) {
        guard let adjustmentData = payload.adjustmentData() else {
            completion(.failure(LumaPhotoEditorError.renderFailed))
            return
        }

        let output = PHContentEditingOutput(contentEditingInput: loaded.input)
        output.adjustmentData = adjustmentData

        LumaDiagnostics.log("app: asset \(asset.pixelWidth)x\(asset.pixelHeight) subtypes=\(asset.mediaSubtypes.rawValue) live=\(loaded.input.livePhoto != nil) type=\(loaded.input.uniformTypeIdentifier ?? "nil") orientation=\(loaded.input.fullSizeImageOrientation)")

        // A Live Photo is a still *and* a video, and Photos will not accept a
        // lone still as the rendered result — it refuses the whole change as
        // an invalid resource. `PHLivePhotoEditingContext` renders both
        // halves through the same filter and writes the pair itself.
        // `PHLivePhotoEditingContext` will happily hand back a context for
        // an asset that is not a Live Photo at all, and then fail at save
        // time — so the presence of the Live Photo itself is the gate.
        if loaded.input.livePhoto != nil,
           let liveContext = PHLivePhotoEditingContext(livePhotoEditingInput: loaded.input) {
            saveLivePhoto(payload, for: asset, context: liveContext, output: output,
                          replacement: loaded.replacesOriginal ? loaded.baseImage : nil,
                          completion: completion)
            return
        }

        guard let data = renderedData(payload, using: loaded, destination: output.renderedContentURL) else {
            LumaDiagnostics.log("app: render produced no data")
            completion(.failure(LumaPhotoEditorError.renderFailed))
            return
        }

        do {
            try write(data, to: output.renderedContentURL)
            LumaDiagnostics.log("app: wrote \(data.count) bytes to \(output.renderedContentURL.lastPathComponent)")
        } catch {
            LumaDiagnostics.log("app: write failed — \(error.localizedDescription)")
            completion(.failure(LumaPhotoEditorError.writeFailed(error.localizedDescription)))
            return
        }

        commit(output, for: asset, completion: completion)
    }

    /// Renders a Live Photo — both the still and every video frame — and
    /// commits the pair.
    ///
    /// Content-aware masks are dropped from the video frames on purpose. A
    /// Vision segmentation per frame is both far too slow to sit inside a
    /// save and visibly unstable frame to frame; everything else, including
    /// the framing and the gradient and range masks, applies to the motion
    /// exactly as it does to the still.
    private static func saveLivePhoto(_ payload: LumaEditPayload,
                                      for asset: PHAsset,
                                      context: PHLivePhotoEditingContext,
                                      output: PHContentEditingOutput,
                                      replacement: CIImage? = nil,
                                      completion: @escaping (Result<Void, Error>) -> Void) {
        let recipe = payload.effectiveRecipe
        var videoRecipe = recipe
        videoRecipe.layers = recipe.layers.filter { !$0.mask.kind.isContentAware }
        let stillMasks = MaskCache()

        context.frameProcessor = { frame, _ in
            switch frame.type {
            case .photo:
                // The still is the retouched frame when there is one; the
                // video half cannot be, and keeps the grade alone.
                let still = replacement.flatMap { fitted($0, to: frame.image.extent) } ?? frame.image
                return LumaRenderer.shared.apply(recipe, to: still, masks: stillMasks)
            default:
                return LumaRenderer.shared.apply(videoRecipe, to: frame.image)
            }
        }

        context.saveLivePhoto(to: output) { success, error in
            guard success else {
                let reason = error?.localizedDescription ?? "no reason given"
                LumaDiagnostics.log("app: live photo render failed — \(reason)")
                DispatchQueue.main.async {
                    completion(.failure(error ?? LumaPhotoEditorError.renderFailed))
                }
                return
            }
            LumaDiagnostics.log("app: live photo rendered, committing")
            commit(output, for: asset, completion: completion)
        }
    }

    /// Hands a finished output to Photos.
    private static func commit(_ output: PHContentEditingOutput,
                               for asset: PHAsset,
                               completion: @escaping (Result<Void, Error>) -> Void) {
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetChangeRequest(for: asset)
            request.contentEditingOutput = output
        }, completionHandler: { success, error in
            DispatchQueue.main.async {
                if success {
                    completion(.success(()))
                } else {
                    let reason = error?.localizedDescription ?? "Photos gave no reason"
                    LumaDiagnostics.log("app: performChanges rejected the edit — \(reason)")
                    completion(.failure(error ?? LumaPhotoEditorError.writeFailed(reason)))
                }
            }
        })
    }

    /// Renders the edit into the file Photos gets back.
    ///
    /// The render is written **the way the asset displays**, tagged as
    /// needing no rotation. `PHAsset.pixelWidth`/`pixelHeight` describe the
    /// displayed photo, and Photos checks the rendered resource against
    /// them: a file whose dimensions and orientation tag together describe a
    /// differently-shaped picture is rejected as an invalid resource, which
    /// is not a helpful thing to be told. Upright pixels plus a tag of 1
    /// cannot disagree with anything.
    static func renderedData(_ payload: LumaEditPayload,
                             using loaded: LoadedEdit,
                             destination: URL) -> Data? {
        renderedData(payload, base: loaded.baseImage, destination: destination)
    }

    /// The render itself, from the base image alone — everything
    /// `renderedData(_:using:destination:)` needs from a `LoadedEdit`.
    static func renderedData(_ payload: LumaEditPayload,
                             base: CIImage,
                             destination: URL) -> Data? {
        let rendered = LumaRenderer.shared.apply(payload.effectiveRecipe,
                                                 to: base,
                                                 masks: MaskCache())
        let preferHEIF = ["heic", "heif"].contains(destination.pathExtension.lowercased())
        let data = LumaRenderer.shared.encode(rendered, orientation: .up, preferHEIF: preferHEIF)
        describe(data, destination: destination, expected: rendered.extent.size)
        return data
    }

    /// Reads the encoded bytes straight back and says what they are.
    ///
    /// Photos will only ever tell us "invalid resource"; checking our own
    /// output first separates "we wrote a bad file" from "Photos refused a
    /// good one", which is the difference between two very different hunts.
    private static func describe(_ data: Data?, destination: URL, expected: CGSize) {
        guard let data else {
            LumaDiagnostics.log("encode produced nothing for \(destination.lastPathComponent)")
            return
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            LumaDiagnostics.log("encoded \(data.count) bytes for \(destination.lastPathComponent) but they do not read back as an image")
            return
        }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? -1
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? -1
        let tag = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        LumaDiagnostics.log("encoded \(type) \(width)x\(height) tag=\(tag) bytes=\(data.count) rendered=\(Int(expected.width))x\(Int(expected.height))")
    }

    /// Writes the rendered photo where Photos asked for it.
    ///
    /// Deliberately **not** an atomic write. An atomic write creates a
    /// temporary sibling and renames it, which needs write access to the
    /// containing directory — and inside a Photos editing extension the
    /// sandbox extension grants that *file*, not the folder around it. The
    /// write then fails, the extension hands back nil, and Photos reports
    /// only that it could not save the image.
    static func write(_ data: Data, to destination: URL) throws {
        try data.write(to: destination)
    }

    /// Convenience: load, apply and save in one call.
    ///
    /// `replacingBase` is a photo to render instead of the asset's original —
    /// one that came back from Ari with something removed. It is scaled to
    /// the original's size, because Photos checks the rendered file against
    /// the asset's dimensions. Photos keeps the original either way, so
    /// Revert still works; reopening the edit in Luma starts from the
    /// original, since the removal is pixels and cannot ride in the recipe.
    static func apply(_ payload: LumaEditPayload,
                      to asset: PHAsset,
                      replacingBase replacement: UIImage? = nil,
                      completion: @escaping (Result<Void, Error>) -> Void) {
        load(asset: asset) { result in
            switch result {
            case .failure(let error):
                DispatchQueue.main.async { completion(.failure(error)) }
            case .success(var loaded):
                if let replacement, let base = replacedBase(replacement, matching: loaded.baseImage) {
                    loaded = LoadedEdit(input: loaded.input, payload: loaded.payload,
                                        baseImage: base, replacesOriginal: true)
                }
                save(payload, for: asset, using: loaded, completion: completion)
            }
        }
    }

    /// A replacement photo as a Core Image base the same size as the original.
    static func replacedBase(_ image: UIImage, matching original: CIImage) -> CIImage? {
        guard let base = LumaImageLoader.ciImage(from: image) else { return nil }
        return fitted(base, to: original.extent)
    }

    /// An image stretched onto an extent: the same picture at another size.
    static func fitted(_ image: CIImage, to extent: CGRect) -> CIImage? {
        let size = image.extent.size
        guard size.width > 0, size.height > 0, extent.width > 0, extent.height > 0 else { return nil }
        return image
            .transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: extent.width / size.width,
                                               y: extent.height / size.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }

    /// Reads back the recipe stored on an asset without rendering anything —
    /// used to reopen a previous edit with its sliders intact.
    static func storedPayload(for asset: PHAsset, completion: @escaping (LumaEditPayload?) -> Void) {
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = false
        options.canHandleAdjustmentData = { LumaEditPayload.canDecode($0) }
        asset.requestContentEditingInput(with: options) { input, _ in
            completion(LumaEditPayload.decode(input?.adjustmentData))
        }
    }
}
