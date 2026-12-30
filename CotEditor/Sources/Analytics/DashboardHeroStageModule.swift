//
//  DashboardHeroStageModule.swift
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
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import Vision

// MARK: - Deep Module Seam (<= 3 Entry Points + SE-0395 Cover/Profile Leaf Isolation)

enum DashboardHeroStageModule {
    
    /// Entry Point 1: Pure deterministic flanking danmaku lane scheduler avoiding central Pass card collisions.
    nonisolated static func scheduleDanmakuPlacements(
        canvasSize: CGSize,
        cardRect: CGRect,
        reservedTopLeftRect: CGRect,
        reservedTopRightRect: CGRect = .zero,
        items: [DashboardHeroDanmakuScheduler.Item],
        elapsed: TimeInterval
    ) -> [DashboardHeroDanmakuScheduler.Placement] {
        DashboardHeroDanmakuScheduler.placements(
            canvasSize: canvasSize,
            cardRect: cardRect,
            reservedTopLeftRect: reservedTopLeftRect,
            reservedTopRightRect: reservedTopRightRect,
            items: items,
            elapsed: elapsed
        )
    }
    
    
    /// Entry Point 2: Isolated backdrop leaf view observing focalX/focalY/fitMode/blurStyle locally
    /// so cover focal-point scrubbing never re-evaluates the parent dashboard or Bento cards.
    @MainActor
    static func makeBackdropLayer(
        heroScrimHeight: CGFloat,
        isReadingMode: Bool,
        palette: DashPalette
    ) -> some View {
        DashboardHeroBackdropObserverLeaf(
            heroScrimHeight: heroScrimHeight,
            isReadingMode: isReadingMode,
            palette: palette
        )
    }
    
    
    /// Entry Point 3: Isolated Hero Pass + Bento shell observing UserProfileManager locally inside the hero leaf.
    @MainActor
    static func makeHeroContainer<Content: View>(
        snapshot: DashboardSnapshot,
        layout: DashboardViewportLayout,
        viewportSize: CGSize,
        compact: Bool,
        palette: DashPalette,
        onBack: (() -> Void)?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        DashboardHeroProfileObserverLeaf(
            snapshot: snapshot,
            layout: layout,
            viewportSize: viewportSize,
            compact: compact,
            palette: palette,
            onBack: onBack,
            bentoContent: content()
        )
    }
}


private struct DashboardHeroBackdropObserverLeaf: View {
    
    let heroScrimHeight: CGFloat
    let isReadingMode: Bool
    let palette: DashPalette
    
    @State private var heroCoverStore = DashboardHeroCoverStore.shared
    
    var body: some View {
        HeroPhotoFadeBackdrop(
            coverImage: self.heroCoverStore.coverImage,
            focalX: self.heroCoverStore.focalX,
            focalY: self.heroCoverStore.focalY,
            fitMode: self.heroCoverStore.fitMode,
            blurStyle: self.heroCoverStore.blurStyle,
            heroScrimHeight: self.heroScrimHeight,
            isReadingMode: self.isReadingMode,
            palette: self.palette
        )
    }
}


private struct DashboardHeroProfileObserverLeaf<BentoContent: View>: View {
    
    let snapshot: DashboardSnapshot
    let layout: DashboardViewportLayout
    let viewportSize: CGSize
    let compact: Bool
    let palette: DashPalette
    let onBack: (() -> Void)?
    let bentoContent: BentoContent
    
    @State private var profileManager = UserProfileManager.shared
    
    var body: some View {
        let activeProfile = self.profileManager.activeProfile
        DashboardAchievementHeroBar(
            profile: activeProfile,
            avatarImage: self.profileManager.avatarImage(for: activeProfile),
            snapshot: self.snapshot,
            heroHeight: self.layout.heroHeight,
            innerGap: self.layout.unifiedInnerGap,
            bottomPad: self.layout.unifiedBottomPad,
            maxContentWidth: self.layout.maxContentWidth,
            outerPadH: self.layout.outerPadH,
            outerPadV: self.layout.outerPadV,
            viewportSize: self.viewportSize,
            compact: self.compact,
            palette: self.palette,
            onBack: self.onBack
        ) {
            self.bentoContent
        }
    }
}


// MARK: - Top Achievement Hero Stage (Centered Collector PASS + Flanking Danmaku)

nonisolated enum DashboardHeroDanmakuScheduler {
    
    struct Item: Identifiable, Hashable, Sendable {
        let id: String
        let text: String
        let tone: PersonalityTagTone
    }
    
    struct Placement: Identifiable, Sendable {
        let id: String
        let text: String
        let tone: PersonalityTagTone
        let frame: CGRect
        let opacity: Double
    }
    
    enum Wing: Hashable, Sendable {
        case left
        case right
    }
    
    
    static func estimatedPillSize(for text: String) -> CGSize {
        var width: CGFloat = 38
        for ch in text {
            if ch.isASCII {
                width += (ch == " " ? 4.5 : 8.2)
            } else {
                width += 13.4
            }
        }
        return CGSize(width: min(196, max(64, width.rounded(.up))), height: 24)
    }
    
    
    static func placements(
        canvasSize: CGSize,
        cardRect: CGRect,
        reservedTopLeftRect: CGRect,
        reservedTopRightRect: CGRect = .zero,
        items: [Item],
        elapsed: TimeInterval
    ) -> [Placement] {
        guard canvasSize.width > 120, canvasSize.height > 60, !items.isEmpty else { return [] }
        
        let protectedCard = cardRect.insetBy(dx: -18, dy: -8)
        let protectedBack = reservedTopLeftRect.isEmpty ? .zero : reservedTopLeftRect.insetBy(dx: -12, dy: -8)
        let protectedToggle = reservedTopRightRect.isEmpty ? .zero : reservedTopRightRect.insetBy(dx: -12, dy: -8)
        
        let lanePitch: CGFloat = 38
        let topPad: CGFloat = 10
        let botPad: CGFloat = 10
        let usableH = max(lanePitch, canvasSize.height - topPad - botPad)
        let laneCount = max(2, min(3, Int(usableH / lanePitch)))
        let totalTracksH = CGFloat(laneCount) * lanePitch
        let startY = max(topPad, (canvasSize.height - totalTracksH) * 0.5) + lanePitch * 0.5
        
        var leftBuckets = Array(repeating: [Item](), count: laneCount)
        var rightBuckets = Array(repeating: [Item](), count: laneCount)
        
        for (idx, item) in items.enumerated() {
            let lane = (idx / 2) % laneCount
            if idx.isMultiple(of: 2) {
                leftBuckets[lane].append(item)
            } else {
                rightBuckets[lane].append(item)
            }
        }
        
        var results: [Placement] = []
        let fadeMargin: CGFloat = 28
        let maxWingWidth: CGFloat = 280
        let leftFracs: [CGFloat] = [0.16, 0.68, 0.39]
        let rightFracs: [CGFloat] = [0.54, 0.14, 0.81]
        let laneSpeeds: [CGFloat] = [15.5, 20.5, 17.5]
        
        func scheduleWing(
            _ wing: Wing,
            buckets: [[Item]],
            baseMinX: CGFloat,
            baseMaxX: CGFloat,
            flowRightward: Bool
        ) {
            for lane in 0..<laneCount {
                let laneItems = buckets[lane]
                guard !laneItems.isEmpty else { continue }
                
                let baseY = startY + CGFloat(lane) * lanePitch
                let laneTop = baseY - 14
                let laneBottom = baseY + 14
                
                var laneMinX = baseMinX
                var laneMaxX = baseMaxX
                
                if wing == .left, !protectedBack.isEmpty {
                    let intersectsBackY = laneBottom > protectedBack.minY && laneTop < protectedBack.maxY
                    if intersectsBackY {
                        laneMinX = max(laneMinX, protectedBack.maxX)
                    }
                }
                if wing == .right, !protectedToggle.isEmpty {
                    let intersectsToggleY = laneBottom > protectedToggle.minY && laneTop < protectedToggle.maxY
                    if intersectsToggleY {
                        laneMaxX = min(laneMaxX, protectedToggle.minX)
                    }
                }
                
                let spanW = laneMaxX - laneMinX
                guard spanW >= 92 else { continue }
                
                let validItems = laneItems.filter {
                    Self.estimatedPillSize(for: $0.text).width <= spanW - 10
                }
                guard !validItems.isEmpty else { continue }
                
                let maxW = validItems.map { Self.estimatedPillSize(for: $0.text).width }.max() ?? 110
                let slotStep = maxW + 34
                let cycleLen = max(spanW + maxW + 44, CGFloat(validItems.count) * slotStep)
                let speed = laneSpeeds[lane % laneSpeeds.count] + (wing == .right ? 1.0 : 0)
                let frac = (wing == .left ? leftFracs : rightFracs)[lane % 3]
                let phaseOffset = cycleLen * frac
                
                var placedInLane: [CGRect] = []
                for (idx, item) in validItems.enumerated() {
                    let size = Self.estimatedPillSize(for: item.text)
                    let rawTravel = CGFloat(elapsed) * speed + phaseOffset + CGFloat(idx) * slotStep
                    let travelDist = rawTravel.truncatingRemainder(dividingBy: cycleLen)
                    
                    let centerX: CGFloat = flowRightward
                        ? (laneMinX - maxW * 0.5) + travelDist
                        : (laneMaxX + maxW * 0.5) - travelDist
                    
                    let minX = centerX - size.width * 0.5
                    let maxX = centerX + size.width * 0.5
                    guard minX >= laneMinX, maxX <= laneMaxX else { continue }
                    
                    let floatY = CGFloat(sin(elapsed * 1.35 + Double(lane) * 2.1 + Double(idx) * 0.9)) * 1.5
                    let centerY = baseY + floatY
                    let rect = CGRect(x: minX, y: centerY - size.height * 0.5, width: size.width, height: size.height)
                    guard !rect.intersects(protectedCard) else { continue }
                    if !protectedBack.isEmpty, rect.intersects(protectedBack) { continue }
                    if !protectedToggle.isEmpty, rect.intersects(protectedToggle) { continue }
                    if placedInLane.contains(where: { $0.insetBy(dx: -8, dy: 0).intersects(rect) }) { continue }
                    
                    let edgeClearance = min(minX - laneMinX, laneMaxX - maxX)
                    let fade = min(1.0, max(0.0, Double(edgeClearance / fadeMargin)))
                    let opacity = 0.90 * fade * fade * (3.0 - 2.0 * fade)
                    guard opacity > 0.03 else { continue }
                    
                    placedInLane.append(rect)
                    results.append(Placement(
                        id: "\(wing == .left ? "L" : "R")-\(lane)-\(item.id)",
                        text: item.text,
                        tone: item.tone,
                        frame: rect,
                        opacity: opacity
                    ))
                }
            }
        }
        
        let leftMinX = max(8, protectedCard.minX - maxWingWidth)
        let rightMaxX = min(canvasSize.width - 8, protectedCard.maxX + maxWingWidth)
        scheduleWing(.left, buckets: leftBuckets, baseMinX: leftMinX, baseMaxX: protectedCard.minX, flowRightward: false)
        scheduleWing(.right, buckets: rightBuckets, baseMinX: protectedCard.maxX, baseMaxX: rightMaxX, flowRightward: true)
        
        return results
    }
}


