//
//  LumaToneMap.swift
//  Luma
//
//  The tonal half of the pipeline, expressed as a pure function.
//
//  Every Light slider plus the tone curves collapse into one per-channel
//  transfer function. Keeping it a plain `Float -> Float` (instead of a
//  chain of CIFilters) buys three things: one GPU pass instead of eight,
//  exact agreement between the preview and the saved render, and a tonal
//  model the solver can evaluate thousands of times on the CPU while it
//  fits a style.
//

import Foundation

enum LumaToneMap {

    /// Number of entries in the lookup table handed to `CIColorCurves`.
    static let tableSize = 256

    // MARK: - sRGB transfer

    @inline(__always)
    static func srgbToLinear(_ v: Float) -> Float {
        v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
    }

    @inline(__always)
    static func linearToSRGB(_ v: Float) -> Float {
        v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055
    }

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: - The shadow/highlight kernel

    /// How tightly the kernel hugs the dark end.
    private static let kernelSigma: Float = 0.15
    /// Mean of e^(-v/σ) over 0…1. Subtracting it is what pins the curve back
    /// to the diagonal at v = 1, so the kernel bulges without dragging the
    /// whole range with it.
    private static let kernelMean: Float = kernelSigma * (1 - expf(-1 / kernelSigma))

    /// A tone bump concentrated at the dark end, fixed at both ends.
    ///
    /// Written as the integral of `1 + a·(e^(-v/σ) − mean)`, a derivative
    /// that stays strictly positive for every `a` in the range the sliders
    /// can produce. That makes the curve monotone *by construction* rather
    /// than by luck — the earlier mask-and-blend form folded back around a
    /// quarter tone at full deflection, which posterizes shadows and makes
    /// the solver's bisection (which assumes monotonicity) unsound.
    @inline(__always)
    static func toneKernel(_ v: Float, amount a: Float) -> Float {
        guard a != 0 else { return v }
        return v + a * (kernelSigma * (1 - expf(-v / kernelSigma)) - kernelMean * v)
    }

    // MARK: - The transfer function

    /// Applies every tonal adjustment to a single channel value in 0…1.
    ///
    /// `channelCurve` is the per-channel curve (red/green/blue); the master
    /// curve is applied first so a per-channel tweak layers on top of it,
    /// which is the ordering every curve-based editor uses.
    static func map(_ input: Float, with a: LumaAdjustments, channelCurve: ToneCurvePoints) -> Float {
        var v = min(max(input, 0), 1)

        // 1. Exposure — the one adjustment that is only physically meaningful
        //    in linear light, so it happens there and comes straight back.
        if a.exposure != 0 {
            let linear = srgbToLinear(v) * powf(2, a.exposure * 3)
            v = linearToSRGB(min(linear, 16))
        }

        // 2. Black and white point: remap the ends of the range.
        if a.blackPoint > 0 {
            let b = a.blackPoint * 0.2
            v = max(0, v - b) / (1 - b)
        } else if a.blackPoint < 0 {
            let lift = -a.blackPoint * 0.15
            v = lift + v * (1 - lift)
        }
        if a.whitePoint > 0 {
            v = min(1, v / (1 - a.whitePoint * 0.2))
        } else if a.whitePoint < 0 {
            v *= (1 + a.whitePoint * 0.15)
        }

        // 3. Shadows and highlights. Highlights are the same kernel viewed
        //    from the other end, which is why the value is reflected around
        //    the midpoint instead of needing a second formula.
        if a.shadows != 0 {
            v = toneKernel(v, amount: a.shadows > 0 ? a.shadows * 2.6 : a.shadows)
        }
        if a.highlights != 0 {
            let amount = a.highlights > 0 ? -a.highlights : -a.highlights * 2.6
            v = 1 - toneKernel(1 - v, amount: amount)
        }

        // 4. Brilliance: Photos' "open up the picture" control — lift the
        //    shadows and pull the highlights back at the same time.
        if a.brilliance != 0 {
            v = toneKernel(v, amount: a.brilliance > 0 ? a.brilliance * 1.8 : a.brilliance * 0.9)
            v = 1 - toneKernel(1 - v, amount: a.brilliance * 0.9)
        }

        v = min(max(v, 0), 1)

        // 5. Contrast as an S-curve blend (positive) or a flatten toward the
        //    midpoint (negative). Neither form clips.
        if a.contrast > 0 {
            v = v + (smoothstep(0, 1, v) - v) * a.contrast
        } else if a.contrast < 0 {
            v = v + ((v * 0.5 + 0.25) - v) * (-a.contrast)
        }

        // 6. Brightness as gamma — brightens the midtones without crushing
        //    either end, which is what the Photos slider does.
        if a.brightness != 0 {
            v = powf(max(v, 0), 1 / (1 + a.brightness * 0.65))
        }

        // 7. The curves themselves: master, then this channel's own.
        if !a.curves.master.isIdentity { v = a.curves.master.value(at: v) }
        if !channelCurve.isIdentity { v = channelCurve.value(at: v) }

        return min(max(v, 0), 1)
    }

    /// True when the tonal half of `a` is a no-op, so the renderer can skip
    /// the curves pass entirely.
    static func isIdentity(_ a: LumaAdjustments) -> Bool {
        a.exposure == 0 && a.blackPoint == 0 && a.whitePoint == 0 &&
        a.shadows == 0 && a.highlights == 0 && a.brilliance == 0 &&
        a.contrast == 0 && a.brightness == 0 && a.curves.isIdentity
    }

    /// Builds the interleaved RGB float table `CIColorCurves` consumes.
    static func curvesData(for a: LumaAdjustments) -> Data {
        var table = [Float](repeating: 0, count: tableSize * 3)
        let denominator = Float(tableSize - 1)
        for i in 0..<tableSize {
            let x = Float(i) / denominator
            table[i * 3 + 0] = map(x, with: a, channelCurve: a.curves.red)
            table[i * 3 + 1] = map(x, with: a, channelCurve: a.curves.green)
            table[i * 3 + 2] = map(x, with: a, channelCurve: a.curves.blue)
        }
        return table.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Luminance of an sRGB triple using Rec.709 weights.
    @inline(__always)
    static func luminance(_ r: Float, _ g: Float, _ b: Float) -> Float {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}
