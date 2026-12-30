//
//  UserAvatarToolbarView.swift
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
import UniformTypeIdentifiers

extension Color {
    
    /// Creates a color from a `#RRGGBB` hex string, defaulting to accent blue on parse failure.
    init(hexString: String) {
        
        let raw = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        guard Scanner(string: raw).scanHexInt64(&value), raw.count == 6 else {
            self = .accentColor
            return
        }
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}


/// Reusable circular avatar view displaying either a cropped photo or a tinted monogram.
struct UserAvatarCircleView: View {
    
    let profile: UserProfile
    let size: CGFloat
    var customImage: NSImage?
    
    @State private var manager = UserProfileManager.shared
    
    
    var body: some View {
        let resolvedImage = self.customImage ?? self.manager.avatarImage(for: self.profile)
        let baseColor = Color(hexString: self.profile.avatarColorHex)
        
        ZStack {
            if let resolvedImage {
                Image(nsImage: resolvedImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [baseColor.opacity(0.92), baseColor.opacity(0.80)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(UserProfileManager.initials(for: self.profile.displayName))
                    .font(.system(size: max(10, self.size * 0.42), weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .frame(width: self.size, height: self.size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(.primary.opacity(0.10), lineWidth: 1)
        )
    }
}


private struct UserAvatarToolbarBadgeLabel: View {
    
    @State private var manager = UserProfileManager.shared
    @State private var isHovered = false
    
    
    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(
                    Color.primary.opacity(self.isHovered ? 0.22 : 0),
                    lineWidth: 0.75
                )
                .frame(width: 28, height: 28)
            
            UserAvatarCircleView(profile: self.manager.activeProfile, size: 24)
        }
        .cotAnimation(CotMotion.micro, value: self.isHovered)
        .onHover { self.isHovered = $0 }
        .frame(width: 28, height: 28)
        .contentShape(Circle())
    }
}


struct ClippedPopoverHostView<Content: View>: View {
    
    let content: Content
    let cornerRadius: CGFloat
    let onHeightChange: @MainActor (CGFloat) -> Void
    
    
    var body: some View {
        self.content
            .clipShape(RoundedRectangle(cornerRadius: self.cornerRadius, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                Task { @MainActor in
                    self.onHeightChange(newHeight)
                }
            }
    }
}


/// Top-right toolbar avatar control that opens the flagship personal command hub panel
/// with screen-edge-safe anchoring (never clips off the right screen edge).
@MainActor final class UserAvatarToolbarButtonView: NSView {
    
    private final class UserProfileFloatingPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    
    private let hostingView: NSHostingView<UserAvatarToolbarBadgeLabel>
    private let clickButton = NSButton()
    private var panel: UserProfileFloatingPanel?
    private var panelHosting: NSHostingController<ClippedPopoverHostView<UserProfilePopoverView>>?
    private var profileObserver: (any NSObjectProtocol)?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var keyMonitor: Any?
    private var windowCloseObserver: (any NSObjectProtocol)?
    
    var hasAllocatedFloatingPanel: Bool { self.panel != nil }
    
    var hasActiveMonitors: Bool {
        self.localMouseMonitor != nil
            || self.globalMouseMonitor != nil
            || self.keyMonitor != nil
            || self.windowCloseObserver != nil
    }
    
    
    override init(frame frameRect: NSRect) {
        
        self.hostingView = NSHostingView(rootView: UserAvatarToolbarBadgeLabel())
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        
        self.translatesAutoresizingMaskIntoConstraints = false
        
        self.hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.hostingView)
        
        self.clickButton.translatesAutoresizingMaskIntoConstraints = false
        self.clickButton.title = ""
        self.clickButton.isBordered = false
        self.clickButton.isTransparent = true
        self.clickButton.focusRingType = .none
        self.clickButton.target = self
        self.clickButton.action = #selector(self.togglePopover(_:))
        self.addSubview(self.clickButton)
        
        NSLayoutConstraint.activate([
            self.widthAnchor.constraint(equalToConstant: 28),
            self.heightAnchor.constraint(equalToConstant: 28),
            self.hostingView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            self.hostingView.trailingAnchor.constraint(equalTo: self.trailingAnchor),
            self.hostingView.topAnchor.constraint(equalTo: self.topAnchor),
            self.hostingView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
            self.clickButton.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            self.clickButton.trailingAnchor.constraint(equalTo: self.trailingAnchor),
            self.clickButton.topAnchor.constraint(equalTo: self.topAnchor),
            self.clickButton.bottomAnchor.constraint(equalTo: self.bottomAnchor),
        ])
        
        self.refreshTooltip()
        self.profileObserver = NotificationCenter.default.addObserver(
            forName: UserProfileManager.activeProfileDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshTooltip()
            }
        }
    }
    
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        
        fatalError("init(coder:) has not been implemented")
    }
    
    
    isolated deinit {
        
        if let profileObserver = self.profileObserver {
            NotificationCenter.default.removeObserver(profileObserver)
        }
        self.closeFloatingPanel()
    }
    
    
    override var intrinsicContentSize: NSSize {
        
        NSSize(width: 28, height: 28)
    }
    
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.window == nil {
            self.closeFloatingPanel()
        }
    }
    
    
    func presentFloatingPanelForLifecycleTest() {
        self.showFloatingPanel()
    }
    
    
    func closeFloatingPanelForLifecycleTest() {
        self.closeFloatingPanel()
    }
    
    
    /// Computes the screen-clamped floating frame right-aligned beneath `buttonScreenRect` so it never clips off the edge.
    static func anchoredPanelFrame(
        buttonScreenRect: NSRect,
        panelSize: NSSize,
        visibleScreenFrame: NSRect
    ) -> NSRect {
        let margin: CGFloat = 14
        let minX = visibleScreenFrame.minX + margin
        let maxX = max(minX, visibleScreenFrame.maxX - panelSize.width - margin)
        let preferredX = buttonScreenRect.maxX - panelSize.width + 6
        let originX = max(minX, min(preferredX, maxX))
        
        let minY = visibleScreenFrame.minY + margin
        let maxY = max(minY, visibleScreenFrame.maxY - panelSize.height - margin)
        let preferredY = buttonScreenRect.minY - panelSize.height - 8
        let originY = max(minY, min(preferredY, maxY))
        
        return NSRect(x: originX, y: originY, width: panelSize.width, height: panelSize.height)
    }
    
    
    private func refreshTooltip() {
        
        let name = UserProfileManager.shared.activeProfile.displayName
        self.toolTip = name
        self.clickButton.toolTip = name
    }
    
    
    @objc private func togglePopover(_ sender: Any?) {
        
        if let panel = self.panel, panel.isVisible {
            self.closeFloatingPanel()
            return
        }
        self.showFloatingPanel()
    }
    
    
    /// Builds a 9-slice stretchable alpha mask so `NSVisualEffectView`'s backdrop layer and
    /// borderless `NSPanel` shadow clip cleanly to exact rounded corners (zero square corner artifacts).
    static func makeRoundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let side = cornerRadius * 2 + 2
        let size = NSSize(width: side, height: side)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: cornerRadius,
            left: cornerRadius,
            bottom: cornerRadius,
            right: cornerRadius
        )
        image.resizingMode = .stretch
        return image
    }
    
    
    private func showFloatingPanel() {
        
        guard let hostWindow = self.window else { return }
        self.closeFloatingPanel()
        
        let rootView = UserProfilePopoverView(
            hostWindow: hostWindow,
            closePopover: { [weak self] in
                self?.closeFloatingPanel()
            }
        )
        
        let cornerRadius: CGFloat = 16
        let vfx = NSVisualEffectView()
        vfx.material = .popover
        vfx.blendingMode = .behindWindow
        vfx.state = .active
        vfx.maskImage = Self.makeRoundedMaskImage(cornerRadius: cornerRadius)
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
                self?.repositionFloatingPanel(preferredHeight: newHeight)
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
        let fitted = hosting.sizeThatFits(in: CGSize(width: 348, height: 520))
        let size = NSSize(width: 348, height: min(520, max(280, ceil(fitted.height))))
        let btnInWindow = self.convert(self.bounds, to: nil)
        let btnScreen = hostWindow.convertToScreen(btnInWindow)
        let screenFrame = (hostWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = Self.anchoredPanelFrame(buttonScreenRect: btnScreen, panelSize: size, visibleScreenFrame: screenFrame)
        
        let panel = UserProfileFloatingPanel(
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
    
    
    private func repositionFloatingPanel(preferredHeight: CGFloat) {
        
        guard let panel = self.panel, let hostWindow = self.window, preferredHeight > 120 else { return }
        let clampedH = min(520, max(260, ceil(preferredHeight)))
        guard abs(panel.frame.height - clampedH) > 1.5 else { return }
        let btnInWindow = self.convert(self.bounds, to: nil)
        let btnScreen = hostWindow.convertToScreen(btnInWindow)
        let screenFrame = (hostWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let updated = Self.anchoredPanelFrame(
            buttonScreenRect: btnScreen,
            panelSize: NSSize(width: 348, height: clampedH),
            visibleScreenFrame: screenFrame
        )
        panel.setFrame(updated, display: true)
        panel.invalidateShadow()
    }
    
    
    private func installMonitors(hostWindow: NSWindow, panel: UserProfileFloatingPanel) {
        
        self.localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return event }
            if event.window === panel {
                return event
            }
            if event.window === self.window {
                let locInSelf = self.convert(event.locationInWindow, from: nil)
                if self.bounds.contains(locInSelf) {
                    return event
                }
            }
            self.closeFloatingPanel()
            return event
        }
        
        self.globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closeFloatingPanel()
            }
        }
        
        self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible, event.keyCode == 53 else { return event }
            if let fieldEditor = panel.firstResponder as? NSTextView, fieldEditor.isFieldEditor {
                return event
            }
            self.closeFloatingPanel()
            return nil
        }
        
