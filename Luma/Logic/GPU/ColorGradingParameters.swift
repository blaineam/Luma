//
//  ColorGradingParameters.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import Foundation
import UIKit

/// Standard color grading parameters compatible with other photo editing software
public struct ColorGradingParameters: Codable {
    // Exposure adjustments (-5.0 to 5.0 stops)
    public var exposure: Float = 0.0
    
    // Shadow/Highlight recovery (0.0 to 100.0)
    public var highlights: Float = 0.0
    public var shadows: Float = 0.0
    
    // White balance
    public var temperature: Float = 0.0    // -100 to 100 (warm to cool)
    public var tint: Float = 0.0           // -100 to 100 (magenta to green)
    
    // Tone curve adjustments
    public var blacks: Float = 0.0         // -100 to 100
    public var whites: Float = 0.0         // -100 to 100
    public var contrast: Float = 0.0       // -100 to 100
    public var clarity: Float = 0.0        // -100 to 100
    
    // Color grading (lift, gamma, gain for shadows, midtones, highlights)
    public var shadowTint: SIMD3<Float> = SIMD3<Float>(0, 0, 0)      // RGB adjustments
    public var midtoneTint: SIMD3<Float> = SIMD3<Float>(0, 0, 0)     // RGB adjustments  
    public var highlightTint: SIMD3<Float> = SIMD3<Float>(0, 0, 0)   // RGB adjustments
    
    // Saturation and vibrance
    public var saturation: Float = 0.0     // -100 to 100
    public var vibrance: Float = 0.0       // -100 to 100
    
    public init() {}

    /// Sanitizes a Float for safe XML embedding, replacing NaN/Infinity with 0.
    private func xmlSafe(_ value: Float) -> String {
        guard value.isFinite else { return "0" }
        return "\(value)"
    }

    /// Sanitizes an Int for safe XML embedding.
    private func xmlSafe(_ value: Int) -> String {
        return "\(value)"
    }

    /// Export parameters in Adobe Lightroom compatible format
    public func toLightroomXMP() -> String {
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about=""
                xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/">
              <crs:Exposure2012>\(xmlSafe(exposure))</crs:Exposure2012>
              <crs:Highlights2012>\(xmlSafe(highlights))</crs:Highlights2012>
              <crs:Shadows2012>\(xmlSafe(shadows))</crs:Shadows2012>
              <crs:Temperature>\(xmlSafe(5500 + Int(temperature * 15)))</crs:Temperature>
              <crs:Tint>\(xmlSafe(tint))</crs:Tint>
              <crs:Blacks2012>\(xmlSafe(blacks))</crs:Blacks2012>
              <crs:Whites2012>\(xmlSafe(whites))</crs:Whites2012>
              <crs:Contrast2012>\(xmlSafe(contrast))</crs:Contrast2012>
              <crs:Clarity2012>\(xmlSafe(clarity))</crs:Clarity2012>
              <crs:Saturation>\(xmlSafe(saturation))</crs:Saturation>
              <crs:Vibrance>\(xmlSafe(vibrance))</crs:Vibrance>
              <crs:ShadowTintR>\(xmlSafe(shadowTint.x))</crs:ShadowTintR>
              <crs:ShadowTintG>\(xmlSafe(shadowTint.y))</crs:ShadowTintG>
              <crs:ShadowTintB>\(xmlSafe(shadowTint.z))</crs:ShadowTintB>
              <crs:MidtoneTintR>\(xmlSafe(midtoneTint.x))</crs:MidtoneTintR>
              <crs:MidtoneTintG>\(xmlSafe(midtoneTint.y))</crs:MidtoneTintG>
              <crs:MidtoneTintB>\(xmlSafe(midtoneTint.z))</crs:MidtoneTintB>
              <crs:HighlightTintR>\(xmlSafe(highlightTint.x))</crs:HighlightTintR>
              <crs:HighlightTintG>\(xmlSafe(highlightTint.y))</crs:HighlightTintG>
              <crs:HighlightTintB>\(xmlSafe(highlightTint.z))</crs:HighlightTintB>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        """
    }

    /// Export parameters in Final Cut Pro compatible format
    public func toFinalCutProXML() -> String {
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <fcpxml version="1.9">
          <resources>
            <effect id="color-correction" name="Color Correction">
              <parameter name="Exposure" value="\(xmlSafe(exposure))"/>
              <parameter name="Highlights" value="\(xmlSafe(highlights / 100.0))"/>
              <parameter name="Shadows" value="\(xmlSafe(shadows / 100.0))"/>
              <parameter name="Temperature" value="\(xmlSafe(temperature / 100.0))"/>
              <parameter name="Tint" value="\(xmlSafe(tint / 100.0))"/>
              <parameter name="Blacks" value="\(xmlSafe(blacks / 100.0))"/>
              <parameter name="Whites" value="\(xmlSafe(whites / 100.0))"/>
              <parameter name="Contrast" value="\(xmlSafe(contrast / 100.0))"/>
              <parameter name="Saturation" value="\(xmlSafe(saturation / 100.0))"/>
              <parameter name="Vibrance" value="\(xmlSafe(vibrance / 100.0))"/>
            </effect>
          </resources>
        </fcpxml>
        """
    }
    
