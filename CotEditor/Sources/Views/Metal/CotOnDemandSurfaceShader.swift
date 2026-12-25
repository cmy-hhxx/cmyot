//
//  CotOnDemandSurfaceShader.swift
//
//  CotEditor
//  https://coteditor.com
//
//  ---------------------------------------------------------------------------
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Metal
import SwiftUI

/// Pure gating policy and runtime-verified `[[ stitchable ]]` Metal shader definitions.
///
/// Shaders are strictly on-demand: never attached at rest or under Reduce Motion.
/// When a precompiled `.metallib` (from `Scripts/Shaders/CotSurfaceShaders.metal`) is bundled,
/// SwiftUI attaches `.colorEffect(ShaderLibrary...)` directly; otherwise it falls back cleanly
/// to a single-pass radial luminance layer while still validating the `[[ stitchable ]]` MSL
/// source against the live Apple Silicon Metal compiler via `compileRuntimeLibrary()`.
nonisolated enum CotMetalShaderPolicy {
    
    /// Canonical `[[ stitchable ]]` Metal Shading Language source (mirrors `Scripts/Shaders/CotSurfaceShaders.metal`).
    static let stitchableMSLSource: String = """
    #include <metal_stdlib>
    using namespace metal;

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
        float radial = exp(-distSq * 10.5);
        float sheen = radial * clamp(intensity, 0.0, 0.25);
        half lift = half(sheen * (isDark > 0.5 ? 0.11 : 0.065)) * color.a;
        half3 rgb = clamp(color.rgb + half3(lift), half3(0.0), half3(color.a));
        return half4(rgb, color.a);
    }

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
    """
    
    
    /// Detects whether a compiled `.metallib` containing `cotInteractiveSpecularSheen` is bundled.
    static let bundledShaderLibrary: ShaderLibrary? = {
        if let url = Bundle.main.url(forResource: "CotSurfaceShaders", withExtension: "metallib") {
            return ShaderLibrary(url: url)
        }
        if let device = MTLCreateSystemDefaultDevice(),
           let defaultLib = device.makeDefaultLibrary(),
           defaultLib.functionNames.contains("cotInteractiveSpecularSheen")
        {
            return ShaderLibrary.default
        }
        return nil
    }()
    
    
    /// Compiles `stitchableMSLSource` on the active Metal GPU device at runtime (zero offline MetalToolchain required).
    static func compileRuntimeLibrary(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) throws -> (any MTLLibrary)? {
        guard let device else { return nil }
        let options = MTLCompileOptions()
        options.fastMathEnabled = true
        return try device.makeLibrary(source: Self.stitchableMSLSource, options: options)
    }
    
    
    static func shouldAttach(
        isActive: Bool,
        intensity: Double,
        reduceMotion: Bool
    ) -> Bool {
        isActive && !reduceMotion && intensity > 0.001
    }
    
    
    static func specularShader(
        size: CGSize,
        pointer: CGPoint,
        intensity: Double,
        isDark: Bool
    ) -> Shader {
        let library = Self.bundledShaderLibrary ?? ShaderLibrary.default
        return library.cotInteractiveSpecularSheen(
            .float2(Float(max(1, size.width)), Float(max(1, size.height))),
            .float2(Float(pointer.x), Float(pointer.y)),
            .float(Float(min(0.25, max(0, intensity)))),
            .float(isDark ? 1.0 : 0.0)
        )
    }
}


/// Attaches the lightweight `[[ stitchable ]]` Metal specular sheen ONLY while `isActive` is true
/// and system Reduce Motion is off. At rest, zero GPU shader passes are scheduled.
private struct CotOnDemandSurfaceSheenModifier: ViewModifier {
    
    let isActive: Bool
    let pointer: CGPoint
    let isDark: Bool
    let intensity: Double
    
    @Environment(\.accessibilityReduceMotion) private var envReduceMotion
    @State private var surfaceSize: CGSize = .zero
    
    
    func body(content: Content) -> some View {
        let attach = CotMetalShaderPolicy.shouldAttach(
            isActive: self.isActive,
            intensity: self.intensity,
            reduceMotion: self.envReduceMotion || AnimationConstants.isReducedMotionEnabled
        )
        if let _ = CotMetalShaderPolicy.bundledShaderLibrary {
            content
                .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                    if self.surfaceSize != newSize {
                        self.surfaceSize = newSize
                    }
                }
                .colorEffect(
                    CotMetalShaderPolicy.specularShader(
                        size: self.surfaceSize,
                        pointer: self.pointer,
                        intensity: self.intensity,
                        isDark: self.isDark
                    ),
                    isEnabled: attach
                )
        } else {
            content
                .overlay {
                    if attach {
                        GeometryReader { geo in
                            let w = max(1, geo.size.width)
                            let h = max(1, geo.size.height)
                            let unit = UnitPoint(
                                x: min(1, max(0, self.pointer.x / w)),
                                y: min(1, max(0, self.pointer.y / h))
                            )
                            RadialGradient(
                                colors: [
                                    Color.white.opacity(self.intensity * (self.isDark ? 0.42 : 0.28)),
                                    Color.clear,
                                ],
                                center: unit,
                                startRadius: 4,
                                endRadius: max(w, h) * 0.45
                            )
                        }
                        .allowsHitTesting(false)
                    }
                }
        }
    }
}


extension View {
    
    /// Applies a quiet, neutral pointer-tracked `[[ stitchable ]]` Metal sheen strictly on demand
    /// during active pointer interaction (disabled at rest and under Reduce Motion).
    func cotOnDemandSurfaceSheen(
        isActive: Bool,
        pointer: CGPoint,
        isDark: Bool,
        intensity: Double = 0.16
    ) -> some View {
        self.modifier(
            CotOnDemandSurfaceSheenModifier(
                isActive: isActive,
                pointer: pointer,
                isDark: isDark,
                intensity: intensity
            )
        )
    }
}
