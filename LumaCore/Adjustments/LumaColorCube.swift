//
//  LumaColorCube.swift
//  Luma
//
//  The colour half of the developer controls — the eight-band hue/
//  saturation/luminance mixer and split toning — baked into a 3D lookup
//  cube for `CIColorCubeWithColorSpace`.
//
//  Using a cube rather than a hand-written kernel keeps the build plain
//  (no .ci.metal, no extra build rules) while still running the whole
//  mixer in a single GPU pass. The cube is rebuilt only when the mixer or
//  split-toning values actually change.
//

import Foundation
import CoreImage

enum LumaColorCube {

    /// 32 per axis: 32³ × 4 floats = 512 KB, well inside Core Image's limit
    /// and fine to rebuild on a slider drag (a few milliseconds).
    static let dimension = 32

    /// How far a full-strength band hue slider rotates a hue, in degrees.
    private static let maxHueShiftDegrees: Float = 30

    // MARK: - Cache

    private static let lock = NSLock()
    private static var cachedKey: String?
    private static var cachedData: Data?

    /// Cube data for the colour half of `adjustments`, or nil when both the
    /// mixer and split toning are at their defaults (nothing to do).
    static func data(for adjustments: LumaAdjustments) -> Data? {
        guard adjustments.hasColorWork else { return nil }
        let key = cacheKey(for: adjustments)
        lock.lock()
        if key == cachedKey, let cached = cachedData {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let built = build(mixer: adjustments.colorMixer,
                          toning: adjustments.splitToning,
                          monochrome: adjustments.blackAndWhite)
        lock.lock()
        cachedKey = key
        cachedData = built
        lock.unlock()
        return built
    }

    private static func cacheKey(for a: LumaAdjustments) -> String {
        var parts: [String] = []
        for band in a.colorMixer.bands {
            parts.append("\(band.hue),\(band.saturation),\(band.luminance)")
        }
        let t = a.splitToning
        parts.append("\(t.shadowHue),\(t.shadowStrength),\(t.highlightHue),\(t.highlightStrength),\(t.balance)")
        parts.append(a.blackAndWhite ? "mono" : "colour")
        return parts.joined(separator: "|")
    }

    // MARK: - Band weights

    /// Tent weights over the eight band centres, forming a partition of
    /// unity: a hue exactly on a centre gets that band alone, a hue between
    /// two centres splits proportionally, and the weights always sum to 1.
    /// Band centres, cached: the cube builder asks for weights 32 768 times.
    private static let bandCenters: [Float] = HueBand.allCases.map(\.centerDegrees)

    static func bandWeights(forHueDegrees hue: Float) -> [Float] {
        let centers = bandCenters
        var weights = [Float](repeating: 0, count: centers.count)
        let h = LumaAdjustments.wrapHue(hue)

        // Exactly one half-open segment [centre_i, centre_i+1) contains the
        // hue; splitting it linearly is what makes the weights sum to 1.
        for i in centers.indices {
            let next = (i + 1) % centers.count
            let lo = centers[i]
            var hi = centers[next]
            if hi <= lo { hi += 360 }
            var x = h
            if x < lo { x += 360 }
            guard x >= lo, x < hi else { continue }
            let t = (x - lo) / (hi - lo)
            weights[i] += 1 - t
            weights[next] += t
            break
        }
        return weights
    }

    // MARK: - HSL

    static func rgbToHSL(_ r: Float, _ g: Float, _ b: Float) -> (h: Float, s: Float, l: Float) {
        let maxV = max(r, max(g, b))
        let minV = min(r, min(g, b))
        let l = (maxV + minV) / 2
        let delta = maxV - minV
        guard delta > 1e-6 else { return (0, 0, l) }
        let s = l > 0.5 ? delta / max(2 - maxV - minV, 1e-6) : delta / max(maxV + minV, 1e-6)
        var h: Float
        if maxV == r {
            h = (g - b) / delta + (g < b ? 6 : 0)
        } else if maxV == g {
            h = (b - r) / delta + 2
        } else {
            h = (r - g) / delta + 4
        }
        return (h * 60, s, l)
    }

    static func hslToRGB(_ h: Float, _ s: Float, _ l: Float) -> (r: Float, g: Float, b: Float) {
        guard s > 1e-6 else { return (l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        let hk = LumaAdjustments.wrapHue(h) / 360

        func channel(_ t0: Float) -> Float {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6 }
            return p
        }
        return (channel(hk + 1.0 / 3.0), channel(hk), channel(hk - 1.0 / 3.0))
    }

    // MARK: - Per-pixel transform

    /// The mixer + split toning applied to one sRGB triple. Exposed so the
    /// solver and the tests can evaluate it without building a whole cube.
    static func transform(r: Float, g: Float, b: Float,
                          mixer: ColorMixer,
                          toning: SplitToning,
                          monochrome: Bool = false) -> (Float, Float, Float) {
        var (h, s, l) = rgbToHSL(r, g, b)

        if !mixer.isIdentity, s > 1e-4 {
            let weights = bandWeights(forHueDegrees: h)
            var hueShift: Float = 0
            var satGain: Float = 0
            var lumGain: Float = 0
            for i in weights.indices where weights[i] > 0 {
                let band = mixer.bands[i]
                hueShift += weights[i] * band.hue
                satGain += weights[i] * band.saturation
                lumGain += weights[i] * band.luminance
            }
            // Grey pixels have no meaningful hue, so scale the whole mixer by
            // how colourful the pixel actually is.
            let colorfulness = min(s * 2, 1)
            h += hueShift * maxHueShiftDegrees * colorfulness
            s = min(max(s * (1 + satGain * colorfulness), 0), 1)
            l = min(max(l + lumGain * 0.30 * colorfulness, 0), 1)
        }

        var (outR, outG, outB) = hslToRGB(h, s, l)

        if monochrome {
            // Rec.709 luminance of the *mixed* colour, so a band pushed
            // brighter or darker in the mixer lands as a lighter or darker
            // grey — that is what makes a red filter darken a blue sky.
            let grey = LumaToneMap.luminance(outR, outG, outB)
            outR = grey
            outG = grey
            outB = grey
        }

        if !toning.isIdentity {
            let pivot = min(max(0.5 + toning.balance * 0.35, 0.1), 0.9)
            let shadowWeight = 1 - smoothstep(0, pivot, l)
            let highlightWeight = smoothstep(pivot, 1, l)
            if toning.shadowStrength > 0 {
                let tint = hslToRGB(toning.shadowHue, 1, 0.5)
                let amount = toning.shadowStrength * shadowWeight * 0.45
                outR += (tint.r - l) * amount
                outG += (tint.g - l) * amount
                outB += (tint.b - l) * amount
            }
            if toning.highlightStrength > 0 {
                let tint = hslToRGB(toning.highlightHue, 1, 0.5)
                let amount = toning.highlightStrength * highlightWeight * 0.45
                outR += (tint.r - l) * amount
                outG += (tint.g - l) * amount
                outB += (tint.b - l) * amount
            }
        }

        return (min(max(outR, 0), 1), min(max(outG, 0), 1), min(max(outB, 0), 1))
    }

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / max(edge1 - edge0, 1e-6), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: - Cube construction

    private static func build(mixer: ColorMixer, toning: SplitToning, monochrome: Bool) -> Data {
        let n = dimension
        let denominator = Float(n - 1)
        var cube = [Float](repeating: 0, count: n * n * n * 4)
        var offset = 0
        // Core Image walks the cube with blue as the slowest axis.
        for bIndex in 0..<n {
            let b = Float(bIndex) / denominator
            for gIndex in 0..<n {
                let g = Float(gIndex) / denominator
                for rIndex in 0..<n {
                    let r = Float(rIndex) / denominator
                    let (outR, outG, outB) = transform(r: r, g: g, b: b, mixer: mixer,
                                                       toning: toning, monochrome: monochrome)
                    cube[offset + 0] = outR
                    cube[offset + 1] = outG
                    cube[offset + 2] = outB
                    cube[offset + 3] = 1
                    offset += 4
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

// MARK: - Defringe

extension LumaColorCube {

    /// Hues a lens fringe actually lands on: violet on one side of an edge,
    /// cyan on the other.
    private static let fringeHues: [Float] = [285, 190]
    private static let fringeHalfWidth: Float = 40

    private static let defringeLock = NSLock()
    private static var cachedDefringeKey: Float?
    private static var cachedDefringeCube: Data?

    /// A cube that desaturates fringe colours and leaves everything else.
    static func defringeCube(amount: Float) -> Data? {
        guard amount > 0 else { return nil }
        defringeLock.lock()
        if amount == cachedDefringeKey, let cached = cachedDefringeCube {
            defringeLock.unlock()
            return cached
        }
        defringeLock.unlock()

        let n = dimension
        let denominator = Float(n - 1)
        var cube = [Float](repeating: 0, count: n * n * n * 4)
        var offset = 0
        for bIndex in 0..<n {
            let b = Float(bIndex) / denominator
            for gIndex in 0..<n {
                let g = Float(gIndex) / denominator
                for rIndex in 0..<n {
                    let r = Float(rIndex) / denominator
                    let (hue, saturation, lightness) = rgbToHSL(r, g, b)
                    var closeness: Float = 0
                    for centre in fringeHues {
                        var distance = abs(LumaAdjustments.wrapHue(hue) - centre)
                        if distance > 180 { distance = 360 - distance }
                        closeness = max(closeness, 1 - min(distance / fringeHalfWidth, 1))
                    }
                    let pulled = saturation * (1 - amount * closeness)
                    let (outR, outG, outB) = hslToRGB(hue, pulled, lightness)
                    cube[offset + 0] = outR
                    cube[offset + 1] = outG
                    cube[offset + 2] = outB
                    cube[offset + 3] = 1
                    offset += 4
                }
            }
        }
        let built = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        defringeLock.lock()
        cachedDefringeKey = amount
        cachedDefringeCube = built
        defringeLock.unlock()
        return built
    }
}