    /// Export parameters as JSON for programmatic use
    public func toJSON() -> Data? {
        return try? JSONEncoder().encode(self)
    }
}

/// Analyzes two images to derive color grading parameters
public class ColorGradingAnalyzer {
    
    /// Analyzes the difference between a reference style image and a target image
    /// Returns ColorGradingParameters that can be applied to match the style
    public static func analyzeColorGrading(referenceImage: UIImage, targetImage: UIImage) -> ColorGradingParameters {
        guard let refStats = ImageStatistics.analyze(referenceImage),
              let targetStats = ImageStatistics.analyze(targetImage) else {
            return ColorGradingParameters()
        }
        
        var params = ColorGradingParameters()
        
        // Calculate exposure difference based on luminance
        let lumDiff = refStats.averageLuminance - targetStats.averageLuminance
        params.exposure = Float(lumDiff * 5.0)  // Convert to stops
        
        // Calculate contrast adjustment
        let contrastRatio = refStats.contrast / max(targetStats.contrast, 0.01)
        params.contrast = Float((contrastRatio - 1.0) * 50.0)
        
        // Calculate saturation difference
        let satDiff = refStats.averageSaturation - targetStats.averageSaturation
        params.saturation = Float(satDiff * 100.0)
        
        // Calculate color tint adjustments for shadows, midtones, highlights
        params.shadowTint = calculateTintAdjustment(refStats.shadowColor, targetStats.shadowColor)
        params.midtoneTint = calculateTintAdjustment(refStats.midtoneColor, targetStats.midtoneColor)
        params.highlightTint = calculateTintAdjustment(refStats.highlightColor, targetStats.highlightColor)
        
        // Calculate white balance adjustments
        let tempDiff = refStats.colorTemperature - targetStats.colorTemperature
        params.temperature = Float(tempDiff / 100.0)
        
        // Calculate highlight/shadow recovery
        params.highlights = Float((targetStats.highlightClipping - refStats.highlightClipping) * 100.0)
        params.shadows = Float((targetStats.shadowClipping - refStats.shadowClipping) * 100.0)

        // Clamp all parameters to their documented ranges
        params.exposure = max(-5.0, min(5.0, params.exposure))
        params.highlights = max(-100, min(100, params.highlights))
        params.shadows = max(-100, min(100, params.shadows))
        params.temperature = max(-100, min(100, params.temperature))
        params.tint = max(-100, min(100, params.tint))
        params.blacks = max(-100, min(100, params.blacks))
        params.whites = max(-100, min(100, params.whites))
        params.contrast = max(-100, min(100, params.contrast))
        params.clarity = max(-100, min(100, params.clarity))
        params.saturation = max(-100, min(100, params.saturation))
        params.vibrance = max(-100, min(100, params.vibrance))
        params.shadowTint = clamp(params.shadowTint, min: -50, max: 50)
        params.midtoneTint = clamp(params.midtoneTint, min: -50, max: 50)
        params.highlightTint = clamp(params.highlightTint, min: -50, max: 50)

        return params
    }
    
    private static func calculateTintAdjustment(_ reference: SIMD3<Float>, _ target: SIMD3<Float>) -> SIMD3<Float> {
        let diff = reference - target
        return diff * 50.0  // Scale to ±50 range
    }

    private static func clamp(_ value: SIMD3<Float>, min minVal: Float, max maxVal: Float) -> SIMD3<Float> {
        return SIMD3<Float>(
            max(minVal, min(maxVal, value.x)),
            max(minVal, min(maxVal, value.y)),
            max(minVal, min(maxVal, value.z))
        )
    }
}

