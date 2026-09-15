//
//  LumaVideoRenderer.swift
//  Luma
//
//  The same recipe, applied to every frame.
//
//  Nothing about the pipeline changes for video — it is Core Image either
//  way, and `AVVideoComposition` hands each frame over as a `CIImage`. What
//  changes is what is *sensible* per frame: a Vision segmentation costs
//  hundreds of milliseconds and wobbles frame to frame, so content-aware
//  masks are left out. Everything else — the framing, the tone, the colour,
//  the gradient and range masks — applies to a clip exactly as it does to a
//  still.
//

import AVFoundation
import CoreImage
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Video")

enum LumaVideoError: LocalizedError {
    case noVideoTrack
    case unsupportedOutputType(String)
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return String(localized: "This clip has no video to edit.")
        case .unsupportedOutputType(let type):
            return String(localized: "Luma can't write this video format (\(type)).")
        case .exportFailed(let reason):
            return String(localized: "Luma couldn't finish rendering the video: \(reason)")
        }
    }
}

enum LumaVideoRenderer {

    /// The recipe as it applies to moving frames.
    ///
    /// Content-aware layers are dropped rather than approximated: running
    /// Vision per frame is far too slow to sit inside an export, and a
    /// subject mask recomputed independently on each frame visibly crawls.
    static func videoRecipe(from recipe: LumaRecipe) -> LumaRecipe {
        var copy = recipe
        copy.layers = recipe.layers.filter { !$0.mask.kind.isContentAware }
        return copy
    }

    /// True when some part of the edit cannot be carried to the motion, so
    /// the UI can say so instead of quietly doing less than it shows.
    static func hasUnsupportedLayers(_ recipe: LumaRecipe) -> Bool {
        recipe.activeLayers.contains { $0.mask.kind.isContentAware }
    }

    static func composition(for asset: AVAsset, recipe: LumaRecipe) async throws -> AVVideoComposition {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else { throw LumaVideoError.noVideoTrack }

        let effective = videoRecipe(from: recipe)
        let base = try await AVVideoComposition.videoComposition(with: asset) { request in
            let output = LumaRenderer.shared.apply(effective, to: request.sourceImage)
            request.finish(with: output, context: nil)
        }

        // Reframing changes the size of every frame, and the composition has
        // to be told — a render size that disagrees with what the handler
        // returns gives letterboxing or a crop on top of the crop. Measured
        // by running the geometry over a frame-sized rectangle rather than
        // re-deriving it, so the two can never drift apart.
        guard !effective.geometry.isIdentity,
              let mutable = base.mutableCopy() as? AVMutableVideoComposition else {
            return base
        }
        let probe = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: base.renderSize))
        let framed = GeometryRenderer.apply(effective.geometry, to: probe)
        if framed.extent.isRenderable {
            mutable.renderSize = framed.extent.size
        }
        return mutable
    }

    /// Renders the clip to `destination`.
    ///
    /// The output type follows the destination's own extension. Photos names
    /// that file, and writing a QuickTime movie into a path it called `.mp4`
    /// is a file it cannot read back — the same mistake that made saving
    /// stills fail.
    static func export(asset: AVAsset,
                       recipe: LumaRecipe,
                       to destination: URL) async throws {
        let composition = try await composition(for: asset, recipe: recipe)

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw LumaVideoError.exportFailed("no export session")
        }
        let fileType: AVFileType = destination.pathExtension.lowercased() == "mp4" ? .mp4 : .mov
        let supported = session.supportedFileTypes
        guard supported.contains(fileType) else {
            throw LumaVideoError.unsupportedOutputType(destination.pathExtension)
        }

        session.videoComposition = composition
        // Photos hands over a URL that already exists; the exporter refuses
        // to write over one.
        try? FileManager.default.removeItem(at: destination)

        logger.log("Exporting \(Int(composition.renderSize.width), privacy: .public)x\(Int(composition.renderSize.height), privacy: .public) to \(destination.lastPathComponent, privacy: .public)")
        try await session.export(to: destination, as: fileType)
    }

    /// A still to edit against: the frame a quarter of the way in, which is
    /// past any fade-up and usually representative of the clip.
    static func previewFrame(for asset: AVAsset) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        do {
            let duration = try await asset.load(.duration)
            let time = CMTimeMultiplyByFloat64(duration, multiplier: 0.25)
            let (image, _) = try await generator.image(at: time)
            return UIImage(cgImage: image)
        } catch {
            logger.error("Could not read a preview frame: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
