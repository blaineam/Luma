//
//  GeometryRenderer.swift
//  Luma
//
//  Turning a `LumaGeometry` into a reframed image.
//
//  The order is the one every editor uses and the only one that behaves:
//  whole quarter turns, then perspective, then the fine straighten, then
//  the crop. Everything else in the recipe runs on the result, so a
//  vignette is centred on the crop and a gradient mask is placed against
//  what the user can actually see.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

enum GeometryRenderer {

    /// Four corners of a convex region, in Core Image's bottom-left space.
    struct Quad {
        var bottomLeft: CGPoint
        var bottomRight: CGPoint
        var topRight: CGPoint
        var topLeft: CGPoint

        init(rect: CGRect) {
            bottomLeft = CGPoint(x: rect.minX, y: rect.minY)
            bottomRight = CGPoint(x: rect.maxX, y: rect.minY)
            topRight = CGPoint(x: rect.maxX, y: rect.maxY)
            topLeft = CGPoint(x: rect.minX, y: rect.maxY)
        }

        init(bottomLeft: CGPoint, bottomRight: CGPoint, topRight: CGPoint, topLeft: CGPoint) {
            self.bottomLeft = bottomLeft
            self.bottomRight = bottomRight
            self.topRight = topRight
            self.topLeft = topLeft
        }

        var points: [CGPoint] { [bottomLeft, bottomRight, topRight, topLeft] }

        func applying(_ transform: CGAffineTransform) -> Quad {
            Quad(bottomLeft: bottomLeft.applying(transform),
                 bottomRight: bottomRight.applying(transform),
                 topRight: topRight.applying(transform),
                 topLeft: topLeft.applying(transform))
        }

        /// Convex containment by consistent winding — every edge must have
        /// the point on the same side.
        func contains(_ point: CGPoint) -> Bool {
            let corners = points
            var sign: CGFloat = 0
            for i in corners.indices {
                let a = corners[i]
                let b = corners[(i + 1) % corners.count]
                let cross = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
                if abs(cross) < 1e-9 { continue }
                if sign == 0 {
                    sign = cross > 0 ? 1 : -1
                } else if (cross > 0 ? 1 : -1) != sign {
                    return false
                }
            }
            return true
        }

        func contains(_ rect: CGRect) -> Bool {
            [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
             CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
                .allSatisfy(contains)
        }
    }

    /// How far a full-strength perspective slider pulls a pair of corners,
    /// as a fraction of the edge they sit on.
    private static let maximumKeystone: CGFloat = 0.25

