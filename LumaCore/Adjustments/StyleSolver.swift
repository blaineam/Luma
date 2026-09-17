//
//  StyleSolver.swift
//  Luma
//
//  Turns "make this photo feel like that one" into a set of sliders.
//
//  The old pipeline moved the target's colour distribution onto the
//  reference's and blended the result back — effective, but the answer was
//  pixels, so there was nothing left to tune. This solves the same problem
//  in parameter space: it fits Luma's own adjustment model to the
//  reference's signature, so what comes out is a recipe with every knob
//  still live.
//
//  Three stages:
//    1. Bisect each tonal slider against the real transfer function. Every
//       tonal parameter is monotone, so a 1-D search finds the exact value
//       that lands the target's percentile on the reference's.
//    2. Render with that seed and fit the *residual* — curves by histogram
//       matching, the colour mixer by hue-band deltas, split toning by the
//       leftover cast in the shadows and highlights.
//    3. A short coordinate descent over the global sliders, scored on the
//       real renderer, to clean up whatever the analytic steps missed.
//

import Foundation
import CoreImage
import UIKit
import simd
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "StyleSolver")

enum StyleSolver {

    /// How aggressively the fitted residual is allowed to bend a curve.
    /// Full histogram matching would reproduce the reference's distribution
    /// exactly, which overfits to *subject* differences rather than style;
    /// pulling it back keeps the fit to the part that reads as a look.
    private static let curveStrength: Float = 0.7
    private static let maxCurveDeviation: Float = 0.22

    /// Below this signature distance the two photos already read the same.
    /// Everything past it is fitting sampling noise — and it is what makes
    /// matching a photo against itself return an empty recipe rather than a
    /// set of small, mutually-cancelling adjustments.
    static let convergedDistance: Float = 0.02

    /// Below this mean chroma an image has no colour worth comparing.
    private static let chromaFloor: Float = 0.02

    /// Long edge both images are analysed at. Style is a global property, so
    /// this is plenty of detail, and it keeps a full solve — which renders
    /// the photo a hundred-odd times — down to about a second.
    static let analysisSize = 128

    // MARK: - Entry point

    /// Fits an adjustment recipe that makes `target` read like `reference`.
    static func solve(reference: UIImage, target: UIImage) -> LumaAdjustments {
        solve(reference: reference, target: target, region: nil) ?? .identity
    }

    /// Fits a recipe that makes `target` read like `reference` **inside a
    /// region**.
    ///
    /// For a mask that describes content — the subject, the shadows, the
    /// blues — the same mask is applied to the reference too, so the fit is
    /// region against region: your subject against their subject. A gradient
    /// has no such meaning on someone else's photo, so a geometric mask
    /// measures your region against their whole frame.
    ///
    /// Returns nil when the region cannot be measured — no subject found, a
    /// mask that covers almost nothing — rather than quietly fitting to a
    /// handful of pixels.
    static func solve(reference: UIImage, target: UIImage, region: LumaMask?) -> LumaAdjustments? {
        // Both signatures are taken through the *same* probe — same scale,
        // same resampler, same readback format. Measuring the reference one
        // way and the render another leaves a constant bias that the
        // refinement then "corrects" with real slider movement, so solving a
        // photo against itself would drift instead of returning nothing.
        let referenceRegion = (region?.kind.isGeometric ?? true) ? nil : region
        guard let referenceProbe = SolverProbe(image: reference, size: analysisSize, mask: referenceRegion,
                                               ignoringVoid: referenceRegion == nil),
              let referenceSignature = referenceProbe.signature(for: .identity),
              let probe = SolverProbe(image: target, size: analysisSize, mask: region),
              let targetSignature = probe.signature(for: .identity) else {
            return nil
        }

        var adjustments = tonalSeed(reference: referenceSignature, target: targetSignature)
        adjustments = colorSeed(&adjustments, reference: referenceSignature, target: targetSignature)
        adjustments = refine(adjustments, probe: probe, reference: referenceSignature)

        if let rendered = probe.signature(for: adjustments),
           distance(rendered, referenceSignature) > convergedDistance {
            adjustments = fitResidual(adjustments, rendered: rendered, reference: referenceSignature)
            // The curves and mixer shift the tone again, so give the global
            // sliders one more short pass to settle on top of them.
            adjustments = refine(adjustments, probe: probe, reference: referenceSignature)
        }

        return tempered(adjustments).sanitized()
    }

