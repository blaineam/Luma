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
            // Live Photos and a few other kinds only vend a display image.
            return input.displaySizeImage.flatMap { LumaImageLoader.ciImage(from: $0) }
        }
        // Orientation is applied here, baking it into the pixels. The
        // encoder clears the now-stale EXIF tag on the way out (see
        // LumaRenderer.encodable) — leaving it would rotate the saved photo
        // a second time.
        let image = LumaImageLoader.ciImage(contentsOf: url, typeIdentifier: input.uniformTypeIdentifier)
        return image?.oriented(forExifOrientation: input.fullSizeImageOrientation)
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
        if let liveContext = PHLivePhotoEditingContext(livePhotoEditingInput: loaded.input) {
            saveLivePhoto(payload, for: asset, context: liveContext, output: output, completion: completion)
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
                                      completion: @escaping (Result<Void, Error>) -> Void) {
        let recipe = payload.effectiveRecipe
        var videoRecipe = recipe
        videoRecipe.layers = recipe.layers.filter { !$0.mask.kind.isContentAware }
        let stillMasks = MaskCache()

        context.frameProcessor = { frame, _ in
            switch frame.type {
            case .photo:
                return LumaRenderer.shared.apply(recipe, to: frame.image, masks: stillMasks)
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
    /// The render happens in **display** space — that is where the user
    /// placed a gradient and where a vignette belongs — and is then rotated
    /// back into the original's **stored** pixel layout and stamped with the
    /// original's orientation tag.
    ///
    /// The point of that round trip is to make the rendered file describe
    /// itself exactly the way the original does: same pixel layout, same
    /// tag. Whatever Photos does with the original's orientation it then
    /// does with ours, and the result is right either way. Writing upright
    /// pixels instead — with or without a tag — only works if Photos leaves
    /// the rendered file's orientation alone, and on device it does not:
    /// the saved photo came back 90° out both with the inherited tag and
    /// with the tag cleared.
    static func renderedData(_ payload: LumaEditPayload,
                             using loaded: LoadedEdit,
                             destination: URL) -> Data? {
        let rendered = LumaRenderer.shared.apply(payload.effectiveRecipe,
                                                 to: loaded.baseImage,
                                                 masks: MaskCache())
        let orientation = loaded.input.fullSizeImageOrientation
        let stored = rendered.oriented(forExifOrientation: inverseOrientation(orientation))

        // The format follows the URL Photos handed us, not the original's
        // type. Photos names that file, and writing HEIF bytes into a path
        // it called ".jpeg" is a file it cannot read back.
        let preferHEIF = ["heic", "heif"].contains(destination.pathExtension.lowercased())
        let data = LumaRenderer.shared.encode(stored,
                                              orientation: CGImagePropertyOrientation(rawValue: UInt32(max(orientation, 1))) ?? .up,
                                              preferHEIF: preferHEIF)
        describe(data, destination: destination, expected: stored.extent.size)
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
        let keys = properties.keys.map { $0 as String }.sorted().joined(separator: ",")
        LumaDiagnostics.log("encoded \(type) \(width)x\(height) tag=\(tag) bytes=\(data.count) rendered=\(Int(expected.width))x\(Int(expected.height)) keys=[\(keys)]")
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

    /// The EXIF orientation that undoes another.
    ///
    /// Every orientation is its own inverse except the two quarter turns:
    /// 6 (rotate 90° clockwise to display) and 8 (rotate 90° anticlockwise)
    /// undo each other. The mirrored ones — 2, 4, 5, 7 — are reflections,
    /// and a reflection applied twice is the identity.
    static func inverseOrientation(_ orientation: Int32) -> Int32 {
        switch orientation {
        case 6: return 8
        case 8: return 6
        default: return orientation
        }
    }

    /// Convenience: load, apply and save in one call.
    static func apply(_ payload: LumaEditPayload,
                      to asset: PHAsset,
                      completion: @escaping (Result<Void, Error>) -> Void) {
        load(asset: asset) { result in
            switch result {
            case .failure(let error):
                DispatchQueue.main.async { completion(.failure(error)) }
            case .success(let loaded):
                save(payload, for: asset, using: loaded, completion: completion)
            }
        }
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
