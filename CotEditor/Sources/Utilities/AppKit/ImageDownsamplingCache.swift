//
//  ImageDownsamplingCache.swift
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

import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// Centralized memory-pressure coordinator that purges registered raster caches whenever macOS
/// signals `.warning` or `.critical` memory pressure, keeping cross-process `phys_footprint` bounded.
nonisolated final class MemoryPressureCoordinator: @unchecked Sendable {
    
    static let shared = MemoryPressureCoordinator()
    
    private let lock = NSLock()
    private var purgeHandlers: [UUID: @Sendable () -> Void] = [:]
    private var pressureSource: (any DispatchSourceMemoryPressure)?
    
    
    private init() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            self?.purgeAll()
        }
        source.resume()
        self.pressureSource = source
    }
    
    
    @discardableResult
    func register(handler: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        self.lock.withLock {
            self.purgeHandlers[id] = handler
        }
        return id
    }
    
    
    func unregister(_ id: UUID) {
        self.lock.withLock {
            self.purgeHandlers.removeValue(forKey: id)
        }
    }
    
    
    func purgeAll() {
        let handlers = self.lock.withLock { Array(self.purgeHandlers.values) }
        for handler in handlers {
            handler()
        }
    }
}


/// Unified, thread-safe image downsampling and pre-blur raster cache backed by `ImageIO`
/// (`CGImageSourceCreateThumbnailAtIndex`) with strict decoded-byte `totalCostLimit` governance.
///
/// Using this service guarantees:
/// 1. Images are decoded directly at display-pixel resolution off the main thread without ever
///    allocating full multi-megapixel intermediate bitmaps.
/// 2. Full-window background blurs are pre-baked once via CoreImage instead of incurring per-frame
///    SwiftUI `.blur(...)` offscreen render passes.
/// 3. Total decoded raster memory automatically evicts under LRU byte budgets and OS memory pressure.
nonisolated final class ImageDownsamplingCache: @unchecked Sendable {
    
    static let shared = ImageDownsamplingCache()
    
    private static let defaultImageBudgetBytes = 24 * 1024 * 1024
    private static let defaultBlurBudgetBytes = 24 * 1024 * 1024
    
    private let imageCache: NSCache<NSString, NSImage>
    private let blurredCache: NSCache<NSString, NSImage>
    private let ciContext: CIContext
    
    
    init(
        imageCostLimitBytes: Int = ImageDownsamplingCache.defaultImageBudgetBytes,
        blurCostLimitBytes: Int = ImageDownsamplingCache.defaultBlurBudgetBytes
    ) {
        let imgCache = NSCache<NSString, NSImage>()
        imgCache.totalCostLimit = imageCostLimitBytes
        imgCache.countLimit = 128
        self.imageCache = imgCache
        
        let blurCache = NSCache<NSString, NSImage>()
        blurCache.totalCostLimit = blurCostLimitBytes
        blurCache.countLimit = 16
        self.blurredCache = blurCache
        
        self.ciContext = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false,
        ])
        
        MemoryPressureCoordinator.shared.register { [weak imgCache, weak blurCache] in
            imgCache?.removeAllObjects()
            blurCache?.removeAllObjects()
        }
    }
    
    
    // MARK: - Byte Cost & Cache Governance
    
    var imageTotalCostLimit: Int { self.imageCache.totalCostLimit }
    var blurTotalCostLimit: Int { self.blurredCache.totalCostLimit }
    
    
    func purgeAll() {
        self.imageCache.removeAllObjects()
        self.blurredCache.removeAllObjects()
    }
    
    
    static func estimatedByteCost(for cgImage: CGImage) -> Int {
        max(1, cgImage.bytesPerRow * cgImage.height)
    }
    
    
    static func estimatedByteCost(for image: NSImage) -> Int {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return Self.estimatedByteCost(for: cg)
        }
        let w = max(1, Int(image.size.width.rounded()))
        let h = max(1, Int(image.size.height.rounded()))
        return w * h * 4
    }
    
    
    // MARK: - Pure ImageIO Downsampling (CGImageSourceCreateThumbnailAtIndex)
    
    /// Decodes a display-pixel-sized `CGImage` directly from a file URL without allocating full-size pixel buffers.
    static func downsampleCGImage(from url: URL, maxPixelSize: CGFloat) -> CGImage? {
        let clampedPixels = max(16, Int(maxPixelSize.rounded(.up)))
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        return Self.createThumbnail(from: source, maxPixelSize: clampedPixels)
    }
    
    
    /// Decodes a display-pixel-sized `CGImage` directly from encoded image data.
    static func downsampleCGImage(from data: Data, maxPixelSize: CGFloat) -> CGImage? {
        guard !data.isEmpty else { return nil }
        let clampedPixels = max(16, Int(maxPixelSize.rounded(.up)))
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        return Self.createThumbnail(from: source, maxPixelSize: clampedPixels)
    }
    
    
    private static func createThumbnail(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
    
    
    /// Decodes a Retina-aware downsampled `NSImage` from a file URL sized to `maxPointSize * scale`.
    static func downsample(from url: URL, maxPointSize: CGFloat, scale: CGFloat = 2.0) -> NSImage? {
        let safeScale = max(1.0, scale)
        guard let cg = Self.downsampleCGImage(from: url, maxPixelSize: maxPointSize * safeScale) else {
            return nil
        }
        return NSImage(
            cgImage: cg,
            size: NSSize(width: CGFloat(cg.width) / safeScale, height: CGFloat(cg.height) / safeScale)
        )
    }
    
    
    /// Decodes a Retina-aware downsampled `NSImage` from encoded data sized to `maxPointSize * scale`.
    static func downsample(from data: Data, maxPointSize: CGFloat, scale: CGFloat = 2.0) -> NSImage? {
        let safeScale = max(1.0, scale)
        guard let cg = Self.downsampleCGImage(from: data, maxPixelSize: maxPointSize * safeScale) else {
            return nil
        }
        return NSImage(
            cgImage: cg,
            size: NSSize(width: CGFloat(cg.width) / safeScale, height: CGFloat(cg.height) / safeScale)
        )
    }
    
    
    // MARK: - Cached Downsampled & Async Off-Main-Thread Access
    
    func cachedDownsampledImage(
        for url: URL,
        maxPointSize: CGFloat,
        scale: CGFloat = 2.0,
        cacheKeyOverride: String? = nil
    ) -> NSImage? {
        let px = max(16, Int((maxPointSize * max(1.0, scale)).rounded(.up)))
        let key = (cacheKeyOverride ?? "\(url.path)@\(px)") as NSString
        if let hit = self.imageCache.object(forKey: key) {
            return hit
        }
        guard let cg = Self.downsampleCGImage(from: url, maxPixelSize: CGFloat(px)) else {
            return nil
        }
        let safeScale = max(1.0, scale)
        let image = NSImage(
            cgImage: cg,
            size: NSSize(width: CGFloat(cg.width) / safeScale, height: CGFloat(cg.height) / safeScale)
        )
        self.imageCache.setObject(image, forKey: key, cost: Self.estimatedByteCost(for: cg))
        return image
    }
    
    
    func cachedDownsampledImage(
        for data: Data,
        cacheKey: String,
        maxPointSize: CGFloat,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let px = max(16, Int((maxPointSize * max(1.0, scale)).rounded(.up)))
        let key = "\(cacheKey)@\(px)" as NSString
        if let hit = self.imageCache.object(forKey: key) {
            return hit
        }
        guard let cg = Self.downsampleCGImage(from: data, maxPixelSize: CGFloat(px)) else {
            return nil
        }
        let safeScale = max(1.0, scale)
        let image = NSImage(
            cgImage: cg,
            size: NSSize(width: CGFloat(cg.width) / safeScale, height: CGFloat(cg.height) / safeScale)
        )
        self.imageCache.setObject(image, forKey: key, cost: Self.estimatedByteCost(for: cg))
        return image
    }
    
    
    /// Decodes a downsampled image on a background task so callers never block the main thread.
    func loadDownsampledImageAsync(
        from url: URL,
        maxPointSize: CGFloat,
        scale: CGFloat = 2.0,
        cacheKeyOverride: String? = nil
    ) async -> NSImage? {
        let px = max(16, Int((maxPointSize * max(1.0, scale)).rounded(.up)))
        let key = (cacheKeyOverride ?? "\(url.path)@\(px)") as NSString
        if let hit = self.imageCache.object(forKey: key) {
            return hit
        }
        return await Task.detached(priority: .userInitiated) { [weak self] in
            self?.cachedDownsampledImage(
                for: url,
                maxPointSize: maxPointSize,
                scale: scale,
                cacheKeyOverride: cacheKeyOverride
            )
        }.value
    }
    
    
    // MARK: - Pre-Baked Offscreen-Free Gaussian Blur
    
    /// Renders a clamped CoreImage Gaussian blur at a compact pixel budget so SwiftUI views display
    /// a static pre-blurred image instead of running a live per-frame `.blur(...)` offscreen pass.
    func cachedPreblurredImage(
        from sourceImage: NSImage,
        cacheKey: String,
        radius: CGFloat,
        maxPixelSize: CGFloat = 960
    ) -> NSImage? {
        guard radius > 0.4 else { return sourceImage }
        let bucketRadius = (radius * 2).rounded() / 2
        let fullKey = "\(cacheKey)#blur=\(bucketRadius)#px=\(Int(maxPixelSize))" as NSString
        if let cached = self.blurredCache.object(forKey: fullKey) {
            return cached
        }
        guard let cg = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return sourceImage
        }
        guard let blurred = self.renderPreblurredImage(from: cg, radius: bucketRadius, maxPixelSize: maxPixelSize) else {
            return sourceImage
        }
        self.blurredCache.setObject(blurred, forKey: fullKey, cost: Self.estimatedByteCost(for: blurred))
        return blurred
    }
    
    
    func preblurredImageAsync(
        from sourceImage: NSImage,
        cacheKey: String,
        radius: CGFloat,
        maxPixelSize: CGFloat = 960
    ) async -> NSImage? {
        guard radius > 0.4 else { return sourceImage }
        let bucketRadius = (radius * 2).rounded() / 2
        let fullKey = "\(cacheKey)#blur=\(bucketRadius)#px=\(Int(maxPixelSize))" as NSString
        if let cached = self.blurredCache.object(forKey: fullKey) {
            return cached
        }
        guard let cg = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return sourceImage
        }
        return await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self,
                  let rendered = self.renderPreblurredImage(from: cg, radius: bucketRadius, maxPixelSize: maxPixelSize)
            else { return nil }
            self.blurredCache.setObject(rendered, forKey: fullKey, cost: Self.estimatedByteCost(for: rendered))
            return rendered
        }.value
    }
    
    
    private func renderPreblurredImage(from cgImage: CGImage, radius: CGFloat, maxPixelSize: CGFloat) -> NSImage? {
        var input = CIImage(cgImage: cgImage)
        let maxEdge = CGFloat(max(cgImage.width, cgImage.height))
        var effectiveRadius = radius
        if maxEdge > maxPixelSize, maxEdge > 0 {
            let downscale = maxPixelSize / maxEdge
            input = input.transformed(by: CGAffineTransform(scaleX: downscale, y: downscale))
            effectiveRadius = max(1.0, radius * downscale)
        }
        
        let extent = input.extent.integral
        guard !extent.isEmpty else { return nil }
        let clamped = input.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(effectiveRadius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent),
              let outCG = self.ciContext.createCGImage(output, from: extent)
        else { return nil }
        
        return NSImage(cgImage: outCG, size: NSSize(width: outCG.width, height: outCG.height))
    }
}