    /// Sliders this close to an end count as pinned.
    static let pinnedMagnitude: Float = 0.95
    /// The largest any slider is left at when a recipe has to be pulled back.
    static let temperedCeiling: Float = 0.75

    /// Pulls back a recipe that only reached the reference by pinning sliders.
    ///
    /// One slider at an end is a strong look. Two or more means the reference
    /// is somewhere no photo of this kind can be taken without being wrecked —
    /// matched against Earthrise, a canyon came back with exposure, highlights
    /// and shadows all pinned and a garish blue-and-yellow cast. The whole
    /// recipe is scaled down together, so its character survives and the
    /// balance between sliders does not change.
    ///
    /// Saturation all the way down is the exception: that is a black-and-white
    /// reference being matched correctly, not a look out of reach, and it is
    /// neither counted nor scaled.
    static func tempered(_ adjustments: LumaAdjustments) -> LumaAdjustments {
        let monochrome = adjustments.saturation <= -pinnedMagnitude
        var values: [Float] = [
            adjustments.exposure, adjustments.brilliance, adjustments.highlights,
            adjustments.shadows, adjustments.contrast, adjustments.brightness,
            adjustments.blackPoint, adjustments.whitePoint,
            adjustments.vibrance, adjustments.warmth, adjustments.tint,
        ]
        if !monochrome { values.append(adjustments.saturation) }
        let pinned = values.filter { abs($0) >= pinnedMagnitude }.count
        guard pinned >= 2, let largest = values.map(abs).max(), largest > 0 else { return adjustments }
        var result = adjustments.scaled(by: temperedCeiling / largest)
        if monochrome { result.saturation = adjustments.saturation }
        return result
    }

    // MARK: - Auto enhance

    /// Where a well-exposed photo puts its tones. Not a style — the tonal
    /// range a print wants: real black, real white, and the midpoint sitting
    /// slightly below centre where the eye expects it.
    private static let idealBlack: Float = 0.02
    private static let idealMidtone: Float = 0.45
    private static let idealWhite: Float = 0.97

    /// Fits a recipe that opens the photo up on its own terms.
    ///
    /// The same machinery as a style match, pointed at an idealized target
    /// rather than at another photo: the tonal sliders are bisected against
    /// the real transfer function to put the shadows, midtones and highlights
    /// where a well-printed photo has them, the cast is neutralized on a
    /// grey-world assumption, and flat colour gets a little vibrance. It
    /// deliberately does not touch curves, the mixer or masks — an automatic
    /// pass should leave the expressive controls alone for the user.
    static func autoEnhance(for image: UIImage) -> LumaAdjustments? {
        guard let probe = SolverProbe(image: image, size: analysisSize),
              let signature = probe.signature(for: .identity) else { return nil }
        return autoEnhance(for: signature)
    }

