//
//  ColorMatchShaders.metal
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//


#include <metal_stdlib>
using namespace metal;

// Structure for comprehensive color grading parameters
struct ColorGradingParams {
    float exposure;          // Exposure adjustment in stops
    float highlights;        // Highlight recovery (0-100)
    float shadows;          // Shadow recovery (0-100)
    float temperature;      // Color temperature adjustment
    float tint;            // Tint adjustment
    float blacks;          // Black point adjustment
    float whites;          // White point adjustment
    float contrast;        // Contrast adjustment
    float saturation;      // Saturation adjustment
    float vibrance;        // Vibrance adjustment
    float3 shadowTint;     // Shadow color tint (RGB)
    float3 midtoneTint;    // Midtone color tint (RGB)
    float3 highlightTint;  // Highlight color tint (RGB)
};

/**
 This kernel applies the standard color match formula per channel:
    outPixel = ((inPixel - meanEdit) * (sqrt(varRef) / sqrt(varEdit))) + meanRef

 We'll do it for RGB and preserve alpha as-is.
*/
kernel void colorMatchShader(
    texture2d<float, access::read>  inTexture  [[texture(0)]],
    texture2d<float, access::write> outTexture [[texture(1)]],
    constant float4 &refMean                   [[buffer(0)]],
    constant float4 &refVar                    [[buffer(1)]],
    constant float4 &tgtMean                   [[buffer(2)]],
    constant float4 &tgtVar                    [[buffer(3)]],
    uint2 gid [[thread_position_in_grid]]
)
{
    if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height()) {
        return;
    }
    
    float4 inColor = inTexture.read(gid);

    // Match color distribution channel-by-channel
    float4 outColor;
    float3 stdRef  = sqrt(refVar.rgb);
    float3 stdTarg = sqrt(tgtVar.rgb);
    
    // (inPixel - meanTarg) * (stdRef / stdTarg) + meanRef
    outColor.rgb = ((inColor.rgb - tgtMean.rgb) * (stdRef / stdTarg)) + refMean.rgb;
    
    // Preserve alpha channel as-is
    outColor.a = inColor.a;
    
    // Write out the matched color
    outTexture.write(outColor, gid);
}

/**
 Advanced color grading shader that applies comprehensive adjustments
 similar to professional photo editing software
*/
kernel void advancedColorGradingShader(
    texture2d<float, access::read>  inTexture  [[texture(0)]],
    texture2d<float, access::write> outTexture [[texture(1)]],
    constant ColorGradingParams &params        [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
)
{
    if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height()) {
        return;
    }
    
    float4 inColor = inTexture.read(gid);
    float3 color = inColor.rgb;
    
    // 1. Exposure adjustment
    color *= pow(2.0, params.exposure);
    
    // 2. Calculate luminance for tone-based adjustments
    float luminance = dot(color, float3(0.299, 0.587, 0.114));
    
    // 3. Shadow/Highlight recovery
    float shadowMask = 1.0 - smoothstep(0.0, 0.5, luminance);
    float highlightMask = smoothstep(0.5, 1.0, luminance);
    
    color = mix(color, color * (1.0 + params.shadows * 0.01), shadowMask);
    color = mix(color, color * (1.0 - params.highlights * 0.01), highlightMask);
    
    // 4. Black and white point adjustment
    color = (color - params.blacks * 0.01) / (1.0 - params.blacks * 0.01 - params.whites * 0.01);
    
    // 5. Contrast adjustment using midpoint scaling
    color = ((color - 0.5) * (1.0 + params.contrast * 0.01)) + 0.5;
    
    // 6. Color temperature and tint adjustment
    // Simplified white balance using matrix multiplication
    float tempFactor = params.temperature * 0.01;
    float tintFactor = params.tint * 0.01;
    
    float3x3 tempMatrix = float3x3(
        1.0 + tempFactor * 0.2, -tempFactor * 0.1, -tempFactor * 0.1,
        -tempFactor * 0.1, 1.0, -tempFactor * 0.1,
        -tempFactor * 0.3, tintFactor * 0.2, 1.0 + tempFactor * 0.1
    );
    color = tempMatrix * color;
    
    // 7. Color grading by luminance zones
    float midtoneMask = 1.0 - abs(luminance - 0.5) * 2.0;
    midtoneMask = smoothstep(0.0, 1.0, midtoneMask);
    
    color += params.shadowTint * shadowMask * 0.1;
    color += params.midtoneTint * midtoneMask * 0.1;
    color += params.highlightTint * highlightMask * 0.1;
    
    // 8. Saturation adjustment
    float gray = dot(color, float3(0.299, 0.587, 0.114));
    color = mix(float3(gray), color, 1.0 + params.saturation * 0.01);
    
    // 9. Vibrance adjustment (protect skin tones and already saturated colors)
    float maxComponent = max(color.r, max(color.g, color.b));
    float minComponent = min(color.r, min(color.g, color.b));
    float currentSat = (maxComponent - minComponent) / max(maxComponent, 0.001);
    
    float vibranceMask = 1.0 - currentSat; // Less effect on already saturated colors
    float vibranceAmount = params.vibrance * 0.01 * vibranceMask;
    color = mix(float3(gray), color, 1.0 + vibranceAmount);
    
    // 10. Clamp values to valid range
    color = clamp(color, 0.0, 1.0);
    
    outTexture.write(float4(color, inColor.a), gid);
}