/// Display mode for the user-uploaded dashboard hero cover photo.
nonisolated enum HeroCoverFitMode: String, CaseIterable, Sendable {
    case fill = "fill"
    case fit = "fit"
    
    var label: String {
        switch self {
            case .fill: AppLanguage.text("铺满裁切", en: "Fill Frame")
            case .fit: AppLanguage.text("完整适配", en: "Fit Whole Image")
        }
    }
}


/// Softness preset for the unified full-dashboard backdrop image.
nonisolated enum HeroCoverBlurStyle: String, CaseIterable, Sendable {
    case crisp = "crisp"
    case soft = "soft"
    case frosted = "frosted"
    
    var label: String {
        switch self {
            case .crisp: AppLanguage.text("原图清晰", en: "Sharp Original")
            case .soft: AppLanguage.text("轻度柔化", en: "Soft Mist")
            case .frosted: AppLanguage.text("沉浸磨砂", en: "Frosted Velvet")
        }
    }
    
    var radius: CGFloat {
        switch self {
            case .crisp: 0
            case .soft: 8
            case .frosted: 20
        }
    }
}


/// Persists and caches the user-uploaded dashboard hero cover photo, EXIF-normalized orientation,
/// 2D focal alignment (`focalX`, `focalY`), and display fit mode (`fill` vs `fit`).
@MainActor @Observable
final class DashboardHeroCoverStore {
    
    static let shared = DashboardHeroCoverStore()
    
    private let database: CotLocalDatabase
    private(set) var coverImage: NSImage? {
        didSet {
            self.initialToneSample = nil
            self.scheduleImageToneExtraction()
        }
    }
    private(set) var imageTone: DashboardImageTone?
    @ObservationIgnored private var toneExtractionTask: Task<Void, Never>?
    @ObservationIgnored private var toneExtractionGeneration: UInt64 = 0
    @ObservationIgnored private var initialToneSample: (
        focalX: Double, focalY: Double, fitMode: HeroCoverFitMode, aspect: CGFloat, fallback: HeroRegionTone, result: HeroBackdropToneSnapshot
    )?
    @ObservationIgnored private var isReloading = false
    
    var focalX: Double {
        didSet {
            let clamped = max(0.0, min(1.0, self.focalX))
            if abs(clamped - self.focalX) > 0.0001 {
                self.focalX = clamped
                return
            }
            guard !self.isReloading, abs(oldValue - clamped) > 0.0001 else { return }
            self.database.set(String(format: "%.2f", clamped), forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFocalX)
        }
    }
    
    var focalY: Double {
        didSet {
            let clamped = max(0.0, min(1.0, self.focalY))
            if abs(clamped - self.focalY) > 0.0001 {
                self.focalY = clamped
                return
            }
            guard !self.isReloading, abs(oldValue - clamped) > 0.0001 else { return }
            self.database.set(String(format: "%.2f", clamped), forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFocalY)
        }
    }
    
    var fitMode: HeroCoverFitMode {
        didSet {
            guard !self.isReloading, self.fitMode != oldValue else { return }
            self.database.set(self.fitMode.rawValue, forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFitMode)
        }
    }
    
    var blurStyle: HeroCoverBlurStyle {
        didSet {
            guard !self.isReloading, self.blurStyle != oldValue else { return }
            self.database.set(self.blurStyle.rawValue, forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverBlurStyle)
        }
    }
    
    
    init(database: CotLocalDatabase = .shared) {
        self.database = database
        let rawFocalX = Double(database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFocalX))
        let rawFocalY = Double(database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFocalY))
        let rawMode = database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFitMode)
        let rawBlur = database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverBlurStyle)
        self.focalX = max(0.0, min(1.0, rawFocalX ?? 0.50))
        self.focalY = max(0.0, min(1.0, rawFocalY ?? 0.42))
        self.fitMode = HeroCoverFitMode(rawValue: rawMode) ?? .fill
        self.blurStyle = HeroCoverBlurStyle(rawValue: rawBlur) ?? .crisp
        self.reloadFromDatabase()
    }
    
    
    func releaseDecodedImage() {
        self.toneExtractionTask?.cancel()
        self.toneExtractionTask = nil
        self.initialToneSample = nil
        self.coverImage = nil
    }
    
    
    func reloadFromDatabaseIfNeeded() {
        if self.coverImage == nil {
            self.reloadFromDatabase()
        }
    }
    
    
    func reloadFromDatabase() {
        self.isReloading = true
        let rawFocalX = Double(self.database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFocalX))
        let rawFocalY = Double(self.database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFocalY))
        let rawMode = self.database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverFitMode)
        let rawBlur = self.database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverBlurStyle)
        self.focalX = max(0.0, min(1.0, rawFocalX ?? 0.50))
        self.focalY = max(0.0, min(1.0, rawFocalY ?? 0.42))
        self.fitMode = HeroCoverFitMode(rawValue: rawMode) ?? .fill
        self.blurStyle = HeroCoverBlurStyle(rawValue: rawBlur) ?? .crisp
        self.isReloading = false
        
        let b64 = self.database.string(forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverImageBase64)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b64.isEmpty,
              let data = Data(base64Encoded: b64),
              let cg = Self.normalizedCGImage(from: data, maxDimension: 1920)
                ?? ImageDownsamplingCache.downsampleCGImage(from: data, maxPixelSize: 1920)
        else {
            self.coverImage = nil
            return
        }
        self.coverImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    
    
    private func scheduleImageToneExtraction() {
        self.toneExtractionGeneration &+= 1
        let generation = self.toneExtractionGeneration
        self.toneExtractionTask?.cancel()
        guard let image = self.coverImage,
              let cg = Self.underlyingCGImage(from: image)
        else {
            self.imageTone = nil
            return
        }
        self.toneExtractionTask = Task { [weak self] in
            let tone = await Task.detached(priority: .userInitiated) {
                DashboardImageColorExtractor.extract(from: cg)
            }.value
            guard !Task.isCancelled, let self, self.toneExtractionGeneration == generation else { return }
            self.imageTone = tone
        }
    }
    
    
    fileprivate func initialTones(canvasAspect: CGFloat, fallbackRGB: (Double, Double, Double)) -> HeroBackdropToneSnapshot {
        let fallback = HeroRegionTone(red: fallbackRGB.0, green: fallbackRGB.1, blue: fallbackRGB.2)
        if let sample = self.initialToneSample,
           sample.focalX == self.focalX,
           sample.focalY == self.focalY,
           sample.fitMode == self.fitMode,
           sample.aspect == canvasAspect,
           sample.fallback == fallback
        {
            return sample.result
        }
        let result = HeroCoverToneSampler.sample(
            image: self.coverImage,
            focalX: self.focalX,
            focalY: self.focalY,
            fitMode: self.fitMode,
            canvasAspect: canvasAspect,
            fallbackRGB: fallbackRGB
        )
        self.initialToneSample = (self.focalX, self.focalY, self.fitMode, canvasAspect, fallback, result)
        return result
    }
    
    
    @discardableResult
    func setCoverImage(from url: URL) -> Bool {
        if let cg = Self.normalizedCGImage(fromURL: url, maxDimension: 2400) {
            let normalizedNSImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            guard self.setCoverImage(normalizedNSImage) else { return false }
            if let smart = Self.detectSmartFocalPoint(for: cg) {
                self.focalX = smart.x
                self.focalY = smart.y
            } else {
                self.focalX = 0.50
                self.focalY = 0.42
            }
            return true
        }
        guard let image = ImageDownsamplingCache.downsample(from: url, maxPointSize: 1200, scale: 2.0) else { return false }
        return self.setCoverImage(image)
    }
    
    
    @discardableResult
    func setCoverImage(_ image: NSImage) -> Bool {
        guard let encodedData = Self.processedCoverJPEGData(from: image),
              let cg = Self.normalizedCGImage(from: encodedData, maxDimension: 1920)
        else { return false }
        
        self.database.set(encodedData.base64EncodedString(), forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverImageBase64)
        self.coverImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        return true
    }
    
    
    func applySmartAutoFocal() {
        guard let image = self.coverImage,
              let cg = Self.underlyingCGImage(from: image),
              let smart = Self.detectSmartFocalPoint(for: cg)
        else {
            self.focalX = 0.50
            self.focalY = 0.42
            return
        }
        self.focalX = smart.x
        self.focalY = smart.y
    }
    
    
    func clearCoverImage() {
        self.database.set("", forKey: CotLocalDatabase.ConfigKey.dashboardHeroCoverImageBase64)
        self.coverImage = nil
        self.focalX = 0.50
        self.focalY = 0.42
        self.fitMode = .fill
        self.blurStyle = .crisp
    }
    
    
    func presentImagePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = AppLanguage.text("设为背景", en: "Use Image")
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                _ = UserMediaLibraryStore.shared.importURLs([url], preferredKind: .background)
                _ = self?.setCoverImage(from: url)
            }
        }
    }
    
    
    nonisolated static func underlyingCGImage(from image: NSImage) -> CGImage? {
        if let direct = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return direct
        }
        var proposed = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
    }
    
    
    /// Uses Vision face detection first, then attention-based saliency, returning top-left normalized `(x, y)` focal coordinates.
    nonisolated static func detectSmartFocalPoint(for cgImage: CGImage) -> (x: Double, y: Double)? {
        guard cgImage.width >= 24, cgImage.height >= 24 else { return nil }
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        
        let faceRequest = VNDetectFaceRectanglesRequest()
        try? handler.perform([faceRequest])
        if let faces = faceRequest.results, !faces.isEmpty {
            let unionBox = faces.reduce(CGRect.null) { $0.union($1.boundingBox) }
            if !unionBox.isNull && !unionBox.isEmpty {
                let fx = max(0.06, min(0.94, Double(unionBox.midX)))
                // Bias slightly toward upper-third of face box so foreheads/heads stay unclipped
                let visionTargetY = unionBox.minY + unionBox.height * 0.62
                let fy = max(0.06, min(0.94, 1.0 - Double(visionTargetY)))
                return (fx, fy)
            }
        }
        
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([saliencyRequest])
        if let obs = saliencyRequest.results?.first,
           let salient = obs.salientObjects?.first
        {
            let box = salient.boundingBox
            let fx = max(0.06, min(0.94, Double(box.midX)))
            let fy = max(0.06, min(0.94, 1.0 - Double(box.midY)))
            return (fx, fy)
        }
        return nil
    }
    
    
    private nonisolated static func normalizedCGImage(fromURL url: URL, maxDimension: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return Self.normalizedCGImage(fromSource: source, maxDimension: maxDimension)
    }
    
    
    private nonisolated static func normalizedCGImage(from data: Data, maxDimension: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return Self.normalizedCGImage(fromSource: source, maxDimension: maxDimension)
    }
    
    
    private nonisolated static func normalizedCGImage(fromSource source: CGImageSource, maxDimension: CGFloat) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return thumb
        }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
    
    
    private static func processedCoverJPEGData(from image: NSImage, maxDimension: CGFloat = 1920) -> Data? {
        guard let cgImage = Self.underlyingCGImage(from: image) else {
            return nil
        }
        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        guard srcW > 0, srcH > 0 else { return nil }
        
        let scale = min(1.0, maxDimension / max(srcW, srcH))
        let dstW = max(1, Int((srcW * scale).rounded()))
        let dstH = max(1, Int((srcH * scale).rounded()))
        
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: dstW,
            pixelsHigh: dstH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            NSImage(cgImage: cgImage, size: NSSize(width: dstW, height: dstH)).draw(
                in: NSRect(x: 0, y: 0, width: dstW, height: dstH),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88])
    }
}