    static func autoEnhance(for signature: ImageSignature) -> LumaAdjustments {
        var a = LumaAdjustments()

        let identityCurve = ToneCurvePoints()
        struct Fit {
            let keyPath: WritableKeyPath<LumaAdjustments, Float>
            let percentile: Float
            let goal: Float
        }
        let fits = [
            Fit(keyPath: \.exposure, percentile: 0.50, goal: idealMidtone),
            Fit(keyPath: \.blackPoint, percentile: 0.02, goal: idealBlack),
            Fit(keyPath: \.whitePoint, percentile: 0.98, goal: idealWhite),
        ]
        // Two sweeps, because the three interact: moving the black point
        // shifts the median that exposure was just placed on.
        for _ in 0..<2 {
            for fit in fits {
                let source = signature.luminancePercentile(fit.percentile)
                a[keyPath: fit.keyPath] = bisect(on: fit.keyPath, in: a) { candidate in
                    LumaToneMap.map(source, with: candidate, channelCurve: identityCurve) - fit.goal
                }
            }
        }

        // Grey-world white balance: the average of a varied scene is roughly
        // neutral, so whatever cast the average has is the cast to remove.
        let cast = whiteBalanceCoordinates(signature.meanRGB)
        a.warmth = LumaAdjustments.clamp(-cast.warm / warmthResponse, -0.6, 0.6)
        a.tint = LumaAdjustments.clamp(-cast.green / tintResponse, -0.6, 0.6)

        // A little vibrance for a flat picture, and none for one that is
        // already colourful — the difference between helping and shouting.
        if signature.meanChroma > chromaFloor, signature.meanChroma < 0.28 {
            a.vibrance = LumaAdjustments.clamp((0.28 - signature.meanChroma) * 1.6, 0, 0.4)
        }

        return a.sanitized()
    }

    // MARK: - Stage 1: tonal seed

    /// Bisects each tonal slider so a chosen percentile of the target lands
    /// on the reference's. Two sweeps, because the sliders interact.
    static func tonalSeed(reference: ImageSignature, target: ImageSignature) -> LumaAdjustments {
        var a = LumaAdjustments()

        // Exposure is the one that is meaningful in closed form: the ratio of
        // the two median luminances, in linear light, is the stop difference.
        let referenceMedian = LumaToneMap.srgbToLinear(reference.luminancePercentile(0.5))
        let targetMedian = LumaToneMap.srgbToLinear(target.luminancePercentile(0.5))
        let ev = log2(max(referenceMedian, 1e-4) / max(targetMedian, 1e-4))
        a.exposure = LumaAdjustments.clamp(ev / 3, -1, 1)

        struct Fit {
            let keyPath: WritableKeyPath<LumaAdjustments, Float>
            let percentile: Float
        }
        // Order matters: set the ends of the range before the shoulders, and
        // contrast last so it works on an already-placed tonal range.
        let fits = [
            Fit(keyPath: \.blackPoint, percentile: 0.02),
            Fit(keyPath: \.whitePoint, percentile: 0.98),
            Fit(keyPath: \.shadows, percentile: 0.12),
            Fit(keyPath: \.highlights, percentile: 0.88),
            Fit(keyPath: \.brightness, percentile: 0.50),
        ]

        for _ in 0..<2 {
            for fit in fits {
                let goal = reference.luminancePercentile(fit.percentile)
                let source = target.luminancePercentile(fit.percentile)
                a[keyPath: fit.keyPath] = bisect(on: fit.keyPath, in: a) { candidate in
                    LumaToneMap.map(source, with: candidate, channelCurve: ToneCurvePoints()) - goal
                }
            }

            // Contrast is fitted on a spread rather than a point.
            let referenceSpread = reference.luminancePercentile(0.8) - reference.luminancePercentile(0.2)
            let lowSource = target.luminancePercentile(0.2)
            let highSource = target.luminancePercentile(0.8)
            a.contrast = bisect(on: \.contrast, in: a) { candidate in
                let low = LumaToneMap.map(lowSource, with: candidate, channelCurve: ToneCurvePoints())
                let high = LumaToneMap.map(highSource, with: candidate, channelCurve: ToneCurvePoints())
                return (high - low) - referenceSpread
            }
        }

        return a
    }

    /// Bisection over one slider. Every tonal parameter moves the error
    /// monotonically, so 24 halvings land on the exact value — or on the
    /// clamped end when the reference is simply out of reach.
    private static func bisect(on keyPath: WritableKeyPath<LumaAdjustments, Float>,
                               in base: LumaAdjustments,
                               error: (LumaAdjustments) -> Float) -> Float {
        var low: Float = -1
        var high: Float = 1
        var candidate = base

        candidate[keyPath: keyPath] = low
        let lowError = error(candidate)
        candidate[keyPath: keyPath] = high
        let highError = error(candidate)

        guard lowError.isFinite, highError.isFinite else { return 0 }
        // No sign change: the goal lies outside what this slider can reach.
        if lowError > 0 && highError > 0 { return abs(lowError) < abs(highError) ? low : high }
        if lowError < 0 && highError < 0 { return abs(lowError) < abs(highError) ? low : high }
        let increasing = highError > lowError

        for _ in 0..<24 {
            let mid = (low + high) / 2
            candidate[keyPath: keyPath] = mid
            let midError = error(candidate)
            guard midError.isFinite else { return 0 }
            if (midError > 0) == increasing {
                high = mid
            } else {
                low = mid
            }
        }
        return (low + high) / 2
    }