    static func apply(_ rawGeometry: LumaGeometry, to input: CIImage) -> CIImage {
        let geometry = rawGeometry.sanitized()
        guard !geometry.isIdentity, input.extent.isRenderable else { return input }

        // 1. Quarter turns and mirroring.
        var image = geometry.orientation == .up ? input : input.oriented(geometry.orientation)
        let oriented = image.extent
        guard oriented.isRenderable else { return input }
        // Work from the origin so the arithmetic below is about sizes, not
        // wherever the previous filter happened to leave the extent.
        image = image.transformed(by: CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
        let size = oriented.size

        // 2. Lens distortion, before the keystone: a lens bends straight
        //    lines before the camera's angle skews them, so undoing them in
        //    that order is the only one that leaves lines straight.
        if geometry.distortion != 0 {
            image = LensDistortion.apply(geometry.distortion, to: image,
                                         extent: CGRect(origin: .zero, size: size))
        }

        // 3. Perspective. The quad tracks where the real content ends up,
        //    which is what the crop has to stay inside.
        var quad = Quad(rect: CGRect(origin: .zero, size: size))
        if geometry.verticalPerspective != 0 || geometry.horizontalPerspective != 0 {
            quad = keystoneQuad(size: size,
                                vertical: CGFloat(geometry.verticalPerspective),
                                horizontal: CGFloat(geometry.horizontalPerspective))
            let filter = CIFilter.perspectiveTransform()
            filter.inputImage = image
            filter.topLeft = quad.topLeft
            filter.topRight = quad.topRight
            filter.bottomLeft = quad.bottomLeft
            filter.bottomRight = quad.bottomRight
            image = filter.outputImage ?? image
        }

        // 4. The crop window, in the oriented image's own pixels. Core Image
        //    measures from the bottom-left; the stored rectangle is from the
        //    top-left, the way it is drawn on screen.
        let crop = CGRect(x: CGFloat(geometry.cropX) * size.width,
                          y: (1 - CGFloat(geometry.cropY) - CGFloat(geometry.cropHeight)) * size.height,
                          width: CGFloat(geometry.cropWidth) * size.width,
                          height: CGFloat(geometry.cropHeight) * size.height)
        guard crop.isRenderable else { return input }

        // 5. Straighten, about the crop's centre so the framing holds still
        //    while the picture turns underneath it, then zoom just enough
        //    that no empty corner can enter the crop.
        let angle = -CGFloat(geometry.straighten) * .pi / 180
        if angle != 0 || !quad.contains(crop) {
            let centre = CGPoint(x: crop.midX, y: crop.midY)
            let scale = coveringScale(quad: quad, crop: crop, centre: centre, angle: angle)
            let transform = CGAffineTransform(translationX: centre.x, y: centre.y)
                .scaledBy(x: scale, y: scale)
                .rotated(by: angle)
                .translatedBy(x: -centre.x, y: -centre.y)
            image = image.transformed(by: transform)
        }

        // Hand back an image that starts at the origin. `cropped(to:)` keeps
        // the source's coordinate space, so a crop of the right-hand half
        // would come back sitting at x = width/2 — and every consumer
        // downstream (mask coordinates, the vignette's centre, the encoder's
        // bounds) would have to know that. Normalizing here means a reframed
        // image behaves like any other image.
        return image
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
    }

    /// The corners a keystone correction maps the image onto.
    ///
    /// Positive vertical widens the top — the correction for having pointed
    /// the camera up at something tall. Positive horizontal widens the
    /// right.
    static func keystoneQuad(size: CGSize, vertical: CGFloat, horizontal: CGFloat) -> Quad {
        let dx = vertical * maximumKeystone * size.width / 2
        let dy = horizontal * maximumKeystone * size.height / 2
        return Quad(bottomLeft: CGPoint(x: dx, y: 0 - dy),
                    bottomRight: CGPoint(x: size.width - dx, y: 0 + dy),
                    topRight: CGPoint(x: size.width + dx, y: size.height - dy),
                    topLeft: CGPoint(x: -dx, y: size.height + dy))
    }

    /// The smallest zoom that keeps every empty corner out of the crop.
    ///
    /// Bisected rather than derived: with perspective in play the content is
    /// an arbitrary convex quad, and the closed form for "largest inscribed
    /// rectangle" only exists for the rotated-rectangle case. Containment is
    /// monotone in the scale, so twenty halvings land within a pixel.
    static func coveringScale(quad: Quad, crop: CGRect, centre: CGPoint, angle: CGFloat) -> CGFloat {
        func covers(_ scale: CGFloat) -> Bool {
            let transform = CGAffineTransform(translationX: centre.x, y: centre.y)
                .scaledBy(x: scale, y: scale)
                .rotated(by: angle)
                .translatedBy(x: -centre.x, y: -centre.y)
            return quad.applying(transform).contains(crop)
        }

        if covers(1) { return 1 }
        var low: CGFloat = 1
        var high: CGFloat = 1
        // Grow until it covers, so the search has a bracket. The cap stops a
        // degenerate quad from looping forever.
        var attempts = 0
        while !covers(high), attempts < 12 {
            low = high
            high *= 1.5
            attempts += 1
        }
        guard covers(high) else { return high }

        for _ in 0..<20 {
            let mid = (low + high) / 2
            if covers(mid) { high = mid } else { low = mid }
        }
        return high
    }
}
