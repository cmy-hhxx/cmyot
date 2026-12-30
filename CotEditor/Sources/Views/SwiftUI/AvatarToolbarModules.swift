//
//  AvatarToolbarModules.swift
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
import CoreImage
import SwiftUI

// MARK: - Deep Module 1: Avatar Color & Surrounding Danmaku Seam (<= 3 Entry Points)

enum AvatarColorAndDanmakuModule {

    struct AmbientVisuals {
        let palette: AvatarColorExtractor.Palette
        let blurredCover: NSImage?
    }


    /// Entry Point 1: Extracts cached perceptual aurora palette + blurred ambient cover mesh for a profile.
    @MainActor static func resolveAmbientVisuals(
        for profile: UserProfile,
        image: NSImage?
    ) -> AmbientVisuals {
        AmbientVisuals(
            palette: AvatarColorExtractor.extractPalette(for: profile, image: image),
            blurredCover: AvatarColorExtractor.blurredAmbientArtwork(for: profile, image: image)
        )
    }


    /// Entry Point 2: Pure nonisolated 4-band stratified non-overlapping orbit danmaku scheduler.
    nonisolated static func scheduleOrbitTags(
        _ tags: [UserPersonalityTag],
        elapsed: TimeInterval,
        shockExpand: CGFloat = 0
    ) -> [AvatarDanmakuLaneScheduler.ScheduledItem] {
        AvatarDanmakuLaneScheduler.schedule(tags: tags, elapsed: elapsed, shockExpand: shockExpand)
    }


    /// Entry Point 3: Mounts the isolated surrounding danmaku stage around the caller's central avatar view.
    @MainActor static func makeOrbitStage<AvatarContent: View>(
        tags: [UserPersonalityTag],
        selectedTagID: String?,
        accent: Color,
        secondaryAccent: Color,
        shockwaveTimestamp: Date,
        onTapTag: @escaping (UserPersonalityTag) -> Void,
        @ViewBuilder avatarContent: @escaping () -> AvatarContent
    ) -> some View {
        AvatarSurroundingDanmakuStage(
            tags: tags,
            selectedTagID: selectedTagID,
            accent: accent,
            secondaryAccent: secondaryAccent,
            shockwaveTimestamp: shockwaveTimestamp,
            onTapTag: onTapTag,
            avatarContent: avatarContent
        )
    }
}


// MARK: - Deep Module 2: Toolbar Todo Capsule Seam (<= 3 Entry Points)

nonisolated enum QuickTodoDDL: String, CaseIterable, Identifiable, Sendable {
    case min15 = "15分"
    case hour1 = "1小时"
    case tonight = "今晚"
    case none = "无期限"

    var id: String { self.rawValue }
}


enum ToolbarTodoCapsuleModule {

    struct TodoCapsuleSnapshot: Equatable, Sendable {
        let prioritizedTodos: [UserReminder]
        let topUrgencyLevel: Int
        let topBadgeText: String?
        let topDeadlineClockText: String?
        let topCountdownProgress: CGFloat
    }


    /// Entry Point 1: Pure deterministic todo prioritization, urgency grading, and countdown ring evaluation.
    nonisolated static func evaluateCapsuleSnapshot(
        todos: [UserReminder],
        now: Date
    ) -> TodoCapsuleSnapshot {
        let sorted = ToolbarCapsuleTodoHelper.prioritizedTodos(todos)
        guard let top = sorted.first else {
            return TodoCapsuleSnapshot(
                prioritizedTodos: [],
                topUrgencyLevel: 0,
                topBadgeText: nil,
                topDeadlineClockText: nil,
                topCountdownProgress: 0
            )
        }
        let progress: CGFloat = {
            guard top.hasDeadline else { return 0.72 }
            let total = max(60.0, top.dueDate.timeIntervalSince(top.createdAt))
            let remaining = top.dueDate.timeIntervalSince(now)
            if remaining <= 0 { return 1.0 }
            return CGFloat(min(1.0, max(0.08, remaining / total)))
        }()
        return TodoCapsuleSnapshot(
            prioritizedTodos: sorted,
            topUrgencyLevel: ToolbarCapsuleTodoHelper.urgencyLevel(for: top, now: now),
            topBadgeText: ToolbarCapsuleTodoHelper.timeBadgeText(for: top, now: now),
            topDeadlineClockText: ToolbarCapsuleTodoHelper.deadlineClockText(for: top, now: now),
            topCountdownProgress: progress
        )
    }


    /// Entry Point 2: Pure deadline resolver for quick-todo presets (`15m`, `1h`, `Tonight 22:00`, `None`).
    nonisolated static func resolveQuickDeadline(
        _ option: QuickTodoDDL,
        from now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        switch option {
            case .min15:
                return now.addingTimeInterval(15 * 60)
            case .hour1:
                return now.addingTimeInterval(3600)
            case .tonight:
                if let tenPM = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: now),
                   tenPM.timeIntervalSince(now) > 1800
                {
                    return tenPM
                }
                return now.addingTimeInterval(3 * 3600)
            case .none:
                return nil
        }
    }


    /// Entry Point 3: Constructs the standalone AppKit toolbar capsule todo control with isolated countdown leaf views.
    @MainActor static func makeToolbarButtonView() -> ToolbarCapsuleTodoButtonView {
        ToolbarCapsuleTodoButtonView(frame: NSRect(x: 0, y: 0, width: 120, height: 28))
    }
}

// MARK: - Soft Perceptual Avatar Aurora Extractor

@MainActor
enum AvatarColorExtractor {
    
    struct Palette: Equatable {
        let primary: Color
        let secondary: Color
        let tertiary: Color
        let accent: Color
        
        init(primary: Color, secondary: Color, tertiary: Color, accent: Color? = nil) {
            self.primary = primary
            self.secondary = secondary
            self.tertiary = tertiary
            self.accent = accent ?? primary
        }
    }
    
    private static var cache: [String: Palette] = [:]
    private static var blurredArtworkCache: [String: NSImage] = [:]
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    
    