    // MARK: - Stage 1b: colour seed

    /// Calibration constants, measured against `CITemperatureAndTint` at
    /// full slider deflection on a neutral patch. Internal rather than
    /// private so `LumaRendererTests` can re-measure them: if a future Core
    /// Image changes the filter's response, that test fails instead of the
    /// solver quietly drifting.
    static let warmthResponse: Float = 0.552   // Δ ln(R/B) at warmth = 1
    static let tintResponse: Float = -0.161    // Δ ln(G/√(R·B)) at tint = 1

    static func colorSeed(_ adjustments: inout LumaAdjustments,
                          reference: ImageSignature,
                          target: ImageSignature) -> LumaAdjustments {
        var a = adjustments

        let referenceCast = whiteBalanceCoordinates(reference.meanRGB)
        let targetCast = whiteBalanceCoordinates(target.meanRGB)
        a.warmth = LumaAdjustments.clamp((referenceCast.warm - targetCast.warm) / warmthResponse, -1, 1)
        a.tint = LumaAdjustments.clamp((referenceCast.green - targetCast.green) / tintResponse, -1, 1)

        // Saturation moves the whole chroma distribution; vibrance is what is
        // left once you account for the least-saturated pixels moving more
        // than the most-saturated ones.
        //
        // Both ratios are only meaningful when there is chroma on at least
        // one side. With two near-achromatic images — a black-and-white
        // photo matched to a black-and-white style, or a mask over a grey
        // region — the numerator and the floored denominator produce a
        // ratio of zero, which reads as "desaturate completely". Nothing
        // downstream corrects it either: the refinement scores chroma
        // difference, and between two greys there is none. The result was a
        // recipe that looked right but showed Saturation pinned at −100.
        if reference.meanChroma > Self.chromaFloor || target.meanChroma > Self.chromaFloor {
            let chromaRatio = reference.meanChroma / max(target.meanChroma, Self.chromaFloor)
            a.saturation = LumaAdjustments.clamp(chromaRatio - 1, -1, 1)
        }

        if reference.highChromaMean > Self.chromaFloor || target.highChromaMean > Self.chromaFloor {
            let lowRatio = reference.lowChromaMean / max(target.lowChromaMean, Self.chromaFloor)
            let highRatio = reference.highChromaMean / max(target.highChromaMean, Self.chromaFloor)
            a.vibrance = LumaAdjustments.clamp((lowRatio - highRatio) * 0.8, -1, 1)
        }

        adjustments = a
        return a
    }

    /// Two log ratios that describe a colour cast independently of how
    /// bright the pixel is: warm/cool on one axis, green/magenta on the other.
    private static func whiteBalanceCoordinates(_ rgb: SIMD3<Float>) -> (warm: Float, green: Float) {
        let r = max(rgb.x, 1e-4)
        let g = max(rgb.y, 1e-4)
        let b = max(rgb.z, 1e-4)
        return (log(r / b), log(g / (r * b).squareRoot()))
    }

    // MARK: - Stage 2: residual fit