        self.windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: hostWindow,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closeFloatingPanel()
            }
        }
    }
    
    
    private func closeFloatingPanel() {
        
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



/// Flagship Personal Command Hub popover featuring 360° surrounding tech danmaku,
/// soft multi-cloud aurora extraction, mascot-infused capsule todos, and direct studio navigation.
struct UserProfilePopoverView: View {
    
    var hostWindow: NSWindow?
    var closePopover: () -> Void = {}
    
    @Environment(\.colorScheme) private var colorScheme
    
    @State private var manager = UserProfileManager.shared
    @State private var studioPalette = StudioPaletteManager.shared
    @State private var editingName = ""
    @State private var isEditingName = false
    @State private var didJustSaveName = false
    @State private var isAvatarHovered = false
    @State private var isAvatarDropTargeted = false
    @State private var isNameHovered = false
    @State private var isDashboardHovered = false
    @State private var isSettingsHovered = false
    @State private var greeting = Self.nextRandomGreeting()
    
    // Avatar tactile & 360° danmaku shockwave state
    @State private var avatarTapCount = 0
    @State private var isHeroHovered = false
    @State private var heroPointerLocation: CGPoint = .zero
    @State private var avatarSquish = false
    @State private var avatarSpinAngle: Double = 0
    @State private var avatarPulseScale: CGFloat = 0.85
    @State private var avatarPulseOpacity: Double = 0
    @State private var shockwaveTimestamp: Date = .distantPast
    @State private var nameWiggleAngle: Double = 0
    @State private var selectedTag: UserPersonalityTag?
    @State private var isDanmakuEnabled: Bool = CotLocalDatabase.shared.bool(
        forKey: CotLocalDatabase.ConfigKey.aiPersonalityAutoEnabled,
        default: true
    )
    
    @FocusState private var isNameFieldFocused: Bool
    
    
    var body: some View {
        let active = self.manager.activeProfile
        let avatarImage = self.manager.avatarImage(for: active)
        let visuals = AvatarColorAndDanmakuModule.resolveAmbientVisuals(for: active, image: avatarImage)
        let ambient = visuals.palette
        let blurredCover = visuals.blurredCover
        let studioTokens = self.studioPalette.tokens(isDark: self.colorScheme == .dark)
        
        VStack(spacing: 0) {
            // 1. Seamless Edge-to-Edge Hero Card with Diffused Aurora + 3D Cosmic Nebula Danmaku
            VStack(spacing: 6) {
                // Header micro-row (Greeting left, Danmaku toggle right — seamless auto-updates)
                HStack(spacing: 6) {
                    Text(self.greeting)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .onTapGesture {
                            withAnimation(Self.quick) {
                                self.greeting = Self.nextRandomGreeting()
                            }
                        }
                    
                    Spacer()
                    
                    Button {
                        withAnimation(Self.spring) {
                            self.isDanmakuEnabled.toggle()
                            CotLocalDatabase.shared.set(
                                self.isDanmakuEnabled,
                                forKey: CotLocalDatabase.ConfigKey.aiPersonalityAutoEnabled
                            )
                            if !self.isDanmakuEnabled {
                                self.selectedTag = nil
                            } else {
                                AnalyticsManager.shared.schedulePersonalityRefresh(force: false)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: self.isDanmakuEnabled ? "sparkles" : "sparkles.slash")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(AppLanguage.text("环绕弹幕", en: "Orbit Tags"))
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(self.isDanmakuEnabled ? ambient.accent : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            self.isDanmakuEnabled
                                ? ambient.accent.opacity(self.colorScheme == .dark ? 0.22 : 0.14)
                                : self.surfaceFill,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                
                // 360° Surrounding Danmaku Stage + Centered Interactive Avatar (isolated leaf observer)
                PopoverPersonalityOrbitObserverLeaf(
                    isDanmakuEnabled: self.isDanmakuEnabled,
                    selectedTag: self.$selectedTag,
                    accent: ambient.accent,
                    secondaryAccent: ambient.secondary,
                    shockwaveTimestamp: self.shockwaveTimestamp,
                    springAnimation: Self.spring
                ) {
                    self.interactiveAvatarButton(active: active, avatarImage: avatarImage, accent: ambient.accent)
                }
                
                self.identityFooter(active: active, studioTokens: studioTokens)
                
                if self.isDanmakuEnabled, let tag = self.selectedTag {
                    self.selectedTagInsightBubble(tag)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 14)
            .padding(.horizontal, 14)
            .onContinuousHover { phase in
                switch phase {
                    case .active(let location):
                        self.isHeroHovered = true
                        self.heroPointerLocation = location
                    case .ended:
                        self.isHeroHovered = false
                }
            }
            .background {
                SoftAvatarAuroraBackdrop(
                    palette: ambient,
                    blurredCoverImage: blurredCover,
                    surface: .clear,
                    isDark: self.colorScheme == .dark,
                    cornerRadius: 0,
                    isMotionActive: self.isHeroHovered || self.isAvatarHovered
                )
                .cotOnDemandSurfaceSheen(
                    isActive: self.isHeroHovered,
                    pointer: self.heroPointerLocation,
                    isDark: self.colorScheme == .dark,
                    intensity: 0.14
                )
            }
            
            Rectangle()
                .fill(self.colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                .frame(height: 0.5)
            
            self.commandDock(studioTokens: studioTokens)
            
            if self.manager.profiles.count > 1 {
                self.multiAccountSwitcherStrip(active: active, accent: studioTokens.accentText)
            }
        }
        .frame(width: 348)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: self.handlePopoverAppear)
        .onChange(of: self.manager.activeProfile.id) { _, _ in
            self.editingName = self.manager.activeProfile.displayName
            self.isEditingName = false
            self.selectedTag = nil
        }
    }
    
    
    private func handlePopoverAppear() {
        self.editingName = self.manager.activeProfile.displayName
        self.greeting = Self.nextRandomGreeting()
        if self.isDanmakuEnabled {
            AnalyticsManager.shared.schedulePersonalityRefresh(force: false)
        }
    }
    
    
    private func interactiveAvatarButton(active: UserProfile, avatarImage: NSImage?, accent: Color) -> some View {
        Button {
            self.triggerAvatarFunTap()
        } label: {
            ZStack(alignment: .bottom) {
                Circle()
                    .strokeBorder(accent.opacity(self.avatarPulseOpacity), lineWidth: 2)
                    .frame(width: 78, height: 78)
                    .scaleEffect(self.avatarPulseScale)
                
                UserAvatarCircleView(profile: active, size: 68, customImage: avatarImage)
                    .background(
                        Circle()
                            .fill(Color(nsColor: .windowBackgroundColor))
                            .frame(width: 68, height: 68)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                Color.white.opacity(self.isAvatarDropTargeted ? 0.90 : (self.isAvatarHovered ? 0.55 : 0.28)),
                                lineWidth: self.isAvatarDropTargeted ? 2.5 : 1.5
                            )
                    )
                    .scaleEffect(self.avatarSquish ? 0.85 : (self.isAvatarDropTargeted ? 1.08 : (self.isAvatarHovered ? 1.04 : 1.0)))
                    .rotationEffect(.degrees(self.avatarSpinAngle))
                    .shadow(color: accent.opacity(0.36), radius: 14, y: 4)
                
                if self.isAvatarDropTargeted {
                    Text(AppLanguage.text("松手换头像", en: "Drop Avatar"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .offset(y: 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hovering in
            withAnimation(Self.spring) { self.isAvatarHovered = hovering }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: self.$isAvatarDropTargeted) { providers in
            self.handleAvatarDrop(providers: providers)
        }
        .contextMenu {
            Button(AppLanguage.text("更换头像", en: "Change Avatar")) { self.pickAvatarForActiveUser() }
            if avatarImage != nil {
                Button(AppLanguage.text("恢复默认头像", en: "Reset Default Avatar")) {
                    self.manager.updateProfile(id: active.id, avatarData: .some(nil))
                }
            }
            Divider()
            Button(AppLanguage.text("修改昵称", en: "Edit Name")) {
                withAnimation(Self.spring) {
                    self.editingName = active.displayName
                    self.isEditingName = true
                }
            }
        }
    }
    
    
    private func selectedTagInsightBubble(_ tag: UserPersonalityTag) -> some View {
        PopoverTagInsightObserverLeaf(
            tag: tag,
            toneColor: Self.toneColor(for: tag.tone),
            surfaceFill: self.surfaceFill,
            onDismiss: {
                withAnimation(Self.quick) { self.selectedTag = nil }
            }
        )
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
    
    
    @ViewBuilder
    private func multiAccountSwitcherStrip(active: UserProfile, accent: Color) -> some View {
        Rectangle()
            .fill(self.colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
            .frame(height: 0.5)
        
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(self.manager.profiles) { profile in
                    self.profileSwitchPill(profile, isActive: profile.id == active.id, accent: accent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
    
    
    /// Centered identity footer: inline name editor or the tappable nickname row.
    @ViewBuilder
    private func identityFooter(active: UserProfile, studioTokens: StudioColorTokens) -> some View {
        // Centered Identity Footer (Pure Nickname, Zero Right Label)
        if self.isEditingName {
            HStack(spacing: 6) {
                TextField(AppLanguage.text("昵称", en: "Name"), text: self.$editingName)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 14, weight: .medium))
                    .focused(self.$isNameFieldFocused)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(self.surfaceFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(maxWidth: 168)
                    .onSubmit { self.commitNameEdit() }
                    .onExitCommand { self.cancelNameEdit() }
                    .onAppear {
                        DispatchQueue.main.async { self.isNameFieldFocused = true }
                    }
                    .onChange(of: self.isNameFieldFocused) { _, focused in
                        if !focused && self.isEditingName {
                            self.commitNameEdit()
                        }
                    }

                Button(AppLanguage.text("完成", en: "Done")) {
                    self.commitNameEdit()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(studioTokens.onAccentInk)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(studioTokens.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else {
            ZStack {
                Button {
                    self.triggerNameFunTap()
                } label: {
                    HStack(spacing: 5) {
                        Text(active.displayName)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .rotationEffect(.degrees(self.nameWiggleAngle))

                        if self.didJustSaveName {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(studioTokens.accentText)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(self.isNameHovered ? self.surfaceFill : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .contextMenu {
                    Button(AppLanguage.text("修改昵称", en: "Edit Name")) {
                        withAnimation(Self.spring) {
                            self.editingName = active.displayName
                            self.isEditingName = true
                        }
                    }
                    Button(AppLanguage.text("更换头像", en: "Change Avatar")) { self.pickAvatarForActiveUser() }
                }
                .overlay(alignment: .trailing) {
                    if self.isNameHovered {
                        Button {
                            withAnimation(Self.spring) {
                                self.editingName = active.displayName
                                self.isEditingName = true
                            }
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .background(self.surfaceFill, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                        .offset(x: 24)
                        .transition(.opacity)
                    }
                }
            }
            .onHover { hovering in
                withAnimation(Self.quick) { self.isNameHovered = hovering }
            }
        }
    }
    
    
    /// Two-tile command dock (dashboard | settings + pass).
    @ViewBuilder
    private func commandDock(studioTokens: StudioColorTokens) -> some View {
        HStack(spacing: 0) {
            Button {
                let targetWindow = self.hostWindow
                self.closePopover()
                AnalyticsDashboardWindowController.shared.showInWindow(preferredWindow: targetWindow)
            } label: {
                HStack(spacing: 9) {
                    PopoverSparklineObserverLeaf(accent: studioTokens.accentText, emptyColor: self.surfaceFill)
                        .frame(width: 26, height: 18)
                        .padding(5)
                        .background(studioTokens.positivePillBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    Text(AppLanguage.text("数据看板", en: "Dashboard"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 2)

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(self.isDashboardHovered ? studioTokens.accentText : .secondary)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(self.isDashboardHovered ? self.surfaceFill : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hovering in
                withAnimation(Self.quick) { self.isDashboardHovered = hovering }
            }

            Rectangle()
                .fill(self.colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                .frame(width: 0.5, height: 28)

            HStack(spacing: 4) {
                Button {
                    self.closePopover()
                    (NSApp.delegate as? AppDelegate)?.showSettingsItem(.general)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(AppLanguage.text("个人设置", en: "Settings"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)

                Button {
                    self.closePopover()
                    (NSApp.delegate as? AppDelegate)?.showSettingsItem(.pass)
                } label: {
                    Image(systemName: "lanyardcard.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(studioTokens.accentText)
                        .frame(width: 26, height: 26)
                        .background(studioTokens.positivePillBg, in: Circle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(AppLanguage.text("打开手稿铭牌通行证", en: "Open Atelier Pass"))
                .padding(.trailing, 10)
            }
            .frame(height: 48)
            .frame(maxWidth: .infinity)
            .background(self.isSettingsHovered ? self.surfaceFill : Color.clear)
            .onHover { hovering in
                withAnimation(Self.quick) { self.isSettingsHovered = hovering }
            }
        }
    }
    
    
    @ViewBuilder
    private func profileSwitchPill(_ profile: UserProfile, isActive: Bool, accent: Color) -> some View {
        Button {
            guard !isActive else { return }
            withAnimation(Self.spring) {
                self.manager.switchToProfile(id: profile.id)
            }
        } label: {
            HStack(spacing: 6) {
                UserAvatarCircleView(profile: profile, size: 18)
                Text(profile.displayName)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
                    .lineLimit(1)
                if isActive {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accent)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                Capsule()
                    .fill(isActive ? self.surfaceFill : self.cardSurface)
            )
            .overlay(
                Capsule()
                    .strokeBorder(self.softCardStroke(active: isActive, accent: accent), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .contextMenu {
            if self.manager.profiles.count > 1 && !isActive {
                Button(AppLanguage.text("删除账户「\(profile.displayName)」", en: "Delete \(profile.displayName)"), role: .destructive) {
                    withAnimation(Self.spring) {
                        _ = self.manager.deleteProfile(id: profile.id)
                    }
                }
            }
        }
    }
    
    
    // MARK: Visual Tokens & Helpers
    
    private static let quick = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.14)
    private static let spring = Animation.spring(response: 0.30, dampingFraction: 0.80)
    
    private var cardSurface: Color {
        self.colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.025)
    }
    
    private var surfaceFill: Color {
        self.colorScheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.045)
    }
    
    private func softCardStroke(active: Bool, accent: Color) -> Color {
        if active {
            return accent.opacity(0.32)
        }
        return self.colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }
    
    
    static func toneColor(for tone: PersonalityTagTone) -> Color {
        switch tone {
            case .warm: Color(red: 0.92, green: 0.52, blue: 0.32)
            case .sharp: Color(red: 0.22, green: 0.72, blue: 0.92)
            case .playful: Color(red: 0.80, green: 0.44, blue: 0.88)
            case .calm: Color(red: 0.26, green: 0.76, blue: 0.58)
        }
    }
    
    
    // MARK: Actions
    
    private static var lastGreetingIndex: Int?
    
    private static let randomGreetings: [String] = [
        "灵感已上线",
        "键盘热好了",
        "先写第一行",
        "草稿不怕丑",
        "敲字胜发呆",
        "状态正加载",
        "大脑营业中",
        "别卡在标题",
        "手感在升温",
        "思路已就位",
        "摸会鱼再写",
        "写完这句歇",
    ]
    
    private static func nextRandomGreeting() -> String {
        
        var candidates = Array(Self.randomGreetings.indices)
        if let last = Self.lastGreetingIndex, candidates.count > 1 {
            candidates.removeAll { $0 == last }
        }
        let picked = candidates.randomElement() ?? 0
        Self.lastGreetingIndex = picked
        return Self.randomGreetings[picked]
    }
    
    
    private func commitNameEdit() {
        
        let trimmed = self.editingName.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = !trimmed.isEmpty && trimmed != self.manager.activeProfile.displayName
        if changed {
            self.manager.updateProfile(id: self.manager.activeProfile.id, displayName: trimmed)
        } else {
            self.editingName = self.manager.activeProfile.displayName
        }
        withAnimation(Self.spring) {
            self.isEditingName = false
            if changed {
                self.didJustSaveName = true
            }
        }
        if changed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                withAnimation(Self.quick) {
                    self.didJustSaveName = false
                }
            }
        }
    }
    
    
    private func cancelNameEdit() {
        
        self.editingName = self.manager.activeProfile.displayName
        withAnimation(Self.spring) {
            self.isEditingName = false
        }
    }
    
    
    private func triggerAvatarFunTap() {
        
        self.avatarTapCount += 1
        self.shockwaveTimestamp = Date()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(Self.quick) {
            self.greeting = Self.nextRandomGreeting()
        }
        withAnimation(.spring(response: 0.20, dampingFraction: 0.42)) {
            self.avatarSquish = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.56)) {
                self.avatarSquish = false
            }
        }
        if self.avatarTapCount % 3 == 0 {
            withAnimation(.spring(response: 0.50, dampingFraction: 0.72)) {
                self.avatarSpinAngle += 360
            }
        }
        self.avatarPulseScale = 0.88
        self.avatarPulseOpacity = 0.75
        withAnimation(CotMotion.resolve(CotMotion.gentle)) {
            self.avatarPulseScale = 1.46
            self.avatarPulseOpacity = 0
        }
    }
    
    
    private func triggerNameFunTap() {
        
        withAnimation(Self.quick) {
            self.greeting = Self.nextRandomGreeting()
        }
        withAnimation(.spring(response: 0.16, dampingFraction: 0.35)) {
            self.nameWiggleAngle = -4
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.48)) {
                self.nameWiggleAngle = 0
            }
        }
    }
    
    
    private func pickAvatarForActiveUser() {
        
        self.chooseAvatarData { data in
            self.manager.updateProfile(id: self.manager.activeProfile.id, avatarData: .some(data))
        }
    }
    
    
    private func handleAvatarDrop(providers: [NSItemProvider]) -> Bool {
        
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL? = if let data = item as? Data {
                        URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        item as? URL
                    }
                    guard let url else { return }
                    Task {
                        let png: Data? = await Task.detached(priority: .userInitiated) {
                            guard let image = ImageDownsamplingCache.downsample(from: url, maxPointSize: 256, scale: 2.0) else {
                                return nil
                            }
                            return UserProfileManager.processedAvatarPNGData(from: image)
                        }.value
                        guard let png else { return }
                        await MainActor.run {
                            self.manager.updateProfile(id: self.manager.activeProfile.id, avatarData: .some(png))
                        }
                    }
                }
                return true
            }
            if provider.canLoadObject(ofClass: NSImage.self) {
                provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage else { return }
                    Task { @MainActor in
                        guard let png = UserProfileManager.processedAvatarPNGData(from: image) else { return }
                        self.manager.updateProfile(id: self.manager.activeProfile.id, avatarData: .some(png))
                    }
                }
                return true
            }
        }
        return false
    }
    
    
    private func chooseAvatarData(_ completion: @escaping @MainActor (Data) -> Void) {
        
        let panel = NSOpenPanel()
        panel.title = AppLanguage.text("选择头像图片", en: "Choose Avatar Image")
        panel.allowedContentTypes = [.image, .png, .jpeg, .heic, .tiff]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                let data: Data? = await Task.detached(priority: .userInitiated) {
                    guard let image = ImageDownsamplingCache.downsample(from: url, maxPointSize: 256, scale: 2.0) else {
                        return nil
                    }
                    return UserProfileManager.processedAvatarPNGData(from: image)
                }.value
                guard let data else { return }
                await MainActor.run {
                    completion(data)
                }
            }
        }
    }
}


// MARK: - SE-0395 Fine-Grained Analytics Observer Leaves for Avatar Popover

private struct PopoverPersonalityOrbitObserverLeaf<AvatarContent: View>: View {

    let isDanmakuEnabled: Bool
    @Binding var selectedTag: UserPersonalityTag?
    let accent: Color
    let secondaryAccent: Color
    let shockwaveTimestamp: Date
    let springAnimation: Animation
    @ViewBuilder let avatarContent: () -> AvatarContent

    @State private var analytics = AnalyticsManager.shared

    var body: some View {
        let tags = self.isDanmakuEnabled
            ? UserPersonalityAnalyzer.deduplicatedTags(
                self.analytics.personalityProfile?.tags ?? [],
                maxCount: 8
            )
            : []
        AvatarColorAndDanmakuModule.makeOrbitStage(
            tags: tags,
            selectedTagID: self.selectedTag?.id,
            accent: self.accent,
            secondaryAccent: self.secondaryAccent,
            shockwaveTimestamp: self.shockwaveTimestamp,
            onTapTag: { tapped in
                withAnimation(self.springAnimation) {
                    self.selectedTag = (self.selectedTag?.id == tapped.id) ? nil : tapped
                }
            },
            avatarContent: self.avatarContent
        )
    }
}


private struct PopoverTagInsightObserverLeaf: View {

    let tag: UserPersonalityTag
    let toneColor: Color
    let surfaceFill: Color
    let onDismiss: () -> Void

    @State private var analytics = AnalyticsManager.shared

    var body: some View {
        let displayText = self.tag.explanation.isEmpty
            ? (self.analytics.personalityProfile?.conceptSummary ?? self.tag.label)
            : self.tag.explanation

        HStack(spacing: 8) {
            Circle()
                .fill(self.toneColor)
                .frame(width: 6, height: 6)
            Text(displayText)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(self.surfaceFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: self.onDismiss)
    }
}


private struct PopoverSparklineObserverLeaf: View {

    let accent: Color
    let emptyColor: Color

    @State private var analytics = AnalyticsManager.shared

    var body: some View {
        let recent5 = self.analytics.dailySeries(days: 5).map { Double($0.typedChars) }
        MiniPopoverSparkMatrix(values: recent5, accent: self.accent, emptyColor: self.emptyColor)
            .equatable()
    }
}