    private static func cacheSignature(for profile: UserProfile, image: NSImage?) -> String {
        if let data = profile.avatarData, !data.isEmpty {
            let head = data.prefix(8).map { String(format: "%02x", $0) }.joined()
            let tail = data.suffix(8).map { String(format: "%02x", $0) }.joined()
            return "\(profile.id)|\(data.count)|\(head)|\(tail)|\(profile.avatarColorHex)"
        }
        let imgPtr = image.map { String(UInt(bitPattern: ObjectIdentifier($0))) } ?? "nil"
        return "\(profile.id)|\(imgPtr)|\(profile.avatarColorHex)"
    }
    
    
    /// Builds a cached Apple Music–style vibrance-boosted, pre-blurred ambient mesh directly from
    /// the user's real avatar artwork so the hero card inherits its organic spatial color layout.
    static func blurredAmbientArtwork(for profile: UserProfile, image: NSImage?) -> NSImage? {
        guard let image else { return nil }
        let key = Self.cacheSignature(for: profile, image: image)
        if let cached = self.blurredArtworkCache[key] {
            return cached
        }
        guard let smallBitmap = Self.downsample(image, side: 72, innerCropFraction: 0.14),
              let cg = smallBitmap.cgImage
        else { return nil }
        
        let input = CIImage(cgImage: cg)
        var current = input
        
        if let colorFilter = CIFilter(name: "CIColorControls") {
            colorFilter.setValue(current, forKey: kCIInputImageKey)
            colorFilter.setValue(1.52, forKey: kCIInputSaturationKey)
            colorFilter.setValue(1.08, forKey: kCIInputContrastKey)
            colorFilter.setValue(0.02, forKey: kCIInputBrightnessKey)
            if let adjusted = colorFilter.outputImage {
                current = adjusted
            }
        }
        
        if let blurFilter = CIFilter(name: "CIGaussianBlur") {
            blurFilter.setValue(current.clampedToExtent(), forKey: kCIInputImageKey)
            blurFilter.setValue(15.0, forKey: kCIInputRadiusKey)
            if let blurred = blurFilter.outputImage?.cropped(to: input.extent) {
                current = blurred
            }
        }
        
        guard let outCG = self.ciContext.createCGImage(current, from: input.extent) else { return nil }
        let rendered = NSImage(cgImage: outCG, size: NSSize(width: 72, height: 72))
        if self.blurredArtworkCache.count > 16 {
            self.blurredArtworkCache.removeAll()
        }
        self.blurredArtworkCache[key] = rendered
        return rendered
    }
    
    
    private static func downsample(_ image: NSImage, side: Int, innerCropFraction: CGFloat = 0) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        let target = NSSize(width: side, height: side)
        rep.size = target
        let srcSize = image.size
        let srcRect: NSRect
        if innerCropFraction > 0, srcSize.width > 4, srcSize.height > 4 {
            let insetX = srcSize.width * innerCropFraction
            let insetY = srcSize.height * innerCropFraction
            srcRect = NSRect(
                x: insetX,
                y: insetY,
                width: max(1, srcSize.width - insetX * 2),
                height: max(1, srcSize.height - insetY * 2)
            )
        } else {
            srcRect = .zero
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .medium
        image.draw(in: NSRect(origin: .zero, size: target), from: srcRect, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
    
    
    static func extractPalette(for profile: UserProfile, image: NSImage?) -> Palette {
        
        let key = Self.cacheSignature(for: profile, image: image)
        if let cached = self.cache[key] {
            return cached
        }
        
        let fallbackBase = NSColor(Color(hexString: profile.avatarColorHex)).usingColorSpace(.sRGB) ?? .systemBlue
        let fallback = Palette(
            primary: self.softAtmosphericColor(from: fallbackBase, hueOffset: 0, saturationScale: 0.9),
            secondary: self.softAtmosphericColor(from: fallbackBase, hueOffset: 0.072, saturationScale: 0.85),
            tertiary: self.softAtmosphericColor(from: fallbackBase, hueOffset: 0.161, saturationScale: 0.80),
            accent: self.vividAccentColor(from: fallbackBase)
        )
        
        guard let image,
              let bitmap = Self.downsample(image, side: 32)
        else {
            self.cache[key] = fallback
            return fallback
        }
        
        struct Bucket {
            var rSum: Double = 0
            var gSum: Double = 0
            var bSum: Double = 0
            var weightSum: Double = 0
        }
        
        // 24 finer hue buckets (15° each); strictly skip achromatic white/gray/black pixels so
        // neutral backgrounds (which have hue == 0) never pollute the Red bucket!
        let bucketCount = 24
        var chromaticBuckets = Array(repeating: Bucket(), count: bucketCount)
        var fallbackBucket = Bucket()
        let center = 15.5
        let twoSigmaSq = 2.0 * 11.5 * 11.5
        
        for y in 0..<32 {
            for x in 0..<32 {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.alphaComponent < 0.35 { continue }
                
                var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
                color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
                
                let dx = Double(x) - center
                let dy = Double(y) - center
                let gaussian = 0.45 + 0.55 * exp(-(dx * dx + dy * dy) / twoSigmaSq)
                
                fallbackBucket.rSum += Double(color.redComponent) * gaussian
                fallbackBucket.gSum += Double(color.greenComponent) * gaussian
                fallbackBucket.bSum += Double(color.blueComponent) * gaussian
                fallbackBucket.weightSum += gaussian
                
                // Ignore near-white, near-black, and neutral gray pixels from hue voting
                guard sat >= 0.14, bri >= 0.12, !(bri > 0.94 && sat < 0.20) else { continue }
                
                // Favor rich mid-to-bright chromatic accents (Apple Music artwork style)
                let midLumaBoost = 1.0 - abs(Double(bri) - 0.58) * 0.65
                let chromaWeight = pow(Double(sat), 1.65) * max(0.35, midLumaBoost) * gaussian
                let idx = min(bucketCount - 1, max(0, Int(hue * CGFloat(bucketCount))))
                
                chromaticBuckets[idx].rSum += Double(color.redComponent) * chromaWeight
                chromaticBuckets[idx].gSum += Double(color.greenComponent) * chromaWeight
                chromaticBuckets[idx].bSum += Double(color.blueComponent) * chromaWeight
                chromaticBuckets[idx].weightSum += chromaWeight
            }
        }
        
        let ranked = chromaticBuckets.enumerated()
            .filter { $0.element.weightSum > 0.01 }
            .sorted { $0.element.weightSum > $1.element.weightSum }
        
        let primaryNS: NSColor
        if let top = ranked.first {
            // Merge immediate neighbor buckets (+/- 15°) for cleaner hue centroid
            let prevIdx = (top.offset - 1 + bucketCount) % bucketCount
            let nextIdx = (top.offset + 1) % bucketCount
            let combinedWeight = top.element.weightSum
                + chromaticBuckets[prevIdx].weightSum * 0.45
                + chromaticBuckets[nextIdx].weightSum * 0.45
            let r = (top.element.rSum + chromaticBuckets[prevIdx].rSum * 0.45 + chromaticBuckets[nextIdx].rSum * 0.45) / combinedWeight
            let g = (top.element.gSum + chromaticBuckets[prevIdx].gSum * 0.45 + chromaticBuckets[nextIdx].gSum * 0.45) / combinedWeight
            let b = (top.element.bSum + chromaticBuckets[prevIdx].bSum * 0.45 + chromaticBuckets[nextIdx].bSum * 0.45) / combinedWeight
            primaryNS = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        } else if fallbackBucket.weightSum > 0 {
            // Monochrome / near-black / near-white avatar: preserve cool slate harmony instead of inventing red
            let r = fallbackBucket.rSum / fallbackBucket.weightSum
            let g = fallbackBucket.gSum / fallbackBucket.weightSum
            let b = fallbackBucket.bSum / fallbackBucket.weightSum
            let avg = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
            avg.getHue(&h, saturation: &s, brightness: &br, alpha: &a)
            primaryNS = (s < 0.08)
                ? NSColor(hue: 0.60, saturation: 0.26, brightness: max(0.62, br), alpha: 1)
                : avg
        } else {
            self.cache[key] = fallback
            return fallback
        }
        
        let primary = Self.softAtmosphericColor(from: primaryNS, hueOffset: 0, saturationScale: 0.96)
        let accent = Self.vividAccentColor(from: primaryNS)
        
        let topOffset = ranked.first?.offset ?? 0
        let second = ranked.first { candidate in
            let dist = min(abs(candidate.offset - topOffset), bucketCount - abs(candidate.offset - topOffset))
            return dist >= 3
        }
        let secondaryNS: NSColor
        let secondary: Color
        if let second {
            secondaryNS = NSColor(
                srgbRed: second.element.rSum / second.element.weightSum,
                green: second.element.gSum / second.element.weightSum,
                blue: second.element.bSum / second.element.weightSum,
                alpha: 1
            )
            secondary = Self.softAtmosphericColor(from: secondaryNS, hueOffset: 0, saturationScale: 0.90)
        } else {
            secondaryNS = primaryNS
            secondary = Self.softAtmosphericColor(from: primaryNS, hueOffset: 0.072, saturationScale: 0.85)
        }
        
        let tertiary = Self.softAtmosphericColor(from: secondaryNS, hueOffset: 0.095, saturationScale: 0.82)
        
        let palette = Palette(primary: primary, secondary: secondary, tertiary: tertiary, accent: accent)
        self.cache[key] = palette
        return palette
    }
    
    
    /// Faithful vibrant accent derived directly from the avatar's winning chromatic cluster.
    private static func vividAccentColor(from color: NSColor) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let srgb = color.usingColorSpace(.sRGB) ?? color
        srgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let resolvedSat = min(0.82, max(0.38, s * 1.05))
        let resolvedBri = min(0.88, max(0.56, b * 0.95 + 0.08))
        let hsb = NSColor(hue: h, saturation: resolvedSat, brightness: resolvedBri, alpha: 1.0)
            .usingColorSpace(.sRGB) ?? srgb
        return Color(nsColor: hsb)
    }
    
    
    /// Clamps extracted colors into silky atmospheric aurora tones (`S: 0.24...0.48`, `B: 0.62...0.84`)
    /// so neon avatars stay tasteful and dark avatars never turn muddy brown.
    private static func softAtmosphericColor(
        from color: NSColor,
        hueOffset: CGFloat,
        saturationScale: CGFloat
    ) -> Color {
        
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let srgb = color.usingColorSpace(.sRGB) ?? color
        srgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        
        let resolvedHue = (h + hueOffset).truncatingRemainder(dividingBy: 1.0)
        let resolvedSat = min(0.48, max(0.24, s * saturationScale))
        let resolvedBri = min(0.84, max(0.62, b * 0.90 + 0.14))
        
        let hsbColor = NSColor(hue: resolvedHue < 0 ? resolvedHue + 1 : resolvedHue,
                               saturation: resolvedSat,
                               brightness: resolvedBri,
                               alpha: 1.0).usingColorSpace(.sRGB) ?? srgb
        return Color(nsColor: hsbColor)
    }
}



// MARK: - Dedicated Toolbar Capsule Todo Region (Left of Avatar)

/// Sorts active todos in reverse chronological order of deadline (latest DDL first, timeless last), and formats time badges.
nonisolated enum ToolbarCapsuleTodoHelper {
    
    static func prioritizedTodos(_ todos: [UserReminder]) -> [UserReminder] {
        todos.sorted { lhs, rhs in
            switch (lhs.hasDeadline, rhs.hasDeadline) {
                case (true, false):
                    return true
                case (false, true):
                    return false
                case (true, true):
                    if lhs.dueDate != rhs.dueDate {
                        return lhs.dueDate > rhs.dueDate
                    }
                    return lhs.createdAt > rhs.createdAt
                case (false, false):
                    return lhs.createdAt > rhs.createdAt
            }
        }
    }
    
    
    /// Always produces a readable time badge: live countdown for deadline items, or creation `HH:mm` for timeless items.
    static func timeBadgeText(for item: UserReminder, now: Date) -> String {
        if item.hasDeadline {
            return PinnedTodoUrgency.compactBadgeText(item.dueDate.timeIntervalSince(now))
        }
        return item.createdAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
    
    
    /// Formats an explicit DDL timestamp (`HH:mm` today or `MM/dd HH:mm` on other days) for display alongside countdowns.
    static func deadlineClockText(for item: UserReminder, now: Date) -> String? {
        guard item.hasDeadline else { return nil }
        let cal = Calendar.current
        if cal.isDate(item.dueDate, inSameDayAs: now) {
            return item.dueDate.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        return item.dueDate.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
    
    
    static func urgencyLevel(for item: UserReminder, now: Date) -> Int {
        guard item.hasDeadline else { return 0 }
        let rem = item.dueDate.timeIntervalSince(now)
        if rem <= 0 { return 4 }
        if rem <= 600 { return 3 }
        if rem <= 1800 { return 2 }
        return 1
    }
}


/// Dedicated toolbar control placed directly to the left of the user avatar.
/// Displays the soonest-expiring capsule todo with its time badge at all times; clicking expands the full list.
@MainActor final class ToolbarCapsuleTodoButtonView: NSView {
    
    private final class TodoDropdownPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    
    private let hostingView: NSHostingView<ToolbarCapsuleTodoTriggerView>
    private var panel: TodoDropdownPanel?
    private var panelHosting: NSHostingController<ClippedPopoverHostView<ToolbarCapsuleTodoDropdownView>>?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var keyMonitor: Any?
    private var windowCloseObserver: (any NSObjectProtocol)?
    private var widthConstraint: NSLayoutConstraint?
    
    var hasAllocatedDropdownPanel: Bool { self.panel != nil }
    
    var hasActiveMonitors: Bool {
        self.localMouseMonitor != nil
            || self.globalMouseMonitor != nil
            || self.keyMonitor != nil
            || self.windowCloseObserver != nil
    }
    
    
    override init(frame frameRect: NSRect) {
        let placeholder = ToolbarCapsuleTodoTriggerView(onToggle: {}, onWidthChange: { _ in })
        self.hostingView = NSHostingView(rootView: placeholder)
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: 28))
        
        self.hostingView.rootView = ToolbarCapsuleTodoTriggerView(
            onToggle: { [weak self] in self?.toggleDropdown() },
            onWidthChange: { [weak self] width in self?.updateContainerWidth(width) }
        )
        
        self.translatesAutoresizingMaskIntoConstraints = false
        self.hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.hostingView)
        
        let wc = self.widthAnchor.constraint(equalToConstant: 120)
        self.widthConstraint = wc
        NSLayoutConstraint.activate([
            wc,
            self.heightAnchor.constraint(equalToConstant: 28),
            self.hostingView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            self.hostingView.trailingAnchor.constraint(equalTo: self.trailingAnchor),
            self.hostingView.topAnchor.constraint(equalTo: self.topAnchor),
            self.hostingView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
        ])
    }
    
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    isolated deinit {
        self.closeDropdown()
    }
    
    
    override var intrinsicContentSize: NSSize {
        NSSize(width: self.widthConstraint?.constant ?? 120, height: 28)
    }
    
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.window == nil {
            self.closeDropdown()
        }
    }
    
    
    func presentDropdownForLifecycleTest() {
        self.showDropdown()
    }
    
    
    func closeDropdownForLifecycleTest() {
        self.closeDropdown()
    }
    
    
    private func updateContainerWidth(_ width: CGFloat) {
        let clamped = max(64, min(236, ceil(width)))
        guard abs((self.widthConstraint?.constant ?? 0) - clamped) > 0.5 else { return }
        self.widthConstraint?.constant = clamped
        self.invalidateIntrinsicContentSize()
    }
    
    
    private func toggleDropdown() {
        if let panel = self.panel, panel.isVisible {
            self.closeDropdown()
            return
        }
        self.showDropdown()
    }
    
    
    private func showDropdown() {
        guard let hostWindow = self.window else { return }
        self.closeDropdown()
        
        let rootView = ToolbarCapsuleTodoDropdownView(closeDropdown: { [weak self] in
            self?.closeDropdown()
        })
        
        let cornerRadius: CGFloat = 14
        let vfx = NSVisualEffectView()
        vfx.material = .popover
        vfx.blendingMode = .behindWindow
        vfx.state = .active
        vfx.maskImage = UserAvatarToolbarButtonView.makeRoundedMaskImage(cornerRadius: cornerRadius)
        vfx.wantsLayer = true
        vfx.layer?.cornerRadius = cornerRadius
        vfx.layer?.masksToBounds = true
        vfx.layer?.backgroundColor = NSColor.clear.cgColor
        vfx.layer?.borderWidth = 0.5
        vfx.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.18).cgColor
        
