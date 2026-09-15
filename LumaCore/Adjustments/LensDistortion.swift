//
//  LensDistortion.swift
//  Luma
//
//  Loading and applying the radial warp kernel.
//

import CoreImage
import CoreGraphics
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "LensDistortion")

enum LensDistortion {

    /// How far a full-strength slider moves the corners, as a fraction of
    /// their distance from the centre. Beyond this the correction stops
    /// looking like a lens and starts looking like an effect.
    static let maximumStrength: Float = 0.22

    /// The compiled kernel, loaded once.
    ///
    /// `default.metallib` is built with `-fcikernel`, which is what makes it
    /// loadable as a Core Image kernel rather than an ordinary Metal
    /// library. Both the app and the Photos extension carry their own copy,
    /// and `Bundle.main` is the right one in each.
    /// Why the kernel is unavailable, when it is. Surfaced rather than only
    /// logged: an appex's log is not reachable without a tethered Mac, and
    /// "the slider does nothing" is the least useful bug report there is.
    private(set) static var loadFailure: String?

    private static let kernel: CIWarpKernel? = {
        guard let url = Bundle.main.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url) else {
            loadFailure = "no default.metallib in \(Bundle.main.bundleURL.lastPathComponent)"
            logger.error("\(loadFailure!, privacy: .public)")
            return nil
        }
        do {
            return try CIWarpKernel(functionName: "lumaLensDistortion", fromMetalLibraryData: data)
        } catch {
            loadFailure = "\(error)"
            logger.error("Could not load the lens distortion kernel: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }()

    /// True when the kernel loaded, so the editor can hide a control it
    /// cannot honour rather than offering one that does nothing.
    static var isAvailable: Bool { kernel != nil }

    /// Undoes barrel or pincushion distortion.
    ///
    /// The edges are clamped before the warp: correcting barrel pulls the
    /// frame inward and exposes the outside of the picture, and an edge that
    /// smears slightly is what every editor shows there. A transparent
    /// border would be worse, and the crop is right next to the slider.
    static func apply(_ amount: Float, to image: CIImage, extent: CGRect) -> CIImage {
        guard amount != 0, let kernel, extent.isRenderable else { return image }
        let centre = CIVector(x: extent.midX, y: extent.midY)
        let maxRadius = Float(hypot(extent.width, extent.height) / 2)
        let strength = amount * maximumStrength

        guard let warped = kernel.apply(extent: extent,
                                        roiCallback: { _, _ in extent },
                                        image: image.clampedToExtent(),
                                        arguments: [strength, centre, maxRadius]) else {
            return image
        }
        return warped.cropped(to: extent)
    }
}