/// Sampled color & perceptual luminance of one region of the Dashboard hero backdrop.
nonisolated struct HeroRegionTone: Equatable, Sendable {
    
    let red: Double
    let green: Double
    let blue: Double
    /// WCAG 2.1 relative luminance (`0.0` pure black ... `1.0` pure white).
    let luminance: Double
    /// HSV-like chroma saturation (`0.0` neutral ... `1.0` vivid).
    let saturation: Double
    
    /// `true` when dark ink should sit atop airy luminous frosted glass;
    /// `false` when crisp luminous off-white ink should sit atop chromatic translucent frosted glass.
    var isLightBackground: Bool {
        self.luminance > 0.54
    }
    
    init(red: Double, green: Double, blue: Double) {
        let r = max(0, min(1, red))
        let g = max(0, min(1, green))
        let b = max(0, min(1, blue))
        self.red = r
        self.green = g
        self.blue = b
        self.luminance = Self.relativeLuminance(r: r, g: g, b: b)
        let hi = max(r, max(g, b))
        let lo = min(r, min(g, b))
        self.saturation = hi > 0.001 ? (hi - lo) / hi : 0
    }
    
    static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }
    
    static func interpolate(_ lhs: HeroRegionTone, _ rhs: HeroRegionTone, t: Double) -> HeroRegionTone {
        let u = max(0, min(1, t))
        return HeroRegionTone(
            red: lhs.red + (rhs.red - lhs.red) * u,
            green: lhs.green + (rhs.green - lhs.green) * u,
            blue: lhs.blue + (rhs.blue - lhs.blue) * u
        )
    }
}


/// Real-time regional backdrop color & luminance snapshot driving adaptive Back button, top controls, and floating danmaku.
nonisolated struct HeroBackdropToneSnapshot: Equatable, Sendable {
    
    let hasPhoto: Bool
    /// Sampled directly behind the top-left Back button.
    let topLeft: HeroRegionTone
    /// Sampled directly behind the top-right Danmaku toggle & Cover picker controls.
    let topRight: HeroRegionTone
    /// Horizontal samples across the panoramic mid-stage danmaku flight corridor (`x: 0...1`).
    let danmakuColumns: [HeroRegionTone]
    /// Sampled near the lower photo edge feeding the bottom dock harmonization.
    let bottomStrip: HeroRegionTone
    
    /// Returns a smoothly interpolated regional background tone at horizontal fraction `x` (`0...1`).
    func danmakuTone(atNormalizedX x: Double) -> HeroRegionTone {
        guard !self.danmakuColumns.isEmpty else { return self.topRight }
        if self.danmakuColumns.count == 1 { return self.danmakuColumns[0] }
        let clamped = max(0, min(1, x))
        let scaled = clamped * Double(self.danmakuColumns.count - 1)
        let idx0 = Int(floor(scaled))
        let idx1 = min(self.danmakuColumns.count - 1, idx0 + 1)
        let frac = scaled - Double(idx0)
        return HeroRegionTone.interpolate(self.danmakuColumns[idx0], self.danmakuColumns[idx1], t: frac)
    }
}


/// Chromatic, material-backed adaptive glass styling derived directly from a sampled `HeroRegionTone`.
///
/// Strictly avoids opaque black slabs and muddy dark shadows: blends the real background hue with
/// frosted translucent glass and contrast-verified foreground ink.
@MainActor
struct HeroAdaptiveGlassTokens {
    
    let fillTint: Color
    let ink: Color
    let secondaryInk: Color
    let border: Color
    let topSpecular: Color
    let inactiveTrack: Color
    let accentDot: Color
    let usesLightInk: Bool
    
    static func resolve(
        for tone: HeroRegionTone,
        hasPhoto: Bool,
        hovered: Bool = false,
        palette: DashPalette
    ) -> HeroAdaptiveGlassTokens {
        let isLightBg = tone.isLightBackground
        let midToneBoost = max(0, 1.0 - abs(tone.luminance - 0.50) * 4.0) // Extra frost near luminance ~0.50
        
        if isLightBg {
            // Bright / pastel / sunlit backdrop -> airy frosted light glass tinted softly with photo hue + crisp deep ink
            let tintR = min(1.0, 0.88 + tone.red * 0.12)
            let tintG = min(1.0, 0.88 + tone.green * 0.12)
            let tintB = min(1.0, 0.88 + tone.blue * 0.12)
            let baseOpacity = hasPhoto ? (0.56 + midToneBoost * 0.14) : 0.72
            let opacity = hovered ? min(0.88, baseOpacity + 0.14) : baseOpacity
            
            // Deep hue-harmonized ink (never washed out)
            let inkR = 0.08 + tone.red * 0.07
            let inkG = 0.09 + tone.green * 0.07
            let inkB = 0.11 + tone.blue * 0.08
            
            let borderOpacity = hovered ? 0.30 : 0.18
            return HeroAdaptiveGlassTokens(
                fillTint: Color(red: tintR, green: tintG, blue: tintB).opacity(opacity),
                ink: Color(red: inkR, green: inkG, blue: inkB).opacity(0.94),
                secondaryInk: Color(red: inkR, green: inkG, blue: inkB).opacity(0.68),
                border: Color(red: inkR, green: inkG, blue: inkB).opacity(borderOpacity),
                topSpecular: Color.white.opacity(hovered ? 0.85 : 0.68),
                inactiveTrack: Color(red: inkR, green: inkG, blue: inkB).opacity(0.20),
                accentDot: palette.accentFill,
                usesLightInk: false
            )
        } else {
            // Deep / twilight / rich colorful backdrop -> chromatic translucent frosted glass (NOT pure black) + crisp luminous ink
            let lift = 0.14 + tone.saturation * 0.10
            let tintR = min(0.52, tone.red * 0.56 + lift)
            let tintG = min(0.52, tone.green * 0.56 + lift)
            let tintB = min(0.56, tone.blue * 0.56 + lift + 0.02)
            let baseOpacity = hasPhoto ? (0.36 + midToneBoost * 0.14) : 0.44
            let opacity = hovered ? min(0.64, baseOpacity + 0.12) : baseOpacity
            
            let inkR = 0.94 + tone.red * 0.06
            let inkG = 0.95 + tone.green * 0.05
            let inkB = 0.97 + tone.blue * 0.03
            
            let dotR = min(1.0, 0.52 + tone.red * 0.35 + 0.12)
            let dotG = min(1.0, 0.68 + tone.green * 0.25 + 0.06)
            let dotB = min(1.0, 0.78 + tone.blue * 0.20)
            
            return HeroAdaptiveGlassTokens(
                fillTint: Color(red: tintR, green: tintG, blue: tintB).opacity(opacity),
                ink: Color(red: inkR, green: inkG, blue: inkB).opacity(0.96),
                secondaryInk: Color(red: inkR, green: inkG, blue: inkB).opacity(0.76),
                border: Color.white.opacity(hovered ? 0.40 : 0.24),
                topSpecular: Color.white.opacity(hovered ? 0.36 : 0.22),
                inactiveTrack: Color.white.opacity(0.28),
                accentDot: Color(red: dotR, green: dotG, blue: dotB),
                usesLightInk: true
            )
        }
    }
    