        let contentView = ClippedPopoverHostView(
            content: rootView,
            cornerRadius: cornerRadius,
            onHeightChange: { [weak self] newHeight in
                self?.repositionDropdown(preferredHeight: newHeight)
            }
        )
        let hosting = NSHostingController(rootView: contentView)
        hosting.sizingOptions = []
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.view.layer?.cornerRadius = cornerRadius
        hosting.view.layer?.masksToBounds = true
        vfx.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: vfx.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: vfx.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: vfx.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: vfx.bottomAnchor),
        ])
        let fitted = hosting.sizeThatFits(in: CGSize(width: 324, height: 480))
        let size = NSSize(width: 324, height: min(480, max(168, ceil(fitted.height))))
        let btnInWindow = self.convert(self.bounds, to: nil)
        let btnScreen = hostWindow.convertToScreen(btnInWindow)
        let screenFrame = (hostWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = UserAvatarToolbarButtonView.anchoredPanelFrame(
            buttonScreenRect: btnScreen,
            panelSize: size,
            visibleScreenFrame: screenFrame
        )
        
        let panel = TodoDropdownPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.appearance = hostWindow.effectiveAppearance
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = vfx
        panel.invalidateShadow()
        panel.alphaValue = 0
        
        hostWindow.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().alphaValue = 1.0
        }
        
        self.panel = panel
        self.panelHosting = hosting
        self.installMonitors(hostWindow: hostWindow, panel: panel)
    }
    
    
    private func repositionDropdown(preferredHeight: CGFloat) {
        guard let panel = self.panel, let hostWindow = self.window, preferredHeight > 80 else { return }
        let clampedH = min(480, max(148, preferredHeight))
        guard abs(panel.frame.height - clampedH) > 1.5 else { return }
        let btnInWindow = self.convert(self.bounds, to: nil)
        let btnScreen = hostWindow.convertToScreen(btnInWindow)
        let screenFrame = (hostWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let updated = UserAvatarToolbarButtonView.anchoredPanelFrame(
            buttonScreenRect: btnScreen,
            panelSize: NSSize(width: 324, height: clampedH),
            visibleScreenFrame: screenFrame
        )
        panel.setFrame(updated, display: true)
        panel.invalidateShadow()
    }
    
    
    private func installMonitors(hostWindow: NSWindow, panel: TodoDropdownPanel) {
        self.localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return event }
            if event.window === panel { return event }
            if event.window === self.window {
                let locInSelf = self.convert(event.locationInWindow, from: nil)
                if self.bounds.contains(locInSelf) { return event }
            }
            self.closeDropdown()
            return event
        }
        self.globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closeDropdown() }
        }
        self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible, event.keyCode == 53 else { return event }
            if let fieldEditor = panel.firstResponder as? NSTextView, fieldEditor.isFieldEditor {
                return event
            }
            self.closeDropdown()
            return nil
        }
        self.windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: hostWindow,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.closeDropdown() }
        }
    }
    
    
    private func closeDropdown() {
        if let m = self.localMouseMonitor { NSEvent.removeMonitor(m); self.localMouseMonitor = nil }
        if let m = self.globalMouseMonitor { NSEvent.removeMonitor(m); self.globalMouseMonitor = nil }
        if let m = self.keyMonitor { NSEvent.removeMonitor(m); self.keyMonitor = nil }
        if let o = self.windowCloseObserver { NotificationCenter.default.removeObserver(o); self.windowCloseObserver = nil }
        
        if let panel = self.panel {
            panel.contentView?.layer?.removeAllAnimations()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                panel.animator().alphaValue = 0
            }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.contentViewController = nil
            panel.contentView = nil
            panel.close()
            self.panel = nil
        }
        self.panelHosting = nil
    }
}