/// Comprehensive image statistics for color grading analysis
private struct ImageStatistics {
    let averageLuminance: Double
    let contrast: Double
    let averageSaturation: Double
    let shadowColor: SIMD3<Float>
    let midtoneColor: SIMD3<Float>
    let highlightColor: SIMD3<Float>
    let colorTemperature: Double
    let highlightClipping: Double
    let shadowClipping: Double
    
    static func analyze(_ image: UIImage) -> ImageStatistics? {
        guard let cgImage = image.cgImage else { return nil }
        
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        
        var rawData = [UInt8](repeating: 0, count: height * width * bytesPerPixel)
        
        guard let context = CGContext(
            data: &rawData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        var totalLuminance: Double = 0
        var totalSaturation: Double = 0
        var shadowPixels: [SIMD3<Float>] = []
        var midtonePixels: [SIMD3<Float>] = []
        var highlightPixels: [SIMD3<Float>] = []
        var luminanceValues: [Double] = []
        var colorTemps: [Double] = []
        
        for i in stride(from: 0, to: rawData.count, by: 4) {
            let r = Float(rawData[i]) / 255.0
            let g = Float(rawData[i + 1]) / 255.0
            let b = Float(rawData[i + 2]) / 255.0
            
            let rgb = SIMD3<Float>(r, g, b)
            let luminance = Double(0.299 * r + 0.587 * g + 0.114 * b)
            
            totalLuminance += luminance
            luminanceValues.append(luminance)
            
            // Calculate saturation
            let maxVal = max(r, g, b)
            let minVal = min(r, g, b)
            let saturation = Double(maxVal > 0 ? (maxVal - minVal) / maxVal : 0)
            totalSaturation += saturation
            
            // Classify into shadow/midtone/highlight
            if luminance < 0.25 {
                shadowPixels.append(rgb)
            } else if luminance < 0.75 {
                midtonePixels.append(rgb)
            } else {
                highlightPixels.append(rgb)
            }
            
            // Estimate color temperature
            let colorTemp = estimateColorTemperature(r: r, g: g, b: b)
            colorTemps.append(colorTemp)
        }
        
        let pixelCount = width * height
        let avgLuminance = totalLuminance / Double(pixelCount)
        let avgSaturation = totalSaturation / Double(pixelCount)
        
        // Calculate contrast as standard deviation of luminance
        let luminanceVariance = luminanceValues.reduce(0) { sum, lum in
            let diff = lum - avgLuminance
            return sum + diff * diff
        } / Double(pixelCount)
        let contrast = sqrt(luminanceVariance)
        
        // Calculate average colors for each tonal range
        let shadowColor = averageColor(shadowPixels)
        let midtoneColor = averageColor(midtonePixels)
        let highlightColor = averageColor(highlightPixels)
        
        // Calculate average color temperature
        let avgColorTemp = colorTemps.reduce(0, +) / Double(colorTemps.count)
        
        // Calculate clipping
        let highlightClipping = Double(luminanceValues.filter { $0 > 0.95 }.count) / Double(pixelCount)
        let shadowClipping = Double(luminanceValues.filter { $0 < 0.05 }.count) / Double(pixelCount)
        
        return ImageStatistics(
            averageLuminance: avgLuminance,
            contrast: contrast,
            averageSaturation: avgSaturation,
            shadowColor: shadowColor,
            midtoneColor: midtoneColor,
            highlightColor: highlightColor,
            colorTemperature: avgColorTemp,
            highlightClipping: highlightClipping,
            shadowClipping: shadowClipping
        )
    }
    
    private static func averageColor(_ pixels: [SIMD3<Float>]) -> SIMD3<Float> {
        guard !pixels.isEmpty else { return SIMD3<Float>(0, 0, 0) }
        let sum = pixels.reduce(SIMD3<Float>(0, 0, 0)) { $0 + $1 }
        return sum / Float(pixels.count)
    }
    
    private static func estimateColorTemperature(r: Float, g: Float, b: Float) -> Double {
        // Simplified color temperature estimation
        // Blue-dominant = cool (higher K), Red-dominant = warm (lower K)
        let ratio = (b - r) / max(g, 0.01)
        return 5500.0 + Double(ratio * 1500.0)  // Kelvin
    }
}