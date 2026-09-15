//
//  LensDistortion.ci.metal
//  Luma
//
//  A radial remap, as a Core Image warp kernel.
//
//  Lens distortion is the one correction Core Image has no stock filter
//  for. `CIDisplacementDistortion` looks like a candidate and is not: it is
//  gradient-based, so a uniform displacement map produces no displacement
//  at all, and it cannot express "sample from this exact radius".
//
//  A warp kernel can: it is handed a destination coordinate and returns the
//  source coordinate to read, which is precisely the inverse mapping a lens
//  correction is. This file is compiled with `-fcikernel` and linked with
//  `-cikernel` (see the target's build settings) — which is why the legacy
//  Metal pipeline had to go first, since those flags apply to the whole
//  metallib and are incompatible with ordinary compute shaders.
//

#include <CoreImage/CoreImage.h>

using namespace metal;

extern "C" {
namespace coreimage {

/// Returns where to read from, for the pixel being written.
///
/// The `r³` profile is the classic first-order radial term: zero at the
/// centre — which is why a lens is straightest there, and why a correction
/// must leave it untouched — and growing quickly toward the corners.
///
/// A positive `amount` samples from further out than the destination, which
/// pulls the picture inward and straightens the outward bow of barrel
/// distortion. Negative does the reverse, for pincushion.
float2 lumaLensDistortion(float amount, float2 center, float maxRadius, destination dest) {
    float2 offset = dest.coord() - center;
    float radius = length(offset) / max(maxRadius, 1.0);
    float factor = 1.0 + amount * radius * radius * radius;
    return center + offset * factor;
}

}
}