private struct ToolbarCapsuleTodoTriggerView: View {
    
    let onToggle: () -> Void
    let onWidthChange: (CGFloat) -> Void
    
    @State private var analytics = AnalyticsManager.shared
    @State private var studioPalette = StudioPaletteManager.shared
    @State private var activityGate = AppActivityRenderGate.shared
    @State private var isWindowVisible = true
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    
    
    var body: some View {
        let prioritized = ToolbarCapsuleTodoHelper.prioritizedTodos(self.analytics.pinnedTodos)
        let adaptiveInterval = IdleRenderPolicy.todoRefreshInterval(for: prioritized, now: Date())
        let isPaused = !self.activityGate.isAppActive || !self.isWindowVisible || adaptiveInterval == nil
        let interval = adaptiveInterval ?? 300.0
        
        TimelineView(GatedPeriodicTimelineSchedule(from: .now, by: interval, paused: isPaused)) { context in
            let now = context.date
            let tokens = self.studioPalette.tokens(isDark: self.colorScheme == .dark)
            
            Button(action: self.onToggle) {
                if let top = prioritized.first {
                    let urgency = ToolbarCapsuleTodoHelper.urgencyLevel(for: top, now: now)
                    let badgeColor = self.urgencyColor(urgency, fallback: tokens.accentText)
                    let timeText = ToolbarCapsuleTodoHelper.timeBadgeText(for: top, now: now)
                    let progress = Self.countdownProgress(for: top, now: now)
                    let extraCount = prioritized.count - 1
                    
                    HStack(spacing: 6) {
                        // Meter Remaining–inspired mini circular countdown ring
                        ZStack {
                            Circle()
                                .stroke(badgeColor.opacity(0.24), lineWidth: 1.8)
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(badgeColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 12, height: 12)
                        
                        Text(top.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 108, alignment: .leading)
                        
                        Text(timeText)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(badgeColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(badgeColor.opacity(self.colorScheme == .dark ? 0.18 : 0.11), in: Capsule())
                        
                        if extraCount > 0 {
                            Text("+\(extraCount)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(
                        Capsule()
                            .fill(self.pillFill(isHovered: self.isHovered))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                urgency >= 3 ? badgeColor.opacity(0.45) : Color.clear,
                                lineWidth: 0.75
                            )
                    )
                    .fixedSize()
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "checklist")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(AppLanguage.text("待办", en: "Todo"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(
                        Capsule()
                            .fill(self.pillFill(isHovered: self.isHovered))
                    )
                    .fixedSize()
                }
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hovering in
                self.isHovered = hovering
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                self.onWidthChange(w)
            }
        }
        .frame(height: 28)
        .observeWindowRenderActivity(self.$isWindowVisible)
    }
    
    
    private func pillFill(isHovered: Bool) -> Color {
        guard isHovered else { return .clear }
        return self.colorScheme == .dark ? Color.white.opacity(0.10) : Color.primary.opacity(0.06)
    }
    
    private func urgencyColor(_ level: Int, fallback: Color) -> Color {
        switch level {
            case 4: Color(red: 0.90, green: 0.28, blue: 0.28)
            case 3: Color(red: 0.92, green: 0.48, blue: 0.18)
            case 2: Color(red: 0.88, green: 0.62, blue: 0.16)
            default: fallback
        }
    }
    
    
    static func countdownProgress(for item: UserReminder, now: Date) -> CGFloat {
        guard item.hasDeadline else { return 0.72 }
        let total = max(60.0, item.dueDate.timeIntervalSince(item.createdAt))
        let remaining = item.dueDate.timeIntervalSince(now)
        if remaining <= 0 { return 1.0 }
        let ratio = min(1.0, max(0.08, remaining / total))
        return CGFloat(ratio)
    }
}


private struct ToolbarCapsuleTodoDropdownView: View {
    
    var closeDropdown: () -> Void
    
    @Environment(\.colorScheme) private var colorScheme
    @State private var analytics = AnalyticsManager.shared
    @State private var studioPalette = StudioPaletteManager.shared
    @State private var isCreating = false
    @State private var todoTitle = ""
    @State private var todoDDL: QuickTodoDDL = .hour1
    @State private var hoveredID: String?
    @State private var completingIDs: Set<String> = []
    @State private var activityGate = AppActivityRenderGate.shared
    @State private var isWindowVisible = true
    @FocusState private var isFieldFocused: Bool
    
    
    private var cardSurface: Color {
        self.colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.03)
    }
    
    private var subtleFill: Color {
        self.colorScheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.055)
    }
    
    private var hairline: Color {
        self.colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)
    }
    
    
    var body: some View {
        let prioritized = ToolbarCapsuleTodoHelper.prioritizedTodos(self.analytics.pinnedTodos)
        let tokens = self.studioPalette.tokens(isDark: self.colorScheme == .dark)
        
        VStack(alignment: .leading, spacing: 10) {
            self.dropdownHeader(prioritizedCount: prioritized.count, tokens: tokens)
            
            if self.isCreating || prioritized.isEmpty {
                self.quickComposerCard(tokens: tokens)
            }
            
            if !prioritized.isEmpty {
                self.liveCountdownListLeaf(prioritized: prioritized, tokens: tokens)
            }
        }
        .padding(12)
        .frame(width: 334)
        .fixedSize(horizontal: false, vertical: true)
        .observeWindowRenderActivity(self.$isWindowVisible)
    }
    
    
    private func dropdownHeader(prioritizedCount: Int, tokens: StudioColorTokens) -> some View {
        HStack(spacing: 8) {
            Text(AppLanguage.text("待办", en: "Todos"))
                .font(.system(size: 13.5, weight: .semibold))
            
            if prioritizedCount > 0 {
                Text(String(format: "%02d", prioritizedCount))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(self.subtleFill, in: Capsule())
            }
            
            Spacer()
            
            Button {
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.18)) {
                    self.isCreating.toggle()
                    if self.isCreating {
                        DispatchQueue.main.async { self.isFieldFocused = true }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: self.isCreating ? "xmark" : "plus")
                        .font(.system(size: 10, weight: .semibold))
                    Text(self.isCreating ? AppLanguage.text("收起", en: "Close") : AppLanguage.text("新建", en: "New"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(self.isCreating ? Color.secondary : tokens.accentText)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(
                    self.isCreating ? self.subtleFill : tokens.positivePillBg,
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
    }
    
    
    private func quickComposerCard(tokens: StudioColorTokens) -> some View {
        VStack(spacing: 8) {
            TextField(AppLanguage.text("输入待办，回车添加", en: "New todo, press Return"), text: self.$todoTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused(self.$isFieldFocused)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(self.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onSubmit { self.submitTodo() }
            
            HStack(spacing: 4) {
                ForEach(QuickTodoDDL.allCases) { option in
                    let selected = (self.todoDDL == option)
                    Button {
                        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.14)) {
                            self.todoDDL = option
                        }
                    } label: {
                        Text(option.rawValue)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? tokens.onAccentInk : .secondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(
                                Capsule().fill(selected ? tokens.accent : self.subtleFill)
                            )
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
            }
            
            HStack(spacing: 8) {
                Spacer()
                Button {
                    self.submitTodo()
                } label: {
                    Text(AppLanguage.text("添加待办", en: "Add Todo"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(tokens.onAccentInk)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(tokens.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
        .padding(10)
        .background(self.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(self.hairline, lineWidth: 0.75))
    }
    
    
    private func liveCountdownListLeaf(prioritized: [UserReminder], tokens: StudioColorTokens) -> some View {
        let adaptiveInterval = IdleRenderPolicy.todoRefreshInterval(for: prioritized, now: Date())
        let isPaused = !self.activityGate.isAppActive || !self.isWindowVisible || adaptiveInterval == nil
        let interval = adaptiveInterval ?? 300.0
        
        return TimelineView(GatedPeriodicTimelineSchedule(from: .now, by: interval, paused: isPaused)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 10) {
                if let focusItem = prioritized.first {
                    self.liveActivityHeroTodoCard(item: focusItem, now: now, tokens: tokens)
                }
                if prioritized.count > 1 {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(Array(prioritized.dropFirst())) { item in
                                self.todoRow(item: item, now: now, tokens: tokens)
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func liveActivityHeroTodoCard(item: UserReminder, now: Date, tokens: StudioColorTokens) -> some View {
        let isCompleting = self.completingIDs.contains(item.id)
        let urgency = ToolbarCapsuleTodoHelper.urgencyLevel(for: item, now: now)
        let accentColor: Color = switch urgency {
            case 4: Color(red: 0.92, green: 0.30, blue: 0.30)
            case 3: Color(red: 0.94, green: 0.50, blue: 0.20)
            case 2: Color(red: 0.90, green: 0.64, blue: 0.18)
            default: tokens.accent
        }
        let statusLabel: String = switch urgency {
            case 4: AppLanguage.text("已超时", en: "Overdue")
            case 3: AppLanguage.text("即将到期", en: "Due Soon")
            case 2: AppLanguage.text("进行中", en: "Active")
            default: item.hasDeadline ? AppLanguage.text("待处理", en: "Upcoming") : AppLanguage.text("随时可做", en: "Anytime")
        }
        let timeText = ToolbarCapsuleTodoHelper.timeBadgeText(for: item, now: now)
        let elapsedRatio: CGFloat = {
            guard item.hasDeadline else { return 0.36 }
            let total = max(60.0, item.dueDate.timeIntervalSince(item.createdAt))
            let elapsed = now.timeIntervalSince(item.createdAt)
            return CGFloat(min(1.0, max(0.08, elapsed / total)))
        }()
        let ringRemaining = ToolbarCapsuleTodoTriggerView.countdownProgress(for: item, now: now)
        
        VStack(alignment: .leading, spacing: 10) {
            // Top telemetry bar: status + bold tabular ETA / countdown
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 6, height: 6)
                    Text(statusLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                }
                
                Spacer()
                
                Text(timeText)
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(urgency >= 3 ? accentColor : .primary)
                
                if let ddlClock = ToolbarCapsuleTodoHelper.deadlineClockText(for: item, now: now) {
                    Text(ddlClock)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
            }
            
            self.heroTodoProgressTrack(accentColor: accentColor, elapsedRatio: elapsedRatio)
            self.heroTodoActionRow(item: item, accentColor: accentColor, ringRemaining: ringRemaining, isCompleting: isCompleting)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accentColor.opacity(self.colorScheme == .dark ? 0.14 : 0.08),
                            self.cardSurface,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(accentColor.opacity(self.colorScheme == .dark ? 0.28 : 0.20), lineWidth: 0.8)
        )
    }
    
    
    private func heroTodoProgressTrack(accentColor: Color, elapsedRatio: CGFloat) -> some View {
        GeometryReader { geo in
            let trackW = max(40, geo.size.width)
            let fillW = max(14, trackW * elapsedRatio)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(accentColor.opacity(self.colorScheme == .dark ? 0.20 : 0.14))
                
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.65), accentColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillW)
                
                Circle()
                    .fill(.white)
                    .frame(width: 8, height: 8)
                    .shadow(color: accentColor.opacity(0.55), radius: 3)
                    .offset(x: max(2, min(trackW - 10, fillW - 9)))
            }
        }
        .frame(height: 10)
    }
    
    
    private func heroTodoActionRow(item: UserReminder, accentColor: Color, ringRemaining: CGFloat, isCompleting: Bool) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(accentColor.opacity(0.22), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: ringRemaining)
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
            
            Text(item.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isCompleting ? .secondary : .primary)
                .strikethrough(isCompleting)
                .lineLimit(1)
                .truncationMode(.tail)
            
            Spacer(minLength: 4)
            
            Button {
                self.completeItem(item)
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isCompleting ? .white : accentColor)
                    .frame(width: 26, height: 24)
                    .background(
                        Capsule().fill(isCompleting ? Color(red: 0.20, green: 0.72, blue: 0.45) : accentColor.opacity(0.18))
                    )
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(AppLanguage.text("标记完成", en: "Complete"))
            
            if !isCompleting {
                Button {
                    self.analytics.snoozeReminder(id: item.id, by: 15 * 60)
                } label: {
                    Text("+15m")
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6.5)
                        .frame(height: 24)
                        .background(self.subtleFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(AppLanguage.text("延后 15 分钟", en: "Snooze 15m"))
                
                Button {
                    self.analytics.unpinReminder(id: item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(self.subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(AppLanguage.text("移除", en: "Remove"))
            }
        }
    }
    
    
    @ViewBuilder
    private func todoRow(item: UserReminder, now: Date, tokens: StudioColorTokens) -> some View {
        let isHovered = (self.hoveredID == item.id)
        let isCompleting = self.completingIDs.contains(item.id)
        let urgency = ToolbarCapsuleTodoHelper.urgencyLevel(for: item, now: now)
        let badgeColor: Color = switch urgency {
            case 4: Color(red: 0.90, green: 0.28, blue: 0.28)
            case 3: Color(red: 0.92, green: 0.48, blue: 0.18)
            case 2: Color(red: 0.88, green: 0.62, blue: 0.16)
            default: tokens.accentText
        }
        let timeText = ToolbarCapsuleTodoHelper.timeBadgeText(for: item, now: now)
        let progress = ToolbarCapsuleTodoTriggerView.countdownProgress(for: item, now: now)
        
        HStack(spacing: 8) {
            Button {
                self.completeItem(item)
            } label: {
                ZStack {
                    if isCompleting {
                        Circle()
                            .fill(Color(red: 0.20, green: 0.72, blue: 0.45))
                            .frame(width: 18, height: 18)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .stroke(badgeColor.opacity(0.24), lineWidth: 1.8)
                            .frame(width: 16, height: 16)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(badgeColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 16, height: 16)
                    }
                }
                .frame(width: 22, height: 22)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(AppLanguage.text("标记完成", en: "Complete"))
            
            Text(item.title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isCompleting ? .secondary : .primary)
                .strikethrough(isCompleting)
                .lineLimit(1)
                .truncationMode(.tail)
            
            Spacer(minLength: 4)
            
            // Always show tabular DDL clock + countdown pill
            if let ddlClock = ToolbarCapsuleTodoHelper.deadlineClockText(for: item, now: now) {
                Text(ddlClock)
                    .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            
            Text(timeText)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(badgeColor.opacity(self.colorScheme == .dark ? 0.18 : 0.11), in: Capsule())
                .fixedSize()
            
            if !isCompleting {
                Button {
                    self.analytics.snoozeReminder(id: item.id, by: 15 * 60)
                } label: {
                    Text("+15m")
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5.5)
                        .frame(height: 22)
                        .background(self.subtleFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(AppLanguage.text("延后 15 分钟", en: "Snooze 15m"))
                
                Button {
                    self.analytics.unpinReminder(id: item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(self.subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(AppLanguage.text("移除", en: "Remove"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isHovered ? self.subtleFill : self.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(self.hairline, lineWidth: 0.65)
        )
        .onHover { hovering in
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.12)) {
                self.hoveredID = hovering ? item.id : (self.hoveredID == item.id ? nil : self.hoveredID)
            }
        }
    }
    
    
    private func submitTodo() {
        let trimmed = self.todoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let deadline = ToolbarTodoCapsuleModule.resolveQuickDeadline(self.todoDDL, from: Date())
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.22)) {
            self.analytics.addPinnedTodo(title: trimmed, deadline: deadline)
            self.todoTitle = ""
            self.todoDDL = .hour1
            self.isCreating = false
        }
    }
    
    
    private func completeItem(_ item: UserReminder) {
        guard !self.completingIDs.contains(item.id) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) {
            _ = self.completingIDs.insert(item.id)
        }
        let targetID = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            withAnimation(CotMotion.resolve(CotMotion.micro)) {
                self.analytics.toggleReminderCompleted(id: targetID)
                self.completingIDs.remove(targetID)
            }
        }
    }
}




// MARK: - Apple Music–Style Diffused Cover-Art Ambient Backdrop

struct SoftAvatarAuroraBackdrop: View {
    
    let palette: AvatarColorExtractor.Palette
    let blurredCoverImage: NSImage?
    let surface: Color
    let isDark: Bool
    var cornerRadius: CGFloat = 14
    var isMotionActive: Bool = false
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activityGate = AppActivityRenderGate.shared
    @State private var isWindowVisible = true
    
    
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: self.cornerRadius, style: .continuous)
        let shouldAnimate = self.isMotionActive
            && !self.reduceMotion
            && !AnimationConstants.isReducedMotionEnabled
            && self.activityGate.isAppActive
            && self.isWindowVisible
        
        shape
            .fill(self.surface)
            .overlay {
                GeometryReader { geo in
                    let side = max(geo.size.width, geo.size.height) * 1.48
                    
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !shouldAnimate)) { context in
                        let t = shouldAnimate ? context.date.timeIntervalSinceReferenceDate : 0.0
                        let angleA = Angle.degrees(t * 2.2)
                        let angleB = Angle.degrees(-t * 1.6 + 110)
                        let driftX = CGFloat(sin(t * 0.28) * 14)
                        let driftY = CGFloat(cos(t * 0.22) * 10)
                        
                        ZStack {
                            // Extracted dominant accent wash anchors the hero card to the avatar's true color
                            RadialGradient(
                                colors: [self.palette.accent.opacity(self.isDark ? 0.42 : 0.30), .clear],
                                center: UnitPoint(x: 0.30 + sin(t * 0.25) * 0.08, y: 0.26),
                                startRadius: 8,
                                endRadius: 215
                            )
                            RadialGradient(
                                colors: [self.palette.secondary.opacity(self.isDark ? 0.32 : 0.22), .clear],
                                center: UnitPoint(x: 0.76, y: 0.36 + cos(t * 0.22) * 0.08),
                                startRadius: 8,
                                endRadius: 205
                            )
                            
                            if let cover = self.blurredCoverImage {
                                // Authentic Apple Music cover-art ambient mesh strictly bounded to `geo.size`
                                Image(nsImage: cover)
                                    .resizable()
                                    .interpolation(.medium)
                                    .frame(width: side, height: side)
                                    .rotationEffect(angleA)
                                    .offset(x: driftX, y: driftY)
                                    .opacity(self.isDark ? 0.54 : 0.46)
                                
                                Image(nsImage: cover)
                                    .resizable()
                                    .interpolation(.medium)
                                    .frame(width: side * 1.10, height: side * 1.10)
                                    .rotationEffect(angleB)
                                    .offset(x: -driftX * 0.8, y: -driftY * 0.8)
                                    .blendMode(self.isDark ? .softLight : .overlay)
                                    .opacity(self.isDark ? 0.44 : 0.30)
                            } else {
                                RadialGradient(
                                    colors: [self.palette.tertiary.opacity(self.isDark ? 0.28 : 0.20), .clear],
                                    center: .bottom,
                                    startRadius: 8,
                                    endRadius: 190
                                )
                            }
                            
                            // Clean atmospheric scrim preserving extracted chroma while keeping nickname legible
                            LinearGradient(
                                stops: self.isDark
                                    ? [
                                        .init(color: Color.black.opacity(0.16), location: 0.0),
                                        .init(color: Color.black.opacity(0.24), location: 0.55),
                                        .init(color: Color.black.opacity(0.42), location: 1.0),
                                    ]
                                    : [
                                        .init(color: Color.white.opacity(0.26), location: 0.0),
                                        .init(color: Color.white.opacity(0.36), location: 0.55),
                                        .init(color: Color.white.opacity(0.56), location: 1.0),
                                    ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
            .clipShape(shape)
            .observeWindowRenderActivity(self.$isWindowVisible)
    }
}


// MARK: - Stratified Non-Overlapping Danmaku Stage (分层无遮挡环绕弹幕)

nonisolated enum AvatarDanmakuLaneScheduler {
    
    struct ScheduledItem: Identifiable, Sendable {
        var id: String { self.tag.id }
        let tag: UserPersonalityTag
        let index: Int
        let laneIndex: Int
        let x: CGFloat
        let y: CGFloat
        let scale: CGFloat
        let opacity: Double
    }
    
    static let stageWidth: CGFloat = 320
    static let stageHeight: CGFloat = 186
    static let pillEstimatedWidth: CGFloat = 116
    static let pillEstimatedHeight: CGFloat = 22
    static let cycleSpan: CGFloat = 480
    
    // 4 strictly disjoint horizontal bands:
    // Lane 0 (outer top): y ≈ -76  [-87, -65]
    // Lane 1 (inner top): y ≈ -48  [-59, -37] (clears central 68x68 avatar radius = 34pt)
    // Lane 2 (inner bot): y ≈ +48  [+37, +59]
    // Lane 3 (outer bot): y ≈ +76  [+65, +87]
    private static let laneBaseY: [CGFloat] = [-76, -48, 48, 76]
    private static let laneSpeeds: [Double] = [-24.0, 19.0, -21.0, 17.0]
    private static let laneInitialPhase: [Double] = [30, 150, 90, 210]
    
    static func schedule(
        tags: [UserPersonalityTag],
        elapsed: TimeInterval,
        shockExpand: CGFloat = 0
    ) -> [ScheduledItem] {
        let clampedTags = Array(tags.prefix(8))
        guard !clampedTags.isEmpty else { return [] }
        
        let halfSpan = Self.cycleSpan * 0.5
        return clampedTags.enumerated().map { idx, tag in
            let lane = idx % 4
            let slot = idx / 4
            let speed = Self.laneSpeeds[lane]
            let rawPos = Self.laneInitialPhase[lane]
                + Double(slot) * Double(halfSpan)
                + elapsed * speed
            var wrapped = rawPos.truncatingRemainder(dividingBy: Double(Self.cycleSpan))
            if wrapped < 0 { wrapped += Double(Self.cycleSpan) }
            let x = CGFloat(wrapped) - halfSpan
            
            let baseY = Self.laneBaseY[lane]
            let signY: CGFloat = baseY < 0 ? -1 : 1
            let arch: CGFloat = (lane == 1 || lane == 2)
                ? signY * 2.0 * CGFloat(exp(-Double((x / 52.0) * (x / 52.0))))
                : 0
            let shockOffset = signY * min(4.0, abs(shockExpand) * 0.22) * (shockExpand >= 0 ? 1 : -0.4)
            let y = baseY + arch + shockOffset
            
            let absX = abs(x)
            let edgeFade: Double = if absX <= 108 {
                1.0
            } else if absX >= 154 {
                0.0
            } else {
                Double(1.0 - (absX - 108) / 46.0)
            }
            let laneScale: CGFloat = (lane == 1 || lane == 2) ? 0.98 : 0.95
            
            return ScheduledItem(
                tag: tag,
                index: idx,
                laneIndex: lane,
                x: x,
                y: y,
                scale: laneScale,
                opacity: edgeFade
            )
        }
    }
}


private struct AvatarSurroundingDanmakuStage<AvatarContent: View>: View {
    
    let tags: [UserPersonalityTag]
    let selectedTagID: String?
    let accent: Color
    let secondaryAccent: Color
    let shockwaveTimestamp: Date
    let onTapTag: (UserPersonalityTag) -> Void
    @ViewBuilder let avatarContent: () -> AvatarContent
    
    @State private var hoveredTagID: String?
    @State private var tappedTagID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchorDate = Date()
    @State private var accumulatedTime: TimeInterval = 0
    @State private var isPaused = false
    @State private var isStageHovered = false
    @State private var isStageSettled = false
    @State private var stageSettleTask: Task<Void, Never>?
    @State private var activityGate = AppActivityRenderGate.shared
    @State private var isWindowVisible = true
    @Environment(\.colorScheme) private var colorScheme
    
    private let stageWidth: CGFloat = AvatarDanmakuLaneScheduler.stageWidth
    private let stageHeight: CGFloat = AvatarDanmakuLaneScheduler.stageHeight
    
    
    var body: some View {
        let uniqueTags = UserPersonalityAnalyzer.deduplicatedTags(self.tags, maxCount: 8)
        let isShockwaveActive = Date().timeIntervalSince(self.shockwaveTimestamp) < 0.9
        let shouldAnimate = !self.isPaused && IdleRenderPolicy.shouldAnimateAmbientStage(
            hasContent: !uniqueTags.isEmpty || isShockwaveActive,
            isInteracting: self.isStageHovered || isShockwaveActive,
            isSettled: self.isStageSettled,
            reduceMotion: self.reduceMotion || AnimationConstants.isReducedMotionEnabled,
            isAppActive: self.activityGate.isAppActive,
            isWindowVisible: self.isWindowVisible
        )
        let minInterval: TimeInterval? = isShockwaveActive ? nil : (1.0 / 30.0)
        
        TimelineView(.animation(minimumInterval: minInterval, paused: !shouldAnimate)) { context in
            let dt = (!shouldAnimate || self.isPaused)
                ? self.accumulatedTime
                : self.accumulatedTime + max(0, context.date.timeIntervalSince(self.anchorDate))
            let shockElapsed = max(0, context.date.timeIntervalSince(self.shockwaveTimestamp))
            let shockExpand: CGFloat = (shockElapsed < 0.85)
                ? CGFloat(sin(shockElapsed * 12.0) * exp(-3.6 * shockElapsed) * 18.0)
                : 0
            let shockRingProgress: CGFloat = (shockElapsed < 0.78) ? CGFloat(shockElapsed / 0.78) : -1
            
            let scheduled = AvatarDanmakuLaneScheduler.schedule(
                tags: uniqueTags,
                elapsed: dt,
                shockExpand: shockExpand
            )
            
            ZStack {
                // Layer 0: Subtle ambient starfield & sanctuary rings around the center avatar
                self.cosmicNebulaCanvas(elapsed: dt, shockExpand: shockExpand, shockRingProgress: shockRingProgress)
                    .zIndex(0)
                
                // Layer 1: Central User Avatar in unobstructed sanctuary
                self.avatarContent()
                    .zIndex(1)
                
                // Layer 2: Strictly non-overlapping stratified danmaku tracks
                ForEach(scheduled) { item in
                    self.nebulaTagView(item, elapsed: dt)
                        .zIndex(self.hoveredTagID == item.tag.id ? 4 : 2)
                }
            }
            .frame(width: self.stageWidth, height: self.stageHeight)
            .clipped()
        }
        .onAppear {
            self.anchorDate = Date()
            self.armStageSettleWindow(seconds: 3.5)
        }
        .onDisappear {
            self.stageSettleTask?.cancel()
            self.stageSettleTask = nil
        }
        .onHover { hovering in
            let now = Date()
            if hovering {
                self.stageSettleTask?.cancel()
                self.anchorDate = now
                self.isStageHovered = true
                self.isStageSettled = false
            } else {
                self.accumulatedTime += max(0, now.timeIntervalSince(self.anchorDate))
                self.anchorDate = now
                self.isStageHovered = false
                self.armStageSettleWindow(seconds: 1.5)
            }
        }
        .onChange(of: self.shockwaveTimestamp) { _, _ in
            self.anchorDate = Date()
            self.armStageSettleWindow(seconds: 3.5)
        }
        .observeWindowRenderActivity(self.$isWindowVisible)
        .onChange(of: self.hoveredTagID) { _, key in
            let shouldPause = (key != nil)
            guard shouldPause != self.isPaused else { return }
            let now = Date()
            if shouldPause {
                self.accumulatedTime += max(0, now.timeIntervalSince(self.anchorDate))
            } else {
                self.anchorDate = now
            }
            self.isPaused = shouldPause
        }
    }
    
    
    private func armStageSettleWindow(seconds: Double) {
        self.stageSettleTask?.cancel()
        self.isStageSettled = false
        self.stageSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if !self.isStageHovered {
                self.accumulatedTime += max(0, Date().timeIntervalSince(self.anchorDate))
                self.anchorDate = Date()
                self.isStageSettled = true
            }
        }
    }
    
    
    @ViewBuilder
    private func nebulaTagView(_ item: AvatarDanmakuLaneScheduler.ScheduledItem, elapsed: TimeInterval) -> some View {
        let tag = item.tag
        let isHovered = (self.hoveredTagID == tag.id)
        let isTapped = (self.tappedTagID == tag.id)
        let isSelected = (self.selectedTagID == tag.id)
        let toneColor = UserProfilePopoverView.toneColor(for: tag.tone)
        let isDark = (self.colorScheme == .dark)
        
        let hoverScale: CGFloat = isHovered ? 1.08 : (isTapped ? 0.94 : 1.0)
        let finalScale = item.scale * hoverScale
        let finalOpacity = (isHovered || isSelected) ? max(item.opacity, 0.96) : item.opacity
        let starPulse = 0.65 + 0.35 * sin(elapsed * 3.0 + Double(item.index) * 1.4)
        
        Button {
            self.handleTagTap(tag)
        } label: {
            HStack(spacing: 4.5) {
                Circle()
                    .fill(isSelected ? Color.white : toneColor)
                    .frame(width: 4.5, height: 4.5)
                    .shadow(color: toneColor.opacity(0.75 * starPulse), radius: 2.5)
                
                Text(tag.label)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(isDark ? 0.94 : 0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .frame(height: AvatarDanmakuLaneScheduler.pillEstimatedHeight)
            .background {
                if isSelected {
                    Capsule().fill(self.accent)
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            toneColor.opacity(isDark ? 0.22 : 0.13),
                                            self.secondaryAccent.opacity(isDark ? 0.10 : 0.05),
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: isHovered || isSelected
                                ? [Color.white.opacity(0.80), toneColor.opacity(0.70)]
                                : (isDark
                                    ? [Color.white.opacity(0.26), toneColor.opacity(0.20)]
                                    : [Color.white.opacity(0.92), toneColor.opacity(0.26)]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isHovered || isSelected ? 1.05 : 0.75
                    )
            )
            .shadow(
                color: toneColor.opacity(isHovered ? 0.30 : (isDark ? 0.18 : 0.08)),
                radius: isHovered ? 6 : 3,
                y: isHovered ? 2 : 1
            )
            .scaleEffect(finalScale)
            .opacity(finalOpacity)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .allowsHitTesting(item.opacity > 0.12)
        .offset(x: item.x, y: item.y)
        .onHover { inside in
            withAnimation(.spring(response: 0.24, dampingFraction: 0.68)) {
                if inside {
                    self.hoveredTagID = tag.id
                } else if self.hoveredTagID == tag.id {
                    self.hoveredTagID = nil
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func cosmicNebulaCanvas(
        elapsed: TimeInterval,
        shockExpand: CGFloat,
        shockRingProgress: CGFloat
    ) -> some View {
        let isDark = (self.colorScheme == .dark)
        let cosmicViolet = Color(red: 0.48, green: 0.36, blue: 0.92)
        let cosmicCyan = Color(red: 0.22, green: 0.76, blue: 0.96)
        
        Canvas(rendersAsynchronously: true) { context, size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            
            // 1. Soft radial aurora around center avatar
            for arm in 0..<2 {
                let armAngle = elapsed * (arm == 0 ? 0.14 : -0.11) + Double(arm) * 2.1
                let armCenter = CGPoint(
                    x: center.x + CGFloat(cos(armAngle)) * 22,
                    y: center.y + CGFloat(sin(armAngle)) * 10
                )
                let cloudRadius: CGFloat = arm == 0 ? 110 : 88
                let cloudColor = arm == 0 ? self.accent : cosmicViolet
                let cloudRect = CGRect(
                    x: armCenter.x - cloudRadius,
                    y: armCenter.y - cloudRadius * 0.58,
                    width: cloudRadius * 2,
                    height: cloudRadius * 1.16
                )
                context.fill(
                    Ellipse().path(in: cloudRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            cloudColor.opacity(isDark ? 0.18 : 0.10),
                            cosmicCyan.opacity(isDark ? 0.06 : 0.03),
                            .clear,
                        ]),
                        center: armCenter,
                        startRadius: 4,
                        endRadius: cloudRadius
                    )
                )
            }
            
            // 2. Subtle ambient starfield
            for i in 0..<26 {
                let seed = Double(i) * 1.61803398875
                let baseRadius = 46.0 + (seed.truncatingRemainder(dividingBy: 1.0)) * 102.0
                let theta = Double(i) * 2.39996 + elapsed * (0.04 + Double(i % 4) * 0.01) * (i.isMultiple(of: 2) ? 1.0 : -1.0)
                let sx = center.x + CGFloat(cos(theta) * baseRadius)
                let sy = center.y + CGFloat(sin(theta) * baseRadius * 0.54)
                let twinkle = 0.25 + 0.75 * (0.5 + 0.5 * sin(elapsed * (1.8 + Double(i % 4) * 0.6) + Double(i) * 1.7))
                let starR: CGFloat = (i % 7 == 0) ? 1.5 : 0.9
                let starColor: Color = i.isMultiple(of: 3) ? self.accent : (i.isMultiple(of: 2) ? cosmicCyan : cosmicViolet)
                let alpha = (isDark ? 0.55 : 0.36) * twinkle
                let dotRect = CGRect(x: sx - starR, y: sy - starR, width: starR * 2, height: starR * 2)
                context.fill(Circle().path(in: dotRect), with: .color(starColor.opacity(alpha)))
            }
            
            // 3. Quiet concentric sanctuary ring around avatar
            let sanctuaryR = 40 + shockExpand * 0.25
            let sanctuaryRect = CGRect(x: center.x - sanctuaryR, y: center.y - sanctuaryR, width: sanctuaryR * 2, height: sanctuaryR * 2)
            context.stroke(
                Circle().path(in: sanctuaryRect),
                with: .color(self.accent.opacity(isDark ? 0.22 : 0.16)),
                style: StrokeStyle(lineWidth: 0.8, dash: [3, 4])
            )
            
            // 4. Supernova shockwave ring on avatar tap
            if shockRingProgress >= 0, shockRingProgress <= 1 {
                let waveR = 36 + shockRingProgress * 110
                let waveAlpha = Double(1.0 - shockRingProgress) * (isDark ? 0.52 : 0.38)
                let waveRect = CGRect(x: center.x - waveR, y: center.y - waveR * 0.68, width: waveR * 2, height: waveR * 1.36)
                context.stroke(
                    Ellipse().path(in: waveRect),
                    with: .color(self.accent.opacity(waveAlpha)),
                    lineWidth: max(0.6, 2.0 * (1.0 - shockRingProgress))
                )
            }
        }
        .allowsHitTesting(false)
    }
    
    
    private func handleTagTap(_ tag: UserPersonalityTag) {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(.spring(response: 0.18, dampingFraction: 0.42)) {
            self.tappedTagID = tag.id
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.56)) {
                if self.tappedTagID == tag.id {
                    self.tappedTagID = nil
                }
            }
        }
        self.onTapTag(tag)
    }
}


struct MiniPopoverSparkMatrix: View, Equatable {
    
    let values: [Double]
    let accent: Color
    let emptyColor: Color
    
    
    var body: some View {
        
        Canvas(rendersAsynchronously: true) { context, size in
            let cols = max(1, self.values.count)
            let rows = 4
            let gap: CGFloat = 1.6
            let side = max(2.0, min((size.width - gap * CGFloat(cols - 1)) / CGFloat(cols), (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)))
            let peak = max(1.0, self.values.max() ?? 1.0)
            
            for col in 0..<cols {
                let val = self.values[col]
                let active = val > 0 ? max(1, Int((val / peak * Double(rows)).rounded(.up))) : 0
                for row in 0..<rows {
                    let yIdx = rows - 1 - row
                    let rect = CGRect(
                        x: CGFloat(col) * (side + gap),
                        y: CGFloat(yIdx) * (side + gap),
                        width: side,
                        height: side
                    )
                    let color = row < active ? self.accent.opacity(0.45 + 0.55 * Double(row + 1) / Double(rows)) : self.emptyColor
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.2, style: .continuous), with: .color(color))
                }
            }
        }
    }
}
