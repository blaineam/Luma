//
//  ColorMatchShaders.metal
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//


#include <metal_stdlib>
using namespace metal;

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