    static func danmakuAccentDot(
        for itemTone: PersonalityTagTone,
        background: HeroRegionTone,
        palette: DashPalette
    ) -> Color {
        if background.isLightBackground {
            switch itemTone {
                case .calm: return Color(red: 0.14, green: 0.48, blue: 0.78)
                case .sharp: return palette.accentFill
                case .warm: return Color(red: 0.84, green: 0.44, blue: 0.14)
                case .playful: return Color(red: 0.54, green: 0.32, blue: 0.78)
            }
        } else {
            switch itemTone {
                case .calm: return Color(red: 0.52, green: 0.84, blue: 1.0)
                case .sharp: return Color(red: 0.48, green: 0.94, blue: 0.74)
                case .warm: return Color(red: 1.0, green: 0.78, blue: 0.42)
                case .playful: return Color(red: 0.86, green: 0.68, blue: 1.0)
            }
        }
    }
}


/// Fast sub-millisecond sRGB sampler matching `HeroPhotoFadeBackdrop`'s exact fill/fit & 2D focal crop geometry.
enum HeroCoverToneSampler {
    
    static let danmakuColumnCount = 6
    
    static func sample(
        image: NSImage?,
        focalX: Double = 0.50,
        focalY: Double,
        fitMode: HeroCoverFitMode = .fill,
        canvasAspect: CGFloat,
        fallbackRGB: (Double, Double, Double)
    ) -> HeroBackdropToneSnapshot {
        let fallbackTone = HeroRegionTone(red: fallbackRGB.0, green: fallbackRGB.1, blue: fallbackRGB.2)
        guard let image,
              let cgImage = DashboardHeroCoverStore.underlyingCGImage(from: image),
              cgImage.width > 0,
              cgImage.height > 0
        else {
            return HeroBackdropToneSnapshot(
                hasPhoto: false,
                topLeft: fallbackTone,
                topRight: fallbackTone,
                danmakuColumns: Array(repeating: fallbackTone, count: Self.danmakuColumnCount),
                bottomStrip: fallbackTone
            )
        }
        
        let clampedAspect = max(0.4, min(10.0, canvasAspect))
        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let imgAspect = imgW / max(1, imgH)
        let clampedFocalX = max(0.0, min(1.0, focalX))
        let clampedFocalY = max(0.0, min(1.0, focalY))
        
        // Match HeroPhotoFadeBackdrop's crop geometry (`CGImage.cropping(to:)` uses top-left pixel coordinates).
        let cropRect: CGRect
        if fitMode == .fit {
            cropRect = CGRect(x: 0, y: 0, width: imgW, height: imgH)
        } else if imgAspect <= clampedAspect {
            let visibleH = min(imgH, imgW / clampedAspect)
            let overflowY = max(0, imgH - visibleH)
            cropRect = CGRect(
                x: 0,
                y: overflowY * CGFloat(clampedFocalY),
                width: imgW,
                height: max(1, visibleH)
            ).integral
        } else {
            let visibleW = min(imgW, imgH * clampedAspect)
            let overflowX = max(0, imgW - visibleW)
            cropRect = CGRect(
                x: overflowX * CGFloat(clampedFocalX),
                y: 0,
                width: max(1, visibleW),
                height: imgH
            ).integral
        }
        
        let cropped = cgImage.cropping(to: cropRect) ?? cgImage
        let sampleW = 48
        let sampleH = 24
        var bytes = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        
        guard let ctx = CGContext(
            data: &bytes,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return HeroBackdropToneSnapshot(
                hasPhoto: true,
                topLeft: fallbackTone,
                topRight: fallbackTone,
                danmakuColumns: Array(repeating: fallbackTone, count: Self.danmakuColumnCount),
                bottomStrip: fallbackTone
            )
        }
        ctx.interpolationQuality = .low
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
        
        func averageTone(xMin: Double, xMax: Double, yMin: Double, yMax: Double) -> HeroRegionTone {
            let ix0 = max(0, min(sampleW - 1, Int(floor(xMin * Double(sampleW)))))
            let ix1 = max(ix0 + 1, min(sampleW, Int(ceil(xMax * Double(sampleW)))))
            let iy0 = max(0, min(sampleH - 1, Int(floor(yMin * Double(sampleH)))))
            let iy1 = max(iy0 + 1, min(sampleH, Int(ceil(yMax * Double(sampleH)))))
            var sumR = 0.0
            var sumG = 0.0
            var sumB = 0.0
            var count = 0.0
            for py in iy0..<iy1 {
                for px in ix0..<ix1 {
                    let offset = (py * sampleW + px) * 4
                    let a = Double(bytes[offset + 3]) / 255.0
                    let r = a > 0.001 ? min(1.0, (Double(bytes[offset]) / 255.0) / a) : fallbackRGB.0
                    let g = a > 0.001 ? min(1.0, (Double(bytes[offset + 1]) / 255.0) / a) : fallbackRGB.1
                    let b = a > 0.001 ? min(1.0, (Double(bytes[offset + 2]) / 255.0) / a) : fallbackRGB.2
                    sumR += r
                    sumG += g
                    sumB += b
                    count += 1
                }
            }
            guard count > 0 else { return fallbackTone }
            return HeroRegionTone(red: sumR / count, green: sumG / count, blue: sumB / count)
        }
        
        let topLeft = averageTone(xMin: 0.00, xMax: 0.24, yMin: 0.00, yMax: 0.24)
        let topRight = averageTone(xMin: 0.62, xMax: 1.00, yMin: 0.00, yMax: 0.24)
        let bottomStrip = averageTone(xMin: 0.04, xMax: 0.96, yMin: 0.56, yMax: 0.84)
        
        var columns: [HeroRegionTone] = []
        columns.reserveCapacity(Self.danmakuColumnCount)
        let step = 1.0 / Double(Self.danmakuColumnCount)
        for idx in 0..<Self.danmakuColumnCount {
            let x0 = Double(idx) * step
            let x1 = min(1.0, x0 + step)
            columns.append(averageTone(xMin: x0, xMax: x1, yMin: 0.22, yMax: 0.64))
        }
        
        return HeroBackdropToneSnapshot(
            hasPhoto: true,
            topLeft: topLeft,
            topRight: topRight,
            danmakuColumns: columns,
            bottomStrip: bottomStrip
        )
    }
}


private struct DashboardAchievementHeroBar<EmbeddedRow1: View>: View {
    