    /// Fits the parts of a look that no global slider can express: the shape
    /// of the tone response, per-hue behaviour, and a split cast.
    static func fitResidual(_ base: LumaAdjustments,
                            rendered: ImageSignature,
                            reference: ImageSignature) -> LumaAdjustments {
        var a = base

        // Master curve: match the luminance distribution that is left.
        let grid = ToneCurvePoints.identityValues
        var masterValues = grid.map { x -> Float in
            let matched = ImageSignature.histogramMatch(x,
                                                        source: rendered.luminanceHistogram,
                                                        reference: reference.luminanceHistogram)
            return regularized(x: x, fitted: matched)
        }
        makeMonotonic(&masterValues)
        a.curves.master = ToneCurvePoints(values: masterValues)

        // Per-channel curves carry only the *colour* part of the residual:
        // whatever each channel needs beyond what the master already did.
        // They are sampled at the master's output, since that is the value
        // they actually see at render time.
        func channelCurve(source: [Float], target: [Float]) -> ToneCurvePoints {
            var values = grid.map { u -> Float in
                let x = invertMaster(u, values: masterValues)
                let matched = ImageSignature.histogramMatch(x, source: source, reference: target)
                let masterAtX = a.curves.master.value(at: x)
                return regularized(x: u, fitted: u + (matched - masterAtX))
            }
            makeMonotonic(&values)
            return ToneCurvePoints(values: values)
        }
        a.curves.red = channelCurve(source: rendered.redHistogram, target: reference.redHistogram)
        a.curves.green = channelCurve(source: rendered.greenHistogram, target: reference.greenHistogram)
        a.curves.blue = channelCurve(source: rendered.blueHistogram, target: reference.blueHistogram)

        // Colour mixer: only touch bands both images actually contain, or the
        // fit would invent a hue shift from a handful of stray pixels.
        var mixer = ColorMixer()
        for band in HueBand.allCases {
            let referenceBand = reference.bands[band.rawValue]
            let renderedBand = rendered.bands[band.rawValue]
            guard referenceBand.weight > 0.03, renderedBand.weight > 0.03 else { continue }
            mixer[band] = ColorMixerBand(
                hue: LumaAdjustments.clamp((referenceBand.meanHueOffset - renderedBand.meanHueOffset) / 30, -1, 1) * 0.5,
                saturation: LumaAdjustments.clamp(referenceBand.meanSaturation / max(renderedBand.meanSaturation, 1e-3) - 1, -1, 1) * 0.7,
                luminance: LumaAdjustments.clamp((referenceBand.meanLuminance - renderedBand.meanLuminance) / 0.3, -1, 1) * 0.6
            )
        }
        a.colorMixer = mixer

        // Split toning: the cast still sitting in the darkest and brightest
        // fifths after everything above.
        a.splitToning = splitToning(shadowResidual: reference.shadowCast - rendered.shadowCast,
                                    highlightResidual: reference.highlightCast - rendered.highlightCast)

        return a
    }

    private static func regularized(x: Float, fitted: Float) -> Float {
        let pulled = x + (fitted - x) * curveStrength
        let delta = LumaAdjustments.clamp(pulled - x, -maxCurveDeviation, maxCurveDeviation)
        return LumaAdjustments.clamp(x + delta, 0, 1)
    }

    /// Curves must not fold back on themselves — a non-monotone curve
    /// posterizes and is impossible to tune by hand afterwards.
    private static func makeMonotonic(_ values: inout [Float]) {
        for i in 1..<values.count {
            values[i] = max(values[i], values[i - 1])
        }
    }

