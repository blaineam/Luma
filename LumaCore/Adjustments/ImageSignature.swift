//
//  ImageSignature.swift
//  Luma
//
//  A compact, comparable description of how a photo *looks*.
//
//  The solver never compares images pixel to pixel — two photos of
//  different subjects would never agree. It compares these signatures:
//  tonal distribution, white balance, how chroma is spread, what each hue
//  family is doing, and what colour the shadows and highlights sit at.
//  Those are the things a "style" actually is.
//

import Foundation
import CoreGraphics
import UIKit
import simd

/// Per-hue-family statistics, used to drive the colour mixer.
struct HueBandStatistics: Equatable {
    /// Share of the image's chromatic pixels that fall in this band (0…1).
    var weight: Float = 0
    var meanSaturation: Float = 0
    var meanLuminance: Float = 0
    /// Mean signed distance, in degrees, from the band centre.
    var meanHueOffset: Float = 0
}

struct ImageSignature: Equatable {

    static let binCount = 64
    /// Long-edge the analysis runs at. Small on purpose: style is a global
    /// property, and 160² keeps a full solve well under a frame budget.
    static let analysisSize = 160

    /// Normalized histograms (each sums to 1).
    var luminanceHistogram: [Float]
    var redHistogram: [Float]
    var greenHistogram: [Float]
    var blueHistogram: [Float]

    var meanRGB: SIMD3<Float>
    var meanLuminance: Float
    var standardDeviation: Float

    /// HSL saturation averaged over all pixels, and over the least- and
    /// most-saturated thirds — the split is what separates a saturation
    /// change from a vibrance one.
    var meanChroma: Float
    var lowChromaMean: Float
    var highChromaMean: Float

    /// Mean colour of the darkest and brightest fifths, normalized so only
    /// the *cast* remains (each is divided by its own luminance).
    var shadowCast: SIMD3<Float>
    var highlightCast: SIMD3<Float>

    var bands: [HueBandStatistics]

    // MARK: - Extraction

    /// Builds a signature from an image. Returns nil only when the bitmap
    /// cannot be drawn at all.
    static func make(from image: UIImage, size: Int = ImageSignature.analysisSize) -> ImageSignature? {
        guard let cgImage = image.fixOrientation().cgImage else { return nil }
        return make(from: cgImage, size: size)
    }

