//
//  CotSurfaceShaders.metal
//
//  CotEditor
//  https://coteditor.com
//
//  Lightweight on-demand [[ stitchable ]] SwiftUI Metal shaders for restrained
//  Apple-native tactile luminance. Never attached at rest or under Reduce Motion.
//

#include <metal_stdlib>
using namespace metal;

/// Subtle neutral pointer-tracked specular micro-luminance for interactive cards & surfaces.
/// Preserves premultiplied alpha strictly and adds only soft neutral luminance (no hue shift / no glow ring).
[[ stitchable ]] half4 cotInteractiveSpecularSheen(
    float2 position,
    half4 color,
    float2 size,
    float2 pointer,
    float intensity,
    float isDark
) {
    if (color.a <= half(0.001) || intensity <= 0.001) {
        return color;
    }

    float maxDim = max(1.0, max(size.x, size.y));
    float2 delta = (position - pointer) / maxDim;
    float distSq = dot(delta, delta);

    // Smooth radial Gaussian falloff centered on pointer
    float radial = exp(-distSq * 10.5);
    float sheen = radial * clamp(intensity, 0.0, 0.25);

    // Dark surfaces lift slightly toward soft white; light surfaces get subtle pearl highlight
    half lift = half(sheen * (isDark > 0.5 ? 0.11 : 0.065)) * color.a;
    half3 rgb = clamp(color.rgb + half3(lift), half3(0.0), half3(color.a));
    return half4(rgb, color.a);
}

/// Quiet top-edge specular hairline micro-highlight for elevated toolbar/sheet surfaces.
[[ stitchable ]] half4 cotTopEdgeSpecularHairline(
    float2 position,
    half4 color,
    float height,
    float intensity,
    float isDark
) {
    if (color.a <= half(0.001) || intensity <= 0.001) {
        return color;
    }

    float edge = 1.0 - smoothstep(0.0, max(1.5, min(height * 0.12, 3.0)), position.y);
    half lift = half(edge * clamp(intensity, 0.0, 0.25) * (isDark > 0.5 ? 0.12 : 0.08)) * color.a;
    half3 rgb = clamp(color.rgb + half3(lift), half3(0.0), half3(color.a));
    return half4(rgb, color.a);
}