    /// Finds the input whose master-curve output is `u`.
    private static func invertMaster(_ u: Float, values: [Float]) -> Float {
        let curve = ToneCurvePoints(values: values)
        var low: Float = 0
        var high: Float = 1
        for _ in 0..<16 {
            let mid = (low + high) / 2
            if curve.value(at: mid) < u { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }

    private static func splitToning(shadowResidual: SIMD3<Float>, highlightResidual: SIMD3<Float>) -> SplitToning {
        var toning = SplitToning()
        if let shadow = toneDescription(shadowResidual) {
            toning.shadowHue = shadow.hue
            toning.shadowStrength = shadow.strength
        }
        if let highlight = toneDescription(highlightResidual) {
            toning.highlightHue = highlight.hue
            toning.highlightStrength = highlight.strength
        }
        return toning
    }

    /// Reads a residual cast vector as a hue plus a strength, ignoring
    /// anything small enough to be noise.
    private static func toneDescription(_ residual: SIMD3<Float>) -> (hue: Float, strength: Float)? {
        let magnitude = simd_length(residual)
        guard magnitude > 0.02, magnitude.isFinite else { return nil }
        let color = SIMD3<Float>(repeating: 0.5) + residual / max(magnitude, 1e-4) * 0.5
        let (hue, _, _) = LumaColorCube.rgbToHSL(color.x, color.y, color.z)
        return (LumaAdjustments.wrapHue(hue), LumaAdjustments.clamp(magnitude * 1.4, 0, 0.6))
    }

    // MARK: - Stage 3: refinement

    /// Coordinate descent over the global sliders, scored by rendering the
    /// photo and comparing signatures. Bounded on purpose: this is a polish
    /// pass over an already-close seed, not a search.
    static func refine(_ base: LumaAdjustments,
                       probe: SolverProbe,
                       reference: ImageSignature,
                       passes: Int = 1) -> LumaAdjustments {
        let tunable: [WritableKeyPath<LumaAdjustments, Float>] = [
            \.exposure, \.contrast, \.blackPoint, \.whitePoint,
            \.shadows, \.highlights, \.warmth, \.tint, \.saturation, \.vibrance,
        ]
        let steps: [Float] = [0.18, 0.06]

        var best = base
        guard var bestScore = probe.signature(for: best).map({ distance($0, reference) }) else { return base }
        guard bestScore > convergedDistance else { return best }

        for _ in 0..<passes {
            for step in steps {
                for keyPath in tunable {
                    for direction in [step, -step] {
                        var candidate = best
                        let moved = LumaAdjustments.clamp(best[keyPath: keyPath] + direction, -1, 1)
                        guard moved != best[keyPath: keyPath] else { continue }
                        candidate[keyPath: keyPath] = moved
                        guard let signature = probe.signature(for: candidate) else { continue }
                        let score = distance(signature, reference)
                        if score < bestScore * 0.999 {
                            bestScore = score
                            best = candidate
                        }
                    }
                }
            }
        }
        return best
    }

    /// How far apart two looks are. Weighted toward the things people read
    /// as "style": overall tone, colour cast, and how saturated it feels.
    static func distance(_ a: ImageSignature, _ b: ImageSignature) -> Float {
        var total: Float = 0
        total += histogramDistance(a.luminanceHistogram, b.luminanceHistogram) * 1.0
        total += histogramDistance(a.redHistogram, b.redHistogram) * 0.6
        total += histogramDistance(a.greenHistogram, b.greenHistogram) * 0.6
        total += histogramDistance(a.blueHistogram, b.blueHistogram) * 0.6
        total += abs(a.meanChroma - b.meanChroma) * 3.0
        total += abs(a.lowChromaMean - b.lowChromaMean) * 1.5
        total += abs(a.highChromaMean - b.highChromaMean) * 1.5
        total += simd_length(a.shadowCast - b.shadowCast) * 0.8
        total += simd_length(a.highlightCast - b.highlightCast) * 0.8
        return total
    }

    /// Earth-mover distance on the cumulative distributions — much more
    /// stable than a bin-by-bin difference when the two images have
    /// genuinely different content.
    private static func histogramDistance(_ a: [Float], _ b: [Float]) -> Float {
        let cdfA = ImageSignature.cumulative(a)
        let cdfB = ImageSignature.cumulative(b)
        var total: Float = 0
        for i in cdfA.indices { total += abs(cdfA[i] - cdfB[i]) }
        return total / Float(max(cdfA.count, 1))
    }
}

// MARK: - Render probe

/// Holds one downsampled copy of the photo and renders candidate recipes
/// onto it. Reusing the context, the CIImage and the output buffer is what
/// makes a hundred-render search affordable on device.
final class SolverProbe {
    private let renderer: LumaRenderer
    private let context: CIContext
    private let image: CIImage
    private let width: Int
    private let height: Int
    private var buffer: [UInt8]
    /// Per-pixel mask weight, or nil for the whole frame.
    private let weights: [Float]?

    /// Fails when the photo cannot be read, or when `mask` is given and
    /// produces nothing to measure.
    ///
    /// `ignoringVoid` leaves out the empty part of a reference — near-black
    /// or near-white pixels — when it is a large part of the frame. A photo
    /// that is mostly night sky or overexposed backdrop carries its look in
    /// what is left; matching the void as well drags every slider to an end.
    init?(image source: UIImage, size: Int = StyleSolver.analysisSize, mask: LumaMask? = nil,
          ignoringVoid: Bool = false) {
        guard let scaled = source.scaleImage(toLongEdge: CGFloat(size)),
              let cgImage = scaled.fixOrientation().cgImage else { return nil }
        self.width = cgImage.width
        self.height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        self.image = CIImage(cgImage: cgImage)
        self.buffer = [UInt8](repeating: 0, count: width * height * 4)
        self.context = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) as Any,
            .cacheIntermediates: false,
        ])
        self.renderer = LumaRenderer(context: context)