    static func make(from cgImage: CGImage, size: Int = ImageSignature.analysisSize) -> ImageSignature? {
        let aspect = CGFloat(cgImage.height) / CGFloat(max(cgImage.width, 1))
        var width = size
        var height = Int((CGFloat(size) * aspect).rounded())
        if aspect > 1 {
            height = size
            width = Int((CGFloat(size) / max(aspect, 0.0001)).rounded())
        }
        width = max(width, 1)
        height = max(height, 1)

        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard let context = CGContext(data: &buffer,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return make(rgba: buffer, pixelCount: width * height)
    }

    /// The analysis proper, kept separate so tests can feed synthetic pixels.
    ///
    /// `weights` restricts the analysis to part of the photo: each pixel
    /// contributes in proportion to its mask value, so a signature can
    /// describe "the subject" or "the sky" rather than the whole frame.
    /// Weighting rather than cropping is what keeps a soft mask soft — a
    /// half-masked pixel counts half, instead of being in or out.
    static func make(rgba: [UInt8], pixelCount: Int, weights: [Float]? = nil) -> ImageSignature? {
        guard pixelCount > 0, rgba.count >= pixelCount * 4 else { return nil }
        if let weights, weights.count < pixelCount { return nil }

        var lumHistogram = [Float](repeating: 0, count: binCount)
        var rHistogram = [Float](repeating: 0, count: binCount)
        var gHistogram = [Float](repeating: 0, count: binCount)
        var bHistogram = [Float](repeating: 0, count: binCount)

        var sumRGB = SIMD3<Float>(repeating: 0)
        var sumLuminance: Float = 0
        var sumLuminanceSquared: Float = 0
        var totalWeight: Float = 0
        var chromas = [(value: Float, weight: Float)]()
        chromas.reserveCapacity(pixelCount)

        var bandWeight = [Float](repeating: 0, count: HueBand.allCases.count)
        var bandSaturation = [Float](repeating: 0, count: HueBand.allCases.count)
        var bandLuminance = [Float](repeating: 0, count: HueBand.allCases.count)
        var bandHueOffset = [Float](repeating: 0, count: HueBand.allCases.count)
        let bandCenters = HueBand.allCases.map(\.centerDegrees)

        // Shadow/highlight casts are accumulated over fixed tonal slices —
        // a percentile pass would need a second loop for no real benefit.
        var shadowSum = SIMD3<Float>(repeating: 0)
        var shadowCount: Float = 0
        var highlightSum = SIMD3<Float>(repeating: 0)
        var highlightCount: Float = 0

        let scale = Float(binCount - 1)
        for i in 0..<pixelCount {
            let weight = weights?[i] ?? 1
            // Below this a pixel contributes nothing measurable and the HSL
            // conversion is wasted work — masks are mostly empty.
            guard weight > 0.004 else { continue }

            let o = i * 4
            let r = Float(rgba[o]) / 255
            let g = Float(rgba[o + 1]) / 255
            let b = Float(rgba[o + 2]) / 255
            let l = LumaToneMap.luminance(r, g, b)

            totalWeight += weight
            sumRGB += SIMD3<Float>(r, g, b) * weight
            sumLuminance += l * weight
            sumLuminanceSquared += l * l * weight

            lumHistogram[Int(l * scale + 0.5)] += weight
            rHistogram[Int(r * scale + 0.5)] += weight
            gHistogram[Int(g * scale + 0.5)] += weight
            bHistogram[Int(b * scale + 0.5)] += weight

            let (hue, saturation, lightness) = LumaColorCube.rgbToHSL(r, g, b)
            chromas.append((saturation, weight))

            if saturation > 0.08 {
                let bandWeights = LumaColorCube.bandWeights(forHueDegrees: hue)
                for k in bandWeights.indices where bandWeights[k] > 0 {
                    let w = bandWeights[k] * saturation * weight
                    bandWeight[k] += w
                    bandSaturation[k] += w * saturation
                    bandLuminance[k] += w * lightness
                    var offset = hue - bandCenters[k]
                    if offset > 180 { offset -= 360 }
                    if offset < -180 { offset += 360 }
                    bandHueOffset[k] += w * offset
                }
            }

            if l < 0.2 {
                shadowSum += SIMD3<Float>(r, g, b) * weight
                shadowCount += weight
            } else if l > 0.8 {
                highlightSum += SIMD3<Float>(r, g, b) * weight
                highlightCount += weight
            }
        }

        // A mask that covers almost nothing cannot describe a look; saying
        // so beats returning statistics drawn from a handful of pixels.
        guard totalWeight >= 8 else { return nil }

        let count = totalWeight
        let mean = sumRGB / count
        let meanLuminance = sumLuminance / count
        let variance = max(sumLuminanceSquared / count - meanLuminance * meanLuminance, 0)

        // Weighted thirds: split by mass, not by pixel count, so a soft mask
        // does not let barely-included pixels swing the ends.
        chromas.sort { $0.value < $1.value }
        let thirdMass = count / 3
        var lowSum: Float = 0, lowMass: Float = 0
        var running: Float = 0
        for entry in chromas {
            if running >= thirdMass { break }
            let used = min(entry.weight, thirdMass - running)
            lowSum += entry.value * used
            lowMass += used
            running += used
        }
        var highSum: Float = 0, highMass: Float = 0
        running = 0
        for entry in chromas.reversed() {
            if running >= thirdMass { break }
            let used = min(entry.weight, thirdMass - running)
            highSum += entry.value * used
            highMass += used
            running += used
        }
        let lowChroma = lowMass > 0 ? lowSum / lowMass : 0
        let highChroma = highMass > 0 ? highSum / highMass : 0
        let meanChroma = chromas.reduce(Float(0)) { $0 + $1.value * $1.weight } / count

        var bands = [HueBandStatistics](repeating: HueBandStatistics(), count: HueBand.allCases.count)
        let totalBandWeight = max(bandWeight.reduce(0, +), 1e-6)
        for k in bands.indices where bandWeight[k] > 1e-6 {
            bands[k] = HueBandStatistics(weight: bandWeight[k] / totalBandWeight,
                                         meanSaturation: bandSaturation[k] / bandWeight[k],
                                         meanLuminance: bandLuminance[k] / bandWeight[k],
                                         meanHueOffset: bandHueOffset[k] / bandWeight[k])
        }

        return ImageSignature(
            luminanceHistogram: normalize(lumHistogram, count: count),
            redHistogram: normalize(rHistogram, count: count),
            greenHistogram: normalize(gHistogram, count: count),
            blueHistogram: normalize(bHistogram, count: count),
            meanRGB: mean,
            meanLuminance: meanLuminance,
            standardDeviation: variance.squareRoot(),
            meanChroma: meanChroma,
            lowChromaMean: lowChroma,
            highChromaMean: highChroma,
            shadowCast: normalizeCast(shadowSum, count: shadowCount),
            highlightCast: normalizeCast(highlightSum, count: highlightCount),
            bands: bands
        )
    }

    private static func normalize(_ histogram: [Float], count: Float) -> [Float] {
        histogram.map { $0 / count }
    }

    /// Divides a mean colour by its own luminance so what is left is the
    /// colour *cast*, independent of how bright that tonal slice happens to
    /// be. Returns neutral when the slice was empty.
    private static func normalizeCast(_ sum: SIMD3<Float>, count: Float) -> SIMD3<Float> {
        guard count > 1e-4 else { return SIMD3<Float>(1, 1, 1) }
        let mean = sum / count
        let luminance = LumaToneMap.luminance(mean.x, mean.y, mean.z)
        guard luminance > 1e-4 else { return SIMD3<Float>(1, 1, 1) }
        return mean / luminance
    }

    // MARK: - Queries

    /// Value at percentile `p` (0…1) of the luminance distribution.
    func luminancePercentile(_ p: Float) -> Float {
        Self.percentile(p, in: luminanceHistogram)
    }

    static func percentile(_ p: Float, in histogram: [Float]) -> Float {
        let target = min(max(p, 0), 1)
        var cumulative: Float = 0
        let scale = Float(histogram.count - 1)
        for (index, value) in histogram.enumerated() {
            let next = cumulative + value
            if next >= target {
                // Interpolate inside the bin so percentiles stay smooth even
                // at this bin count.
                let withinBin = value > 1e-8 ? (target - cumulative) / value : 0.5
                return (Float(index) + withinBin - 0.5).clampedToUnitScale(scale)
            }
            cumulative = next
        }
        return 1
    }

    /// Maps `value` through the transform that turns this histogram's
    /// distribution into `reference`'s — the classic histogram-matching
    /// lookup, which the solver then reduces to five curve control points.
    static func histogramMatch(_ value: Float, source: [Float], reference: [Float]) -> Float {
        let cdf = cumulative(source)
        let referenceCDF = cumulative(reference)
        let scale = Float(source.count - 1)
        let position = min(max(value, 0), 1) * scale
        let lowIndex = min(Int(position), source.count - 1)
        let highIndex = min(lowIndex + 1, source.count - 1)
        let t = position - Float(lowIndex)
        let probability = cdf[lowIndex] * (1 - t) + cdf[highIndex] * t
        return inverseCDF(probability, of: referenceCDF)
    }

    static func cumulative(_ histogram: [Float]) -> [Float] {
        var result = [Float](repeating: 0, count: histogram.count)
        var running: Float = 0
        for i in histogram.indices {
            running += histogram[i]
            result[i] = running
        }
        // Guard against a histogram that does not quite sum to 1.
        if let last = result.last, last > 1e-6, abs(last - 1) > 1e-4 {
            for i in result.indices { result[i] /= last }
        }
        return result
    }

    private static func inverseCDF(_ probability: Float, of cdf: [Float]) -> Float {
        let scale = Float(cdf.count - 1)
        let target = min(max(probability, 0), 1)
        var previous: Float = 0
        for (index, value) in cdf.enumerated() {
            if value >= target {
                let span = value - previous
                let withinBin = span > 1e-8 ? (target - previous) / span : 0.5
                return min(max((Float(index) - 1 + withinBin) / scale, 0), 1)
            }
            previous = value
        }
        return 1
    }
}

private extension Float {
    func clampedToUnitScale(_ scale: Float) -> Float {
        min(max(self / scale, 0), 1)
    }
}