    let profile: UserProfile
    let avatarImage: NSImage?
    let snapshot: DashboardSnapshot
    let heroHeight: CGFloat
    let innerGap: CGFloat
    let bottomPad: CGFloat
    let maxContentWidth: CGFloat?
    let outerPadH: CGFloat
    let outerPadV: CGFloat
    let viewportSize: CGSize
    let compact: Bool
    let palette: DashPalette
    let onBack: (() -> Void)?
    let embeddedRow1: () -> EmbeddedRow1
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var coverStore = DashboardHeroCoverStore.shared
    @State private var serialCode: String
    @State private var hasProLicense: Bool
    @State private var isDanmakuEnabled: Bool
    @State private var activityGate = AppActivityRenderGate.shared
    @State private var isWindowVisible = true
    @State private var isDanmakuHovered = false
    @State private var isDanmakuSettled = false
    @State private var danmakuSettleTask: Task<Void, Never>?
    @State private var isBackHovered = false
    @State private var isToggleHovered = false
    @State private var isCoverButtonHovered = false
    @State private var isDropTargeted = false
    @State private var isAdjustingCover = false
    @State private var dragStartFocal: (x: Double, y: Double)? = nil
    @State private var hasAppeared = false
    @State private var startDate = Date()
    @State private var toneSnapshot: HeroBackdropToneSnapshot
    @State private var lastSampleAspectBucket: Int = 0
    @State private var isShowingHeroBgLibraryPicker = false
    
    
    init(
        profile: UserProfile,
        avatarImage: NSImage?,
        snapshot: DashboardSnapshot,
        heroHeight: CGFloat,
        innerGap: CGFloat,
        bottomPad: CGFloat,
        maxContentWidth: CGFloat? = nil,
        outerPadH: CGFloat = 0,
        outerPadV: CGFloat = 0,
        viewportSize: CGSize = .zero,
        compact: Bool,
        palette: DashPalette,
        onBack: (() -> Void)?,
        @ViewBuilder embeddedRow1: @escaping () -> EmbeddedRow1
    ) {
        self.profile = profile
        self.avatarImage = avatarImage
        self.snapshot = snapshot
        self.heroHeight = heroHeight
        self.innerGap = innerGap
        self.bottomPad = bottomPad
        self.maxContentWidth = maxContentWidth
        self.outerPadH = outerPadH
        self.outerPadV = outerPadV
        self.viewportSize = viewportSize
        self.compact = compact
        self.palette = palette
        self.onBack = onBack
        self.embeddedRow1 = embeddedRow1
        
        let db = CotLocalDatabase.shared
        var serial = db.string(forKey: CotLocalDatabase.ConfigKey.cotPassSerialCode)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if serial.isEmpty {
            serial = CotPassLicense.generateSerialCode()
            db.set(serial, forKey: CotLocalDatabase.ConfigKey.cotPassSerialCode)
        }
        let key = db.string(forKey: CotLocalDatabase.ConfigKey.cotPassLicenseKey)
        let tier = CotPassLicense.validate(key) ?? .explorer
        let rawDanmaku = db.string(forKey: CotLocalDatabase.ConfigKey.dashboardDanmakuEnabled, default: "false")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        
        let fallbackRGB = Self.fallbackSurfaceRGB(for: palette)
        let initialAspect: CGFloat = viewportSize.height > 1
            ? (viewportSize.width / viewportSize.height)
            : (compact ? 1.55 : 1.78)
        let initialTones = DashboardHeroCoverStore.shared.initialTones(canvasAspect: initialAspect, fallbackRGB: fallbackRGB)
        
        _serialCode = State(initialValue: serial)
        _hasProLicense = State(initialValue: tier != .explorer)
        _isDanmakuEnabled = State(initialValue: rawDanmaku == "true" || rawDanmaku == "1")
        _toneSnapshot = State(initialValue: initialTones)
    }
    
    
    private static func fallbackSurfaceRGB(for palette: DashPalette) -> (Double, Double, Double) {
        if let srgb = NSColor(palette.card).usingColorSpace(.sRGB) {
            return (Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent))
        }
        return palette.tokens.isDark ? (0.14, 0.15, 0.17) : (0.96, 0.96, 0.97)
    }
    
    
    private var danmakuItems: [DashboardHeroDanmakuScheduler.Item] {
        var tags: [UserPersonalityTag] = []
        let todayTotal = self.snapshot.today.typedChars + self.snapshot.today.aiCompletedChars
        let typed14 = self.snapshot.days14.reduce(0) { $0 + $1.typed }
        let ai14 = self.snapshot.days14.reduce(0) { $0 + $1.ai }
        let sum14 = typed14 + ai14
        if sum14 > 0 {
            let handRatio = Double(typed14) / Double(sum14)
            tags.append(UserPersonalityTag(
                id: "style",
                label: handRatio >= 0.65 ? "手写心流派" : "AI 协创派",
                explanation: "",
                tone: .calm
            ))
        }
        tags.append(UserPersonalityTag(
            id: "pass-tier",
            label: self.hasProLicense ? "PRO 通行证" : "创作通行证",
            explanation: "",
            tone: .sharp
        ))
        let moodLabel = self.snapshot.mood.dominantLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !moodLabel.isEmpty {
            tags.append(UserPersonalityTag(id: "mood", label: moodLabel, explanation: "", tone: .playful))
        }
        if todayTotal > 0 {
            tags.append(UserPersonalityTag(id: "today", label: "今日 \(todayTotal.formatted()) 字", explanation: "", tone: .calm))
        }
        if self.snapshot.currentStreak > 0 {
            tags.append(UserPersonalityTag(id: "streak", label: "连更 \(self.snapshot.currentStreak) 天", explanation: "", tone: .sharp))
        }
        let avg14 = Int(self.snapshot.trendCurve14.averageValue.rounded())
        if avg14 > 0 {
            tags.append(UserPersonalityTag(id: "avg14", label: "日均 \(avg14.formatted()) 字", explanation: "", tone: .warm))
        }
        if sum14 >= 8000 {
            tags.append(UserPersonalityTag(id: "prolific", label: "高产创作者", explanation: "", tone: .warm))
        }
        if self.snapshot.yearlyHeatmap.activeDays >= 60 {
            tags.append(UserPersonalityTag(id: "steady", label: "长期主义者", explanation: "", tone: .playful))
        }
        
        let deduped = UserPersonalityAnalyzer.deduplicatedTags(tags, maxCount: 8)
        return deduped.map {
            DashboardHeroDanmakuScheduler.Item(id: $0.id, text: $0.label, tone: $0.tone)
        }
    }
    
    
    private func refreshAdaptiveTones() {
        let aspect: CGFloat = self.viewportSize.height > 1
            ? (self.viewportSize.width / self.viewportSize.height)
            : (self.compact ? 1.55 : 1.78)
        let sampled = HeroCoverToneSampler.sample(
            image: self.coverStore.coverImage,
            focalX: self.coverStore.focalX,
            focalY: self.coverStore.focalY,
            fitMode: self.coverStore.fitMode,
            canvasAspect: aspect,
            fallbackRGB: Self.fallbackSurfaceRGB(for: self.palette)
        )
        if sampled != self.toneSnapshot {
            withAnimation(.easeInOut(duration: 0.22)) {
                self.toneSnapshot = sampled
            }
        }
    }
    
    
    var body: some View {
        let streakDays = max(1, self.snapshot.currentStreak)
        let todayTotal = self.snapshot.today.typedChars + self.snapshot.today.aiCompletedChars
        let avg14 = Int(self.snapshot.trendCurve14.averageValue.rounded())
        let hasPhoto = (self.coverStore.coverImage != nil)
        let coverImageID = self.coverStore.coverImage.map(ObjectIdentifier.init)
        let moodLabel = self.snapshot.mood.dominantLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayMood = moodLabel.isEmpty ? AppLanguage.text("冷静", en: "Calm") : moodLabel
        let padH: CGFloat = DashboardCornerMetrics.unifiedInset(compact: self.compact)
        let aspectBucket = Int(((self.viewportSize.width / max(1, self.viewportSize.height)) * 20).rounded())
        
        VStack(alignment: .leading, spacing: 0) {
            self.heroHeaderZone(
                todayTotal: todayTotal,
                streakDays: streakDays,
                avg14: avg14,
                displayMood: displayMood,
                hasPhoto: hasPhoto,
                padH: padH
            )
            .frame(height: self.heroHeight, alignment: .topLeading)
            
            self.embeddedRow1()
                .padding(.top, self.innerGap)
                .padding(.bottom, self.bottomPad)
                .allowsHitTesting(!self.isAdjustingCover)
        }
        .padding(.horizontal, self.outerPadH)
        .padding(.vertical, self.outerPadV)
        .frame(maxWidth: self.maxContentWidth ?? .infinity, alignment: .topLeading)
        .overlay {
            if self.isDropTargeted || self.isAdjustingCover {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        self.isDropTargeted ? self.palette.accentFill : self.palette.accentFill.opacity(0.65),
                        lineWidth: 1.5
                    )
                    .padding(4)
            }
        }
        .simultaneousGesture(self.coverRepositionGesture(hasPhoto: hasPhoto))
        .onDrop(of: [.fileURL], isTargeted: self.$isDropTargeted) { providers in
            self.handleImageDrop(providers: providers)
        }
        .observeWindowRenderActivity(self.$isWindowVisible)
        .onAppear {
            self.lastSampleAspectBucket = aspectBucket
            self.refreshAdaptiveTones()
            self.armDanmakuShowcaseWindow()
            guard !self.hasAppeared else { return }
            withAnimation(DashMotion.resolve(DashMotion.chartReveal.delay(0.08))) {
                self.hasAppeared = true
            }
        }
        .onDisappear {
            self.danmakuSettleTask?.cancel()
            self.danmakuSettleTask = nil
        }
        .onChange(of: self.isDanmakuEnabled) { _, enabled in
            if enabled {
                self.armDanmakuShowcaseWindow()
            } else {
                self.danmakuSettleTask?.cancel()
                self.isDanmakuSettled = true
            }
        }
        .onChange(of: coverImageID) { _, _ in
            self.isAdjustingCover = false
            self.refreshAdaptiveTones()
        }
        .onChange(of: self.coverStore.focalX) { _, _ in
            self.refreshAdaptiveTones()
        }
        .onChange(of: self.coverStore.focalY) { _, _ in
            self.refreshAdaptiveTones()
        }
        .onChange(of: self.coverStore.fitMode) { _, _ in
            self.refreshAdaptiveTones()
        }
        .onChange(of: self.palette.tokens.isDark) { _, _ in
            self.refreshAdaptiveTones()
        }
        .onChange(of: aspectBucket) { _, newBucket in
            guard newBucket != self.lastSampleAspectBucket else { return }
            self.lastSampleAspectBucket = newBucket
            self.refreshAdaptiveTones()
        }
    }
    
    
    private func heroHeaderZone(
        todayTotal: Int,
        streakDays: Int,
        avg14: Int,
        displayMood: String,
        hasPhoto: Bool,
        padH: CGFloat
    ) -> some View {
        let isShortHero = self.compact || self.heroHeight < 136
        let padTop: CGFloat = isShortHero ? 9 : 11
        let rowHeight: CGFloat = isShortHero ? 44 : 50
        let topLeftTone = self.toneSnapshot.topLeft
        let topRightTone = self.toneSnapshot.topRight
        
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                if let onBack = self.onBack {
                    self.heroBackButton(tone: topLeftTone, hasPhoto: hasPhoto, action: onBack)
                } else {
                    Color.clear
                        .frame(width: 1, height: 28)
                }
                
                Spacer(minLength: 12)
                
                HStack(spacing: 8) {
                    if self.compact {
                        let badgeGlass = HeroAdaptiveGlassTokens.resolve(
                            for: topRightTone,
                            hasPhoto: hasPhoto,
                            hovered: false,
                            palette: self.palette
                        )
                        Text(displayMood)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(badgeGlass.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background {
                                self.adaptiveGlassCapsule(glass: badgeGlass)
                            }
                    }
                    
                    self.danmakuToggleButton(tone: topRightTone, hasPhoto: hasPhoto)
                    self.coverImageControlPill(tone: topRightTone, hasPhoto: hasPhoto)
                }
            }
            .padding(.horizontal, max(2, padH * 0.4))
            .padding(.top, padTop)
            .frame(height: 28 + padTop, alignment: .top)
            
            ZStack {
                if self.isDanmakuEnabled && !self.isAdjustingCover {
                    GeometryReader { stageGeo in
                        let shouldTickDanmaku = IdleRenderPolicy.shouldAnimateAmbientStage(
                            hasContent: !self.danmakuItems.isEmpty,
                            isInteracting: self.isDanmakuHovered,
                            isSettled: self.isDanmakuSettled,
                            reduceMotion: self.reduceMotion || AnimationConstants.isReducedMotionEnabled,
                            isAppActive: self.activityGate.isAppActive,
                            isWindowVisible: self.isWindowVisible
                        )
                        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldTickDanmaku)) { timeline in
                            let elapsed = max(0, timeline.date.timeIntervalSince(self.startDate))
                            self.adaptiveDanmakuStage(
                                size: stageGeo.size,
                                items: self.danmakuItems,
                                elapsed: elapsed,
                                hasPhoto: hasPhoto
                            )
                        }
                    }
                    .clipped()
                    .onHover { hovering in
                        self.isDanmakuHovered = hovering
                        if !hovering {
                            self.armDanmakuShowcaseWindow(durationSeconds: 3.0)
                        } else {
                            self.danmakuSettleTask?.cancel()
                            self.isDanmakuSettled = false
                        }
                    }
                    .transition(.opacity)
                }
                
                if self.isAdjustingCover && hasPhoto {
                    self.coverRepositionHUD(topRightTone: topRightTone)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 2)
            
            HStack(alignment: .center, spacing: 0) {
                self.identityLockup(streakDays: streakDays, overPhoto: hasPhoto)
                    .frame(width: self.compact ? 182 : 216, alignment: .leading)
                
                Rectangle()
                    .fill(hasPhoto ? Color.white.opacity(0.28) : self.palette.hairlineStrong.opacity(0.65))
                    .frame(width: 0.75, height: self.compact ? 22 : 26)
                    .padding(.horizontal, self.compact ? 12 : 16)
                
                self.telemetryMatrixZone(
                    todayTotal: todayTotal,
                    streakDays: streakDays,
                    avg14: avg14,
                    displayMood: displayMood,
                    overPhoto: hasPhoto
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, max(4, padH * 0.6))
            .frame(height: rowHeight)
        }
    }
    
    
    private func armDanmakuShowcaseWindow(durationSeconds: Double = 8.0) {
        self.danmakuSettleTask?.cancel()
        guard self.isDanmakuEnabled, !self.danmakuItems.isEmpty else {
            self.isDanmakuSettled = true
            return
        }
        self.isDanmakuSettled = false
        self.danmakuSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(durationSeconds))
            guard !Task.isCancelled else { return }
            if !self.isDanmakuHovered {
                self.isDanmakuSettled = true
            }
        }
    }
    
    
    private func coverRepositionHUD(topRightTone: HeroRegionTone) -> some View {
        let hudGlass = HeroAdaptiveGlassTokens.resolve(
            for: topRightTone,
            hasPhoto: true,
            hovered: true,
            palette: self.palette
        )
        return HStack(spacing: 10) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 11, weight: .semibold))
            Text(AppLanguage.text("拖动画面调整构图", en: "Drag to adjust framing"))
                .font(.system(size: 11.5, weight: .medium))
            
            Button {
                withAnimation(DashMotion.resolve(DashMotion.quick)) {
                    self.coverStore.applySmartAutoFocal()
                }
            } label: {
                Text(AppLanguage.text("智能对焦", en: "Auto Focus"))
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(self.palette.accentFill.opacity(0.22), in: Capsule())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            Button {
                withAnimation(DashMotion.resolve(DashMotion.quick)) {
                    self.isAdjustingCover = false
                }
            } label: {
                Text(AppLanguage.text("完成", en: "Done"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(self.palette.tokens.onAccentInk)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(self.palette.accentFill, in: Capsule())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
        .foregroundStyle(hudGlass.ink)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background {
            self.adaptiveGlassCapsule(glass: hudGlass)
        }
    }
    
    
    private func coverRepositionGesture(hasPhoto: Bool) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard self.isAdjustingCover,
                      hasPhoto,
                      self.coverStore.fitMode == .fill,
                      let cover = self.coverStore.coverImage
                else { return }
                if self.dragStartFocal == nil {
                    self.dragStartFocal = (self.coverStore.focalX, self.coverStore.focalY)
                }
                guard let start = self.dragStartFocal else { return }
                let targetW = max(1, self.viewportSize.width)
                let targetH = max(1, self.viewportSize.height)
                let imgAspect: CGFloat = {
                    if let cg = DashboardHeroCoverStore.underlyingCGImage(from: cover), cg.height > 0 {
                        return CGFloat(cg.width) / CGFloat(cg.height)
                    }
                    return cover.size.height > 0 ? (cover.size.width / cover.size.height) : 1.77
                }()
                let targetAspect = targetW / targetH
                if imgAspect >= targetAspect {
                    let renderedW = targetH * imgAspect
                    let overflowX = max(1, renderedW - targetW)
                    self.coverStore.focalX = max(0, min(1, start.x - Double(value.translation.width / overflowX)))
                } else {
                    let renderedH = targetW / max(0.2, imgAspect)
                    let overflowY = max(1, renderedH - targetH)
                    self.coverStore.focalY = max(0, min(1, start.y - Double(value.translation.height / overflowY)))
                }
            }
            .onEnded { _ in
                self.dragStartFocal = nil
            }
    }
    
    
    private func handleImageDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL? = {
                if let data = item as? Data {
                    return URL(dataRepresentation: data, relativeTo: nil)
                }
                if let direct = item as? URL {
                    return direct
                }
                return nil
            }()
            guard let url else { return }
            Task { @MainActor in
                _ = self.coverStore.setCoverImage(from: url)
            }
        }
        return true
    }
    
    
    private func adaptiveGlassCapsule(glass: HeroAdaptiveGlassTokens) -> some View {
        Capsule()
            .fill(.ultraThinMaterial)
            .overlay(
                Capsule()
                    .fill(glass.fillTint)
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [glass.topSpecular, glass.border],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
            )
    }
    
    
    private func heroBackButton(tone: HeroRegionTone, hasPhoto: Bool, action: @escaping () -> Void) -> some View {
        let glass = HeroAdaptiveGlassTokens.resolve(
            for: tone,
            hasPhoto: hasPhoto,
            hovered: self.isBackHovered,
            palette: self.palette
        )
        return Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                Text(AppLanguage.text("返回", en: "Back"))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(glass.ink)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background {
                self.adaptiveGlassCapsule(glass: glass)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(DashboardCardButtonStyle(pressedScale: 0.99))
        .pointerStyle(.link)
        .onHover { hovering in
            if hovering != self.isBackHovered {
                self.isBackHovered = hovering
            }
        }
    }
    
    
    @ViewBuilder
    private func coverImageControlPill(tone: HeroRegionTone, hasPhoto: Bool) -> some View {
        let glass = HeroAdaptiveGlassTokens.resolve(
            for: tone,
            hasPhoto: hasPhoto,
            hovered: self.isCoverButtonHovered,
            palette: self.palette
        )
        let pillLabel = HStack(spacing: 5) {
            Image(systemName: hasPhoto ? "photo" : "photo.badge.plus")
                .font(.system(size: 10.5, weight: .semibold))
            Text(hasPhoto
                 ? AppLanguage.text("背景图", en: "Cover")
                 : AppLanguage.text("上传背景", en: "Add Cover"))
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(glass.ink)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background {
            self.adaptiveGlassCapsule(glass: glass)
        }
        .contentShape(Capsule())
        
        Group {
            if hasPhoto {
                Menu {
                    self.coverSettingsMenuContent()
                } label: {
                    pillLabel
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .environment(\.colorScheme, tone.isLightBackground ? .light : .dark)
                .fixedSize()
                .pointerStyle(.link)
                .onHover { hovering in
                    guard hovering != self.isCoverButtonHovered else { return }
                    withAnimation(DashMotion.resolve(DashMotion.quick)) {
                        self.isCoverButtonHovered = hovering
                    }
                }
            } else {
                Menu {
                    Button {
                        self.isShowingHeroBgLibraryPicker = true
                    } label: {
                        Label(AppLanguage.text("从背景库选择…", en: "Choose from Library…"), systemImage: "photo.stack")
                    }
                    
                    Button {
                        self.coverStore.presentImagePicker()
                    } label: {
                        Label(AppLanguage.text("上传本地图片…", en: "Upload Image…"), systemImage: "photo.badge.plus")
                    }
                } label: {
                    pillLabel
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .environment(\.colorScheme, tone.isLightBackground ? .light : .dark)
                .fixedSize()
                .pointerStyle(.link)
                .onHover { hovering in
                    guard hovering != self.isCoverButtonHovered else { return }
                    withAnimation(DashMotion.resolve(DashMotion.quick)) {
                        self.isCoverButtonHovered = hovering
                    }
                }
            }
        }
        .popover(isPresented: self.$isShowingHeroBgLibraryPicker, arrowEdge: .bottom) {
            BackgroundLibraryPickerPopover(
                title: AppLanguage.text("选择数据看板背景", en: "Choose Dashboard Cover"),
                onSelect: { asset in
                    _ = UserMediaLibraryStore.shared.applyBackgroundToDashboardHero(assetID: asset.id, heroStore: self.coverStore)
                    self.isShowingHeroBgLibraryPicker = false
                },
                onClear: hasPhoto ? {
                    self.coverStore.clearCoverImage()
                    self.isShowingHeroBgLibraryPicker = false
                } : nil
            )
        }
    }
    
    
    @ViewBuilder
    private func coverSettingsMenuContent() -> some View {
        Button {
            self.isShowingHeroBgLibraryPicker = true
        } label: {
            Label(AppLanguage.text("从背景库选择…", en: "Choose from Library…"), systemImage: "photo.stack")
        }
        
        Button {
            self.coverStore.presentImagePicker()
        } label: {
            Label(AppLanguage.text("更换本地图片…", en: "Choose Local Image…"), systemImage: "photo.badge.plus")
        }
        
        Divider()
        
        Button {
            withAnimation(DashMotion.resolve(DashMotion.standard)) {
                self.coverStore.fitMode = .fill
            }
        } label: {
            HStack {
                Text(AppLanguage.text("铺满裁切 (Fill)", en: "Fill Frame"))
                if self.coverStore.fitMode == .fill { Image(systemName: "checkmark") }
            }
        }
        
        Button {
            withAnimation(DashMotion.resolve(DashMotion.standard)) {
                self.isAdjustingCover = false
                self.coverStore.fitMode = .fit
            }
        } label: {
            HStack {
                Text(AppLanguage.text("完整适配 (不裁切)", en: "Fit Whole Image"))
                if self.coverStore.fitMode == .fit { Image(systemName: "checkmark") }
            }
        }
        
        Divider()
        
        Menu(AppLanguage.text("背景柔化", en: "Backdrop Blur")) {
            ForEach(HeroCoverBlurStyle.allCases, id: \.self) { style in
                Button {
                    withAnimation(DashMotion.resolve(DashMotion.standard)) {
                        self.coverStore.blurStyle = style
                    }
                } label: {
                    HStack {
                        Text(style.label)
                        if self.coverStore.blurStyle == style { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        
        if self.coverStore.fitMode == .fill {
            Divider()
            
            Button {
                withAnimation(DashMotion.resolve(DashMotion.quick)) {
                    self.isAdjustingCover.toggle()
                }
            } label: {
                Label(
                    self.isAdjustingCover
                        ? AppLanguage.text("退出拖拽构图", en: "Finish Dragging")
                        : AppLanguage.text("拖拽调整构图", en: "Drag to Reposition"),
                    systemImage: "arrow.up.and.down.and.arrow.left.and.right"
                )
            }
            
            Button {
                withAnimation(DashMotion.resolve(DashMotion.quick)) {
                    self.coverStore.applySmartAutoFocal()
                }
            } label: {
                Label(AppLanguage.text("智能识别对焦", en: "Smart Auto Focus"), systemImage: "viewfinder")
            }
            
            Menu(AppLanguage.text("垂直构图重心", en: "Vertical Focus")) {
                Button {
                    withAnimation(DashMotion.resolve(DashMotion.quick)) { self.coverStore.focalY = 0.08 }
                } label: {
                    HStack {
                        Text(AppLanguage.text("画面顶部", en: "Top Edge"))
                        if self.coverStore.focalY < 0.16 { Image(systemName: "checkmark") }
                    }
                }
                Button {
                    withAnimation(DashMotion.resolve(DashMotion.quick)) { self.coverStore.focalY = 0.25 }
                } label: {
                    HStack {
                        Text(AppLanguage.text("画面偏上", en: "Upper"))
                        if self.coverStore.focalY >= 0.16 && self.coverStore.focalY < 0.38 { Image(systemName: "checkmark") }
                    }
                }
                Button {
                    withAnimation(DashMotion.resolve(DashMotion.quick)) {
                        self.coverStore.focalY = 0.50
                        self.coverStore.focalX = 0.50
                    }
                } label: {
                    HStack {
                        Text(AppLanguage.text("画面居中", en: "Center"))
                        if self.coverStore.focalY >= 0.38 && self.coverStore.focalY <= 0.64 { Image(systemName: "checkmark") }
                    }
                }
                Button {
                    withAnimation(DashMotion.resolve(DashMotion.quick)) { self.coverStore.focalY = 0.78 }
                } label: {
                    HStack {
                        Text(AppLanguage.text("画面偏下", en: "Lower"))
                        if self.coverStore.focalY > 0.64 && self.coverStore.focalY < 0.90 { Image(systemName: "checkmark") }
                    }
                }
                Button {
                    withAnimation(DashMotion.resolve(DashMotion.quick)) { self.coverStore.focalY = 0.96 }
                } label: {
                    HStack {
                        Text(AppLanguage.text("画面底部", en: "Bottom Edge"))
                        if self.coverStore.focalY >= 0.90 { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        
        Divider()
        
        Button(role: .destructive) {
            withAnimation(DashMotion.resolve(DashMotion.standard)) {
                self.isAdjustingCover = false
                self.coverStore.clearCoverImage()
            }
        } label: {
            Label(AppLanguage.text("移除背景图片", en: "Remove Cover"), systemImage: "trash")
        }
    }
    
    
    private func identityLockup(streakDays: Int, overPhoto: Bool) -> some View {
        let tierBadge = self.hasProLicense ? "PRO" : "PASS"
        let subLabel = "#\(String(self.serialCode.prefix(4)))"
        let nameGradient: LinearGradient = overPhoto
            ? LinearGradient(
                colors: [Color.white, Color.white.opacity(0.84)],
                startPoint: .top,
                endPoint: .bottom
            )
            : LinearGradient(
                colors: [self.palette.pine, self.palette.pine.opacity(0.76)],
                startPoint: .top,
                endPoint: .bottom
            )
        let secondaryInk: Color = overPhoto ? Color.white.opacity(0.78) : self.palette.mutedInk
        let textShadow: Color = overPhoto ? Color.black.opacity(0.32) : .clear
        
        return HStack(alignment: .center, spacing: 11) {
            self.authorPortrait(size: self.compact ? 38 : 44)
            
            VStack(alignment: .leading, spacing: 3) {
                Text(self.profile.displayName)
                    .font(.system(size: self.compact ? 16.5 : 19, weight: .bold))
                    .foregroundStyle(nameGradient)
                    .shadow(color: textShadow, radius: 3, y: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
                
                HStack(spacing: 6) {
                    Text(tierBadge)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(overPhoto ? .white : self.palette.accentFill)
                        .padding(.horizontal, 6.5)
                        .frame(height: 16)
                        .background(
                            LinearGradient(
                                colors: overPhoto
                                    ? [Color.white.opacity(0.28), Color.white.opacity(0.12)]
                                    : [self.palette.tokens.positivePillBg, self.palette.accentFill.opacity(0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(
                                overPhoto ? Color.white.opacity(0.38) : self.palette.accentFill.opacity(0.22),
                                lineWidth: 0.65
                            )
                        }
                    
                    Text(subLabel)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                        .shadow(color: textShadow, radius: 1.5, y: 0.5)
                        .lineLimit(1)
                }
            }
            
            Spacer(minLength: 0)
        }
    }
    
    
    private func telemetryMatrixZone(
        todayTotal: Int,
        streakDays: Int,
        avg14: Int,
        displayMood: String,
        overPhoto: Bool
    ) -> some View {
        let rhythmBars = Array(self.snapshot.busyness.slices.suffix(6))
        let heroInkGradient: LinearGradient = overPhoto
            ? LinearGradient(
                colors: [Color.white, Color.white.opacity(0.84)],
                startPoint: .top,
                endPoint: .bottom
            )
            : LinearGradient(
                colors: [self.palette.pine, self.palette.pine.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
        let labelInk: Color = overPhoto ? Color.white.opacity(0.78) : self.palette.mutedInk
        let accentInk: Color = overPhoto ? self.palette.tokens.heat4 : self.palette.tokens.heat3
        let inactiveBar: Color = overPhoto ? Color.white.opacity(0.28) : self.palette.tokens.heat3.opacity(0.22)
        let textShadow: Color = overPhoto ? Color.black.opacity(0.28) : .clear
        
        return HStack(alignment: .center, spacing: 0) {
            self.headerStatBlock(
                label: AppLanguage.text("今日码字", en: "Today"),
                value: todayTotal.formatted(),
                unit: AppLanguage.text("字", en: "ch"),
                overPhoto: overPhoto
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            
            self.headerStatBlock(
                label: AppLanguage.text("连续", en: "Streak"),
                value: "\(streakDays)",
                unit: AppLanguage.text("天", en: "d"),
                overPhoto: overPhoto
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            
            self.headerStatBlock(
                label: AppLanguage.text("年度活跃", en: "Active"),
                value: "\(self.snapshot.yearlyHeatmap.activeDays)",
                unit: AppLanguage.text("天", en: "d"),
                overPhoto: overPhoto
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            
            if !self.compact && avg14 > 0 {
                self.headerStatBlock(
                    label: AppLanguage.text("14日均", en: "14d"),
                    value: avg14.formatted(),
                    unit: AppLanguage.text("字", en: "ch"),
                    overPhoto: overPhoto
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            
            if !self.compact {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(AppLanguage.text("心境", en: "Mood"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(labelInk)
                        Text("\(self.snapshot.mood.score)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(accentInk)
                            .contentTransition(.numericText())
                    }
                    .shadow(color: textShadow, radius: 1.5, y: 0.5)
                    .lineLimit(1)
                    
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(displayMood)
                            .font(.system(size: 19.5, weight: .bold))
                            .foregroundStyle(heroInkGradient)
                            .shadow(color: textShadow, radius: 3, y: 1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(Array(rhythmBars.enumerated()), id: \.element.id) { idx, slice in
                                let h = max(5, CGFloat(slice.intensity) * 18)
                                Capsule(style: .continuous)
                                    .fill(slice.intensity > 0.35 ? accentInk : inactiveBar)
                                    .frame(width: 3, height: h)
                                    .scaleEffect(
                                        y: self.hasAppeared || DashMotion.isReducedMotion ? 1.0 : 0.15,
                                        anchor: .bottom
                                    )
                                    .animation(
                                        DashMotion.resolve(DashMotion.springCard.delay(Double(idx) * 0.035)),
                                        value: self.hasAppeared
                                    )
                            }
                        }
                        .frame(height: 18, alignment: .bottom)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    
    
    private func danmakuToggleButton(tone: HeroRegionTone, hasPhoto: Bool) -> some View {
        let glass = HeroAdaptiveGlassTokens.resolve(
            for: tone,
            hasPhoto: hasPhoto,
            hovered: self.isToggleHovered,
            palette: self.palette
        )
        return Button {
            let next = !self.isDanmakuEnabled
            if next {
                self.startDate = Date()
            }
            withAnimation(DashMotion.resolve(DashMotion.quick)) {
                self.isDanmakuEnabled = next
            }
            CotLocalDatabase.shared.set(
                next ? "true" : "false",
                forKey: CotLocalDatabase.ConfigKey.dashboardDanmakuEnabled
            )
        } label: {
            HStack(spacing: 6) {
                Text(AppLanguage.text("弹幕", en: "Ticker"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(glass.ink)
                
                ZStack(alignment: self.isDanmakuEnabled ? .trailing : .leading) {
                    Capsule()
                        .fill(self.isDanmakuEnabled ? self.palette.accentFill : glass.inactiveTrack)
                        .frame(width: 24, height: 14)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                        .padding(.horizontal, 2)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background {
                self.adaptiveGlassCapsule(glass: glass)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(DashboardCardButtonStyle(pressedScale: 0.99))
        .pointerStyle(.link)
        .onHover { hovering in
            if hovering != self.isToggleHovered {
                self.isToggleHovered = hovering
            }
        }
    }
    
    
    private func authorPortrait(size: CGFloat) -> some View {
        ZStack {
            if let avatarImage = self.avatarImage {
                Image(nsImage: avatarImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                UserAvatarCircleView(profile: self.profile, size: size, customImage: nil)
                    .frame(width: size, height: size)
                    .clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    Color.white.opacity(self.palette.tokens.isDark ? 0.14 : 0.65),
                    lineWidth: 0.6
                )
        )
    }
    
    
    private func headerStatBlock(label: String, value: String, unit: String, overPhoto: Bool) -> some View {
        let valueGradient: LinearGradient = overPhoto
            ? LinearGradient(
                colors: [Color.white, Color.white.opacity(0.84)],
                startPoint: .top,
                endPoint: .bottom
            )
            : LinearGradient(
                colors: [self.palette.pine, self.palette.pine.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
        let labelInk: Color = overPhoto ? Color.white.opacity(0.78) : self.palette.mutedInk
        let textShadow: Color = overPhoto ? Color.black.opacity(0.28) : .clear
        
        return VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(labelInk)
                .shadow(color: textShadow, radius: 1.5, y: 0.5)
                .lineLimit(1)
            
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: self.compact ? 17.5 : 20, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(valueGradient)
                    .shadow(color: textShadow, radius: 3, y: 1)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                Text(unit)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(labelInk)
                    .shadow(color: textShadow, radius: 1.5, y: 0.5)
                    .lineLimit(1)
            }
        }
    }
    
    
    private func adaptiveDanmakuStage(
        size: CGSize,
        items: [DashboardHeroDanmakuScheduler.Item],
        elapsed: TimeInterval,
        hasPhoto: Bool
    ) -> some View {
        let pillHeight: CGFloat = self.compact ? 22 : 24
        let laneGap: CGFloat = 8
        let minLanePitch: CGFloat = pillHeight + laneGap
        let laneCount = max(1, min(3, Int(floor((size.height + laneGap) / minLanePitch))))
        let totalTrackH = CGFloat(laneCount) * pillHeight + CGFloat(max(0, laneCount - 1)) * laneGap
        let topOrigin = max(0, (size.height - totalTrackH) * 0.5)
        let maxW: CGFloat = items.map { DashboardHeroDanmakuScheduler.estimatedPillSize(for: $0.text).width }.max() ?? 116
        let step: CGFloat = maxW + 52
        let perLaneCount = max(1, Int(ceil(Double(items.count) / Double(laneCount))))
        let cycle: CGFloat = max(size.width + maxW + 72, CGFloat(perLaneCount) * step)
        
        return ZStack(alignment: .topLeading) {
            if size.height >= pillHeight {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    self.danmakuPillItem(
                        idx: idx,
                        item: item,
                        size: size,
                        pillHeight: pillHeight,
                        minLanePitch: minLanePitch,
                        laneCount: laneCount,
                        topOrigin: topOrigin,
                        maxW: maxW,
                        step: step,
                        cycle: cycle,
                        elapsed: elapsed,
                        hasPhoto: hasPhoto
                    )
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func danmakuPillItem(
        idx: Int,
        item: DashboardHeroDanmakuScheduler.Item,
        size: CGSize,
        pillHeight: CGFloat,
        minLanePitch: CGFloat,
        laneCount: Int,
        topOrigin: CGFloat,
        maxW: CGFloat,
        step: CGFloat,
        cycle: CGFloat,
        elapsed: TimeInterval,
        hasPhoto: Bool
    ) -> some View {
        let lane = idx % laneCount
        let pillSize = DashboardHeroDanmakuScheduler.estimatedPillSize(for: item.text)
        let speed: CGFloat = switch lane {
            case 0: 21.0
            case 1: 16.5
            default: 24.5
        }
        let phaseOffset: CGFloat = CGFloat(lane) * (step * 0.46)
        let raw: CGFloat = CGFloat(elapsed) * speed + CGFloat(idx / laneCount) * step + phaseOffset
        let travel: CGFloat = raw.truncatingRemainder(dividingBy: cycle)
        let centerX: CGFloat = (size.width + maxW * 0.5) - travel
        let centerY: CGFloat = topOrigin + CGFloat(lane) * minLanePitch + pillHeight * 0.5
        let edgeDist: CGFloat = min(centerX - pillSize.width * 0.5, size.width - (centerX + pillSize.width * 0.5))
        let fade: Double = min(1.0, max(0.0, Double(edgeDist / 34.0)))
        if fade > 0.02 {
            let normalizedX = Double(centerX / max(1, size.width))
            let localBgTone = self.toneSnapshot.danmakuTone(atNormalizedX: normalizedX)
            let pillGlass = HeroAdaptiveGlassTokens.resolve(
                for: localBgTone,
                hasPhoto: hasPhoto,
                hovered: false,
                palette: self.palette
            )
            let dotColor = HeroAdaptiveGlassTokens.danmakuAccentDot(
                for: item.tone,
                background: localBgTone,
                palette: self.palette
            )
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
                Text(item.text)
                    .font(.system(size: self.compact ? 11.5 : 12, weight: .medium))
                    .foregroundStyle(pillGlass.ink)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 11)
            .frame(height: pillHeight)
            .background {
                self.adaptiveGlassCapsule(glass: pillGlass)
            }
            .position(x: centerX, y: centerY)
            .opacity(fade)
        }
    }
}


/// Seamless full-dashboard backdrop supporting sharp/soft/frosted `.fill` framing, uncropped `.fit` ambient presentation,
/// localized top-band readability scrim, and an intentional full-canvas ambient gradient when no custom photo is set.
private struct HeroPhotoFadeBackdrop: View {
    
    let coverImage: NSImage?
    let focalX: Double
    let focalY: Double
    let fitMode: HeroCoverFitMode
    let blurStyle: HeroCoverBlurStyle
    let heroScrimHeight: CGFloat
    let isReadingMode: Bool
    let palette: DashPalette
    
    var body: some View {
        let isDark = self.palette.tokens.isDark
        let baseCanvas = self.palette.canvasTop
        
        ZStack(alignment: .top) {
            baseCanvas
            
            if let coverImage = self.coverImage {
                GeometryReader { geo in
                    let targetW = max(1, geo.size.width)
                    let targetH = max(1, geo.size.height)
                    let imgAspect: CGFloat = {
                        if let cg = DashboardHeroCoverStore.underlyingCGImage(from: coverImage), cg.height > 0 {
                            return CGFloat(cg.width) / CGFloat(cg.height)
                        }
                        let sz = coverImage.size
                        return sz.height > 0 ? (sz.width / sz.height) : 1.77
                    }()
                    let safeAspect = max(0.2, min(8.0, imgAspect))
                    let targetAspect = targetW / targetH
                    
                    if self.fitMode == .fit {
                        let coverID = "\(ObjectIdentifier(coverImage))"
                        let ambientBackdrop = ImageDownsamplingCache.shared.cachedPreblurredImage(
                            from: coverImage,
                            cacheKey: "hero-fit-ambient-\(coverID)",
                            radius: 28,
                            maxPixelSize: 640
                        ) ?? coverImage
                        let mainImage = self.blurStyle.radius > 0.4
                            ? (ImageDownsamplingCache.shared.cachedPreblurredImage(
                                from: coverImage,
                                cacheKey: "hero-fit-main-\(coverID)",
                                radius: self.blurStyle.radius,
                                maxPixelSize: 1280
                            ) ?? coverImage)
                            : coverImage
                        ZStack(alignment: .center) {
                            Image(nsImage: ambientBackdrop)
                                .resizable()
                                .interpolation(.medium)
                                .aspectRatio(contentMode: .fill)
                                .frame(width: targetW, height: targetH)
                                .scaleEffect(1.08)
                                .clipped()
                            
                            Image(nsImage: mainImage)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: targetW, height: targetH)
                        }
                        .frame(width: targetW, height: targetH)
                        .clipped()
                    } else {
                        let renderedW = safeAspect >= targetAspect ? (targetH * safeAspect) : targetW
                        let renderedH = safeAspect >= targetAspect ? targetH : (targetW / safeAspect)
                        let overflowX = max(0, renderedW - targetW)
                        let overflowY = max(0, renderedH - targetH)
                        let xOffset = -overflowX * CGFloat(max(0.0, min(1.0, self.focalX)))
                        let yOffset = -overflowY * CGFloat(max(0.0, min(1.0, self.focalY)))
                        let coverID = "\(ObjectIdentifier(coverImage))"
                        let displayImage = self.blurStyle.radius > 0.4
                            ? (ImageDownsamplingCache.shared.cachedPreblurredImage(
                                from: coverImage,
                                cacheKey: "hero-fill-\(coverID)",
                                radius: self.blurStyle.radius,
                                maxPixelSize: 1280
                            ) ?? coverImage)
                            : coverImage
                        
                        Image(nsImage: displayImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: renderedW, height: renderedH)
                            .offset(x: xOffset, y: yOffset)
                            .frame(width: targetW, height: targetH, alignment: .topLeading)
                            .clipped()
                    }
                    
                    if self.isReadingMode {
                        Rectangle()
                            .fill(.regularMaterial)
                            .opacity(0.76)
                        baseCanvas.opacity(isDark ? 0.62 : 0.70)
                    } else if self.heroScrimHeight > 0 {
                        let scrimSpan = max(140, self.heroScrimHeight + 40)
                        LinearGradient(
                            stops: [
                                .init(color: Color.black.opacity(isDark ? 0.34 : 0.24), location: 0.00),
                                .init(color: Color.black.opacity(isDark ? 0.22 : 0.14), location: 0.45),
                                .init(color: Color.black.opacity(isDark ? 0.38 : 0.28), location: 0.80),
                                .init(color: Color.clear, location: 1.00),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(width: targetW, height: scrimSpan, alignment: .top)
                    }
                }
            } else {
                let secondaryHue = self.palette.chartSeries.count > 1
                    ? self.palette.chartSeries[1]
                    : self.palette.tokens.secondaryAccent
                ZStack {
                    LinearGradient(
                        stops: [
                            .init(color: self.palette.accentFill.opacity(isDark ? 0.16 : 0.10), location: 0.00),
                            .init(color: secondaryHue.opacity(isDark ? 0.09 : 0.055), location: 0.46),
                            .init(color: baseCanvas.opacity(0.0), location: 0.88),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    
                    RadialGradient(
                        colors: [
                            self.palette.accentFill.opacity(isDark ? 0.14 : 0.085),
                            Color.clear,
                        ],
                        center: UnitPoint(x: 0.80, y: 0.14),
                        startRadius: 16,
                        endRadius: 520
                    )
                    
                    RadialGradient(
                        colors: [
                            secondaryHue.opacity(isDark ? 0.10 : 0.06),
                            Color.clear,
                        ],
                        center: UnitPoint(x: 0.18, y: 0.82),
                        startRadius: 20,
                        endRadius: 480
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }
}