        if let mask {
            // Measured once, on the untouched photo. Recomputing the region
            // as the sliders move would let the thing being optimized move
            // underneath the optimizer — a luminance mask would slide up the
            // tone range every time exposure was raised.
            guard let weights = Self.weights(for: mask,
                                             image: image,
                                             context: context,
                                             width: width,
                                             height: height) else { return nil }
            self.weights = weights
        } else if ignoringVoid {
            self.weights = Self.contentWeights(image: image, context: context, width: width, height: height)
        } else {
            self.weights = nil
        }
    }

    /// The fraction of a frame that has to be void before it is left out.
    static let voidShare: Float = 0.35

    private static func contentWeights(image: CIImage, context: CIContext, width: Int, height: Int) -> [Float]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: width * 4,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBA8, colorSpace: space)
        }
        let count = width * height
        var weights = [Float](repeating: 1, count: count)
        var void = 0
        for i in 0..<count {
            let r = Float(pixels[i * 4]), g = Float(pixels[i * 4 + 1]), b = Float(pixels[i * 4 + 2])
            let luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
            if luma < 0.03 || luma > 0.97 {
                weights[i] = 0
                void += 1
            }
        }
        // Mostly content already, or nothing but void: measure the whole frame.
        guard Float(void) / Float(count) > voidShare, count - void >= count / 20 else { return nil }
        return weights
    }

    private static func weights(for mask: LumaMask,
                                image: CIImage,
                                context: CIContext,
                                width: Int,
                                height: Int) -> [Float]? {
        let layer = MaskedLayer(mask: mask)
        guard let maskImage = MaskRenderer.mask(for: layer,
                                                source: image,
                                                current: image,
                                                extent: image.extent,
                                                cache: MaskCache()) else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(maskImage,
                           toBitmap: base,
                           rowBytes: width * 4,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBA8,
                           colorSpace: space)
        }

        var weights = [Float](repeating: 0, count: width * height)
        var total: Float = 0
        for i in 0..<(width * height) {
            let weight = Float(pixels[i * 4 + 3]) / 255
            weights[i] = weight
            total += weight
        }
        // Too little coverage to describe a look with.
        guard total >= 8 else { return nil }
        return weights
    }

    func signature(for adjustments: LumaAdjustments) -> ImageSignature? {
        let output = renderer.apply(adjustments, to: image)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(output,
                           toBitmap: base,
                           rowBytes: width * 4,
                           bounds: bounds,
                           format: .RGBA8,
                           colorSpace: space)
        }
        return ImageSignature.make(rgba: buffer, pixelCount: width * height, weights: weights)
    }
}

extension UIImage {
    /// Scales so the long edge is `longEdge`, never upscaling.
    func scaleImage(toLongEdge longEdge: CGFloat) -> UIImage? {
        let currentLongEdge = max(size.width, size.height)
        guard currentLongEdge > 0 else { return nil }
        let factor = min(longEdge / currentLongEdge, 1)
        let target = CGSize(width: max((size.width * factor).rounded(), 1),
                            height: max((size.height * factor).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
