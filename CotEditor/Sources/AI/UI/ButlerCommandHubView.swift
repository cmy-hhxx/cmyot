//
//  ButlerCommandHubView.swift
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
import Defaults
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Top Toolbar Capsule Button + Resizable Pinnable Floating Panel

@MainActor
final class ToolbarButlerBotButtonView: NSView {
    
    private static var openPanelCount: Int = 0
    static var isAnyPanelVisible: Bool { Self.openPanelCount > 0 }
    
    private final class ButlerFloatingPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    
    private final class ToolbarClickButton: NSButton {
        override func menu(for event: NSEvent) -> NSMenu? {
            self.superview?.menu(for: event)
        }
    }
    
    private struct ButlerFloatingRootView: View {
        let content: ButlerCommandHubView
        let cornerRadius: CGFloat
        
        var body: some View {
            self.content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: self.cornerRadius, style: .continuous))
        }
    }
    
    private let hostingView: NSHostingView<ButlerToolbarCapsuleLabel>
    private let clickButton = ToolbarClickButton()
    private var panel: ButlerFloatingPanel?
    private var panelHosting: NSHostingController<ButlerFloatingRootView>?
    private var isPanelVisible: Bool = false
    private var isPinnedPanel: Bool = CotLocalDatabase.shared.bool(
        forKey: CotLocalDatabase.ConfigKey.butlerFloatingPanelPinned,
        default: true
    )
    private var suppressAutoDismiss: Bool = false
    private var identityObserver: (any NSObjectProtocol)?
    private var openHubObserver: (any NSObjectProtocol)?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var keyMonitor: Any?
    private var windowCloseObserver: (any NSObjectProtocol)?
    private var panelResizeObserver: (any NSObjectProtocol)?
    private var memoryHistoryWindow: NSWindow?
    private var panelMoveObserver: (any NSObjectProtocol)?
    private var prewarmTask: Task<Void, Never>?
    
    private var shouldProtectFromOutsideDismiss: Bool {
        self.isPinnedPanel
            || self.suppressAutoDismiss
            || ButlerMeetingRoomManager.shared.isActive
            || ButlerMeetingRoomManager.shared.isConvening
            || CotButlerManager.shared.isStreaming
    }
    
    
    override init(frame frameRect: NSRect) {
        self.hostingView = NSHostingView(rootView: ButlerToolbarCapsuleLabel())
        super.init(frame: NSRect(x: 0, y: 0, width: 88, height: 28))
        
        self.translatesAutoresizingMaskIntoConstraints = false
        self.hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.hostingView)
        
        self.clickButton.translatesAutoresizingMaskIntoConstraints = false
        self.clickButton.title = ""
        self.clickButton.isBordered = false
        self.clickButton.isTransparent = true
        self.clickButton.focusRingType = .none
        self.clickButton.target = self
        self.clickButton.action = #selector(self.togglePanel(_:))
        self.addSubview(self.clickButton)
        
        NSLayoutConstraint.activate([
            self.heightAnchor.constraint(equalToConstant: 28),
            self.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            self.widthAnchor.constraint(lessThanOrEqualToConstant: 144),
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
        self.identityObserver = NotificationCenter.default.addObserver(
            forName: CotButlerManager.identityDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshTooltip()
                self?.invalidateIntrinsicContentSize()
            }
        }
        self.openHubObserver = NotificationCenter.default.addObserver(
            forName: CotButlerManager.openHubRequestedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let hostWindow = self.window else { return }
                let isTargetWindow = hostWindow.isMainWindow
                    || hostWindow.isKeyWindow
                    || (NSApp.mainWindow == nil && NSApp.orderedWindows.first(where: { $0.windowController is DocumentWindowController }) === hostWindow)
                guard isTargetWindow else { return }
                
                if self.panel?.isVisible != true {
                    self.showFloatingPanel()
                } else {
                    self.panel?.makeKeyAndOrderFront(nil)
                }
                
                let autoSend = (notification.userInfo?["autoSend"] as? Bool) == true
                let draft = (notification.userInfo?["draft"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let quote = (notification.userInfo?["quote"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if autoSend, !draft.isEmpty {
                    _ = CotButlerManager.shared.consumePendingDraftAndQuote()
                    Task {
                        await CotButlerManager.shared.sendMessage(draft, quote: quote.isEmpty ? nil : quote)
                    }
                }
            }
        }
    }
    
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    isolated deinit {
        self.prewarmTask?.cancel()
        if let identityObserver {
            NotificationCenter.default.removeObserver(identityObserver)
        }
        if let openHubObserver {
            NotificationCenter.default.removeObserver(openHubObserver)
        }
        ButlerToolbarTipBubbleController.shared.unregisterAnchor(self)
        self.closeFloatingPanel()
    }
    
    
    var isFloatingChatVisible: Bool {
        self.panel?.isVisible == true
    }
    
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.window != nil {
            ButlerToolbarTipBubbleController.shared.registerAnchor(self)
            if self.panel == nil, self.prewarmTask == nil {
                self.prewarmTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(900))
                    guard !Task.isCancelled else { return }
                    self?.prewarmFloatingPanelIfNeeded()
                }
            }
        } else {
            ButlerToolbarTipBubbleController.shared.unregisterAnchor(self)
        }
    }
    
    
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let openJournal = NSMenuItem(
            title: AppLanguage.text("打开今日总管随记", en: "Open Today's Journal"),
            action: #selector(self.openTodayJournal(_:)),
            keyEquivalent: ""
        )
        openJournal.target = self
        menu.addItem(openJournal)
        
        let openSoul = NSMenuItem(
            title: AppLanguage.text("打开 SOUL.md", en: "Open SOUL.md"),
            action: #selector(self.openSoulDocument(_:)),
            keyEquivalent: ""
        )
        openSoul.target = self
        menu.addItem(openSoul)
        
        let openMemory = NSMenuItem(
            title: AppLanguage.text("打开 MEMORY.md", en: "Open MEMORY.md"),
            action: #selector(self.openMemoryDocument(_:)),
            keyEquivalent: ""
        )
        openMemory.target = self
        menu.addItem(openMemory)
        
        let undoMemory = NSMenuItem(
            title: AppLanguage.text("撤销上次记忆改动", en: "Undo Last Memory Change"),
            action: #selector(self.undoMemoryChange(_:)),
            keyEquivalent: ""
        )
        undoMemory.target = self
        menu.addItem(undoMemory)
        
        let memoryHistory = NSMenuItem(
            title: AppLanguage.text("记忆历史…", en: "Memory History…"),
            action: #selector(self.openMemoryHistory(_:)),
            keyEquivalent: ""
        )
        memoryHistory.target = self
        menu.addItem(memoryHistory)
        
        let recordTip = NSMenuItem(
            title: AppLanguage.text("立即弹出一条主动提醒", en: "Show Proactive Tip Now"),
            action: #selector(self.triggerProactiveTipNow(_:)),
            keyEquivalent: ""
        )
        recordTip.target = self
        menu.addItem(recordTip)
        
        menu.addItem(.separator())
        
        let toggleItem = NSMenuItem(
            title: AppLanguage.text("主动提醒气泡", en: "Proactive Tip Bubbles"),
            action: #selector(self.toggleProactiveTips(_:)),
            keyEquivalent: ""
        )
        toggleItem.target = self
        toggleItem.state = ProactiveDailyJournalService.shared.tipsEnabled ? .on : .off
        menu.addItem(toggleItem)
        
        menu.addItem(.separator())
        
        let aiSettingsItem = NSMenuItem(
            title: AppLanguage.text("API 网关设置…", en: "API Gateway Settings…"),
            action: #selector(AppDelegate.showAIPreferences(_:)),
            keyEquivalent: ""
        )
        aiSettingsItem.target = NSApp.delegate
        menu.addItem(aiSettingsItem)
        
        let botsSettingsItem = NSMenuItem(
            title: AppLanguage.text("Bots 设置…", en: "Bots Settings…"),
            action: #selector(self.openBotsSettings(_:)),
            keyEquivalent: ""
        )
        botsSettingsItem.target = self
        menu.addItem(botsSettingsItem)
        return menu
    }
    
    
    @objc private func openBotsSettings(_ sender: Any?) {
        (NSApp.delegate as? AppDelegate)?.openBotSettings()
    }
    
    
    @objc private func openTodayJournal(_ sender: Any?) {
        ButlerToolbarTipBubbleController.shared.dismiss(animated: false)
        ProactiveDailyJournalService.shared.openTodayJournalWindow(preferredWindow: self.window)
    }
    
    
    @objc private func openSoulDocument(_ sender: Any?) {
        _ = CotMemoryStore.shared.soul(.butler)
        self.openWorkspaceDocument(CotMemoryStore.shared.soulURL(.butler))
    }
    
    
    @objc private func openMemoryDocument(_ sender: Any?) {
        CotMemoryStore.shared.reloadBotMemory(.butler)
        self.openWorkspaceDocument(CotMemoryStore.shared.memoryURL(.butler))
    }
    
    
    @objc private func undoMemoryChange(_ sender: Any?) {
        _ = CotMemoryStore.shared.undoLastMemoryChange(for: .butler)
    }
    
    
    @objc private func openMemoryHistory(_ sender: Any?) {
        // A fresh window each time, so the list always opens on what the files and the history table hold right now.
        self.memoryHistoryWindow?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: BotMemoryHistoryView()))
        window.title = AppLanguage.text("记忆历史", en: "Memory History")
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 460, height: 420))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.memoryHistoryWindow = window
    }
    
    
    private func openWorkspaceDocument(_ url: URL?) {
        guard let url else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
    }
    
    
    @objc private func triggerProactiveTipNow(_ sender: Any?) {
        Task { @MainActor in
            _ = await CotProactiveDispatchService.shared.tick(manual: true, onlyBotID: AIBotID.butler.rawValue)
        }
    }
    
    
    @objc private func toggleProactiveTips(_ sender: Any?) {
        ProactiveDailyJournalService.shared.tipsEnabled.toggle()
        if !ProactiveDailyJournalService.shared.tipsEnabled {
            ButlerToolbarTipBubbleController.shared.dismiss(animated: true)
        }
    }
    
    
    override var intrinsicContentSize: NSSize {
        let fitting = self.hostingView.fittingSize
        return NSSize(width: min(144, max(64, ceil(fitting.width))), height: 28)
    }
    
    
    private func refreshTooltip() {
        let butler = CotButlerManager.shared
        let label = "\(butler.name) · @\(butler.nickname)"
        self.toolTip = label
        self.clickButton.toolTip = label
    }
    
    
    @objc private func togglePanel(_ sender: Any?) {
        ButlerToolbarTipBubbleController.shared.dismiss(animated: false)
        if let panel = self.panel, panel.isVisible, self.isPanelVisible {
            self.closeFloatingPanel()
            return
        }
        if let unreadSession = CotButlerManager.shared.mostRecentUnreadSession {
            ButlerMeetingRoomManager.shared.setActive(false)
            CotButlerManager.shared.selectSession(unreadSession.id)
        } else if let active = CotButlerManager.shared.activeSession, active.unreadCount > 0 {
            CotButlerManager.shared.selectSession(active.id)
        }
        self.showFloatingPanel()
    }
    
    
    /// Opens the floating IM panel directly switched to a specific Bot's DM session (e.g., from an IM toast).
    func openFloatingChat(forBotID botID: String) {
        ButlerToolbarTipBubbleController.shared.dismiss(animated: false)
        ButlerMeetingRoomManager.shared.setActive(false)
        _ = CotButlerManager.shared.openDirectChat(botID: botID)
        self.showFloatingPanel()
    }
    
    
    /// Opens the floating IM panel switched to the Butler Home tab (entry point of the proactive tip bubble).
    func openFloatingHome() {
        ButlerToolbarTipBubbleController.shared.dismiss(animated: false)
        self.showFloatingPanel()
        BeautifulAgentWebController.requestButlerTab("home")
    }
    
    
    private func prewarmFloatingPanelIfNeeded() {
        guard let hostWindow = self.window, self.panel == nil else { return }
        _ = self.buildFloatingPanelIfNeeded(hostWindow: hostWindow)
    }
    
    
    private static func popoverAnchorTransform(bounds: CGRect, scale: CGFloat, offsetY: CGFloat) -> CATransform3D {
        let anchorX = bounds.midX
        let anchorY = bounds.maxY
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, anchorX, anchorY + offsetY, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -anchorX, -anchorY, 0)
        return t
    }
    
    
    private func showFloatingPanel() {
        guard let hostWindow = self.window else { return }
        ButlerToolbarTipBubbleController.shared.dismiss(animated: false)
        _ = CotAgentCoordinator.shared.captureWorkspaceSnapshot()
        
        guard let panel = self.buildFloatingPanelIfNeeded(hostWindow: hostWindow) else { return }
        if panel.isVisible, self.isPanelVisible { return }
        
        if !self.isPanelVisible {
            self.isPanelVisible = true
            Self.openPanelCount += 1
        }
        panel.appearance = hostWindow.effectiveAppearance
        panel.level = self.isPinnedPanel ? .floating : .popUpMenu
        panel.alphaValue = 0
        if panel.parent !== hostWindow {
            hostWindow.addChildWindow(panel, ordered: .above)
        }
        panel.makeKeyAndOrderFront(nil)
        
        if let layer = panel.contentView?.layer {
            let bounds = panel.contentView?.bounds ?? NSRect(origin: .zero, size: panel.frame.size)
            let fromTransform = Self.popoverAnchorTransform(bounds: bounds, scale: 0.962, offsetY: 5)
            layer.removeAnimation(forKey: "butlerPopoverSpring")
            layer.transform = CATransform3DIdentity
            let spring = CASpringAnimation(keyPath: "transform")
            spring.fromValue = NSValue(caTransform3D: fromTransform)
            spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            spring.mass = 1.0
            spring.stiffness = 430
            spring.damping = 34
            spring.initialVelocity = 0
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: "butlerPopoverSpring")
        }
        
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().alphaValue = 1.0
        }
        self.installMonitors(hostWindow: hostWindow, panel: panel)
    }
    
    
    @discardableResult
    private func buildFloatingPanelIfNeeded(hostWindow: NSWindow) -> ButlerFloatingPanel? {
        if let existing = self.panel {
            return existing
        }
        let pinnedBinding = Binding<Bool>(
            get: { [weak self] in self?.isPinnedPanel ?? true },
            set: { [weak self] newValue in
                self?.isPinnedPanel = newValue
                CotLocalDatabase.shared.set(newValue, forKey: CotLocalDatabase.ConfigKey.butlerFloatingPanelPinned)
                self?.panel?.level = newValue ? .floating : .popUpMenu
            }
        )
        
        let cornerRadius: CGFloat = 16
        let rootView = ButlerCommandHubView(
            hostWindow: hostWindow,
            isDockedPane: false,
            panelCornerRadius: cornerRadius,
            isPinnedPanel: pinnedBinding,
            onDockToPane: { [weak self] in
                self?.closeFloatingPanel()
                CotAgentCoordinator.shared.openBoard(.butler, splitRight: true)
            },
            onSetSuppressDismiss: { [weak self] suppress in
                self?.suppressAutoDismiss = suppress
                if !suppress {
                    self?.panel?.makeKeyAndOrderFront(nil)
                }
            },
            onDismiss: { [weak self] in
                self?.closeFloatingPanel()
            }
        )
        
        let vfx = NSVisualEffectView()
        vfx.material = .popover
        vfx.blendingMode = .behindWindow
        vfx.state = .active
        vfx.maskImage = UserAvatarToolbarButtonView.makeRoundedMaskImage(cornerRadius: cornerRadius)
        vfx.wantsLayer = true
        vfx.layer?.cornerRadius = cornerRadius
        vfx.layer?.cornerCurve = .continuous
        vfx.layer?.masksToBounds = true
        vfx.layer?.backgroundColor = NSColor.clear.cgColor
        vfx.layer?.borderWidth = 0.5
        vfx.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.22).cgColor
        
        let screenFrame = (hostWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = NSSize(
            width: min(740, max(540, screenFrame.width * 0.52)),
            height: min(600, max(480, screenFrame.height * 0.68))
        )
        let hosting = NSHostingController(
            rootView: ButlerFloatingRootView(content: rootView, cornerRadius: cornerRadius)
        )
        hosting.sizingOptions = []
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.view.layer?.cornerRadius = cornerRadius
        hosting.view.layer?.cornerCurve = .continuous
        hosting.view.layer?.masksToBounds = true
        vfx.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: vfx.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: vfx.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: vfx.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: vfx.bottomAnchor),
        ])
        
        let btnInWindow = self.convert(self.bounds, to: nil)
        let btnScreen = hostWindow.convertToScreen(btnInWindow)
        let defaultFrame = UserAvatarToolbarButtonView.anchoredPanelFrame(
            buttonScreenRect: btnScreen,
            panelSize: panelSize,
            visibleScreenFrame: screenFrame
        )
        let frame = Self.restoredPanelFrame(in: screenFrame) ?? defaultFrame
        
        let panel = ButlerFloatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.minSize = NSSize(width: 500, height: 420)
        panel.maxSize = NSSize(width: 1120, height: 860)
        panel.appearance = hostWindow.effectiveAppearance
        panel.isFloatingPanel = true
        panel.level = self.isPinnedPanel ? .floating : .popUpMenu
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = vfx
        panel.invalidateShadow()
        panel.alphaValue = 0
        
        self.panel = panel
        self.panelHosting = hosting
        return panel
    }
    
    
    private func installMonitors(hostWindow: NSWindow, panel: ButlerFloatingPanel) {
        self.localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return event }
            if self.shouldProtectFromOutsideDismiss { return event }
            if event.window === panel { return event }
            if event.window === self.window {
                let locInSelf = self.convert(event.locationInWindow, from: nil)
                if self.bounds.contains(locInSelf) { return event }
            }
            self.closeFloatingPanel()
            return event
        }
        
        self.globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.shouldProtectFromOutsideDismiss else { return }
                self.closeFloatingPanel()
            }
        }
        
        self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible, event.keyCode == 53 else { return event }
            if self.shouldProtectFromOutsideDismiss { return event }
            // Allow Escape inside WebView menus/popovers; only close if panel is key and user presses Escape
            if panel.firstResponder is NSTextView {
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
            MainActor.assumeIsolated {
                self?.destroyFloatingPanel()
            }
        }
        
        self.panelResizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndLiveResizeNotification,
            object: panel,
            queue: .main
        ) { [weak panel] _ in
            MainActor.assumeIsolated {
                guard let panel else { return }
                Self.persistPanelFrame(panel.frame)
            }
        }
        
        self.panelMoveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak panel] _ in
            MainActor.assumeIsolated {
                guard let panel, panel.isVisible else { return }
                Self.persistPanelFrame(panel.frame)
            }
        }
    }
    
    
    private static func persistPanelFrame(_ frame: NSRect) {
        let payload: [Double] = [frame.origin.x, frame.origin.y, frame.size.width, frame.size.height]
        guard let data = try? JSONEncoder().encode(payload),
              let json = String(data: data, encoding: .utf8)
        else { return }
        CotLocalDatabase.shared.set(json, forKey: CotLocalDatabase.ConfigKey.butlerFloatingPanelFrameJSON)
    }
    
    
    private static func restoredPanelFrame(in visibleScreenFrame: NSRect) -> NSRect? {
        let raw = CotLocalDatabase.shared.string(forKey: CotLocalDatabase.ConfigKey.butlerFloatingPanelFrameJSON, default: "")
        guard !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let vals = try? JSONDecoder().decode([Double].self, from: data),
              vals.count == 4
        else { return nil }
        let width = min(1120, max(500, vals[2]))
        let height = min(860, max(420, vals[3]))
        let clampedW = min(width, max(500, visibleScreenFrame.width - 24))
        let clampedH = min(height, max(420, visibleScreenFrame.height - 24))
        let clampedX = min(max(vals[0], visibleScreenFrame.minX + 12), visibleScreenFrame.maxX - clampedW - 12)
        let clampedY = min(max(vals[1], visibleScreenFrame.minY + 12), visibleScreenFrame.maxY - clampedH - 12)
        return NSRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }
    
    
    private func closeFloatingPanel(animated: Bool = true) {
        self.teardownMonitors()
        if self.isPanelVisible {
            self.isPanelVisible = false
            Self.openPanelCount = max(0, Self.openPanelCount - 1)
        }
        guard let panel = self.panel else { return }
        Self.persistPanelFrame(panel.frame)
        guard animated, panel.isVisible else {
            panel.contentView?.layer?.transform = CATransform3DIdentity
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            return
        }
        if let layer = panel.contentView?.layer {
            let bounds = panel.contentView?.bounds ?? NSRect(origin: .zero, size: panel.frame.size)
            let toTransform = Self.popoverAnchorTransform(bounds: bounds, scale: 0.978, offsetY: 3)
            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
            anim.toValue = NSValue(caTransform3D: toTransform)
            anim.duration = 0.13
            anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.67, 0.0)
            layer.transform = toTransform
            layer.add(anim, forKey: "butlerPopoverSpring")
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.67, 0.0)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, let panel, !self.isPanelVisible else { return }
                panel.contentView?.layer?.transform = CATransform3DIdentity
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
        }
    }
    
    
    private func destroyFloatingPanel() {
        self.closeFloatingPanel(animated: false)
        self.panel = nil
        self.panelHosting = nil
    }
    
    
    private func teardownMonitors() {
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
        if let panelResizeObserver {
            NotificationCenter.default.removeObserver(panelResizeObserver)
            self.panelResizeObserver = nil
        }
        if let panelMoveObserver {
            NotificationCenter.default.removeObserver(panelMoveObserver)
            self.panelMoveObserver = nil
        }
    }
}


private struct ButlerToolbarCapsuleLabel: View {
    
    @State private var butler = CotButlerManager.shared
    @State private var journalService = ProactiveDailyJournalService.shared
    @State private var imageLoader = AIGijinkaImageLoader.shared
    @State private var studioPalette = StudioPaletteManager.shared
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    
    var body: some View {
        let _ = self.journalService.revision
        let tokens = self.studioPalette.tokens(isDark: self.colorScheme == .dark)
        let artwork = self.butler.resolvedArtwork()
        let portrait = self.butler.customAvatarImage ?? self.imageLoader.thumbnail(for: artwork, maxPixelSize: 64)
        let shownLabel = self.butler.nickname.isEmpty ? self.butler.name : self.butler.nickname
        
        HStack(spacing: 6) {
            ZStack {
                if let portrait {
                    Image(nsImage: portrait)
                        .resizable()
                        .scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tokens.accent.opacity(0.16))
                    Text(String(shownLabel.prefix(1)))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                }
            }
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            
            Text(shownLabel)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tokens.primaryInk)
                .lineLimit(1)
            
            let unreadTotal = self.butler.totalUnreadCount
            if self.butler.isStreaming {
                DissolveThinkingOrbView(
                    state: .thinking,
                    size: 14,
                    dots: 42,
                    interactive: false,
                    color: tokens.accent
                )
            } else if unreadTotal > 0 {
                Text(unreadTotal > 99 ? "99+" : "\(unreadTotal)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tokens.canvasTop)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 16)
                    .frame(height: 16)
                    .background(
                        Capsule()
                            .fill(tokens.primaryInk.opacity(0.85))
                    )
            } else if self.journalService.unreadCount > 0 {
                Circle()
                    .fill(tokens.accent)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(
            self.isHovered ? tokens.insetHover : tokens.inset,
            in: Capsule()
        )
        .overlay(
            Capsule().strokeBorder(tokens.hairlineStrong, lineWidth: 0.7)
        )
        .contentShape(Capsule())
        .onHover { self.isHovered = $0 }
    }
}


// MARK: - Unified Beautiful UI Butler Command Hub (Powered by Pi 1.6+ RPC Kernel)

struct ButlerCommandHubView: View {
    
    weak var hostWindow: NSWindow?
    var isDockedPane: Bool = false
    var initialSeedPrompt: String = ""
    var panelCornerRadius: CGFloat = 0
    var surfaceColor: Color? = nil
    var isDarkOverride: Bool? = nil
    var hasCustomBackground: Bool = false
    var isPinnedPanel: Binding<Bool> = .constant(false)
    var onDockToPane: (() -> Void)? = nil
    var onSetSuppressDismiss: ((Bool) -> Void)? = nil
    let onDismiss: () -> Void
    
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(.documentAppearance) private var documentAppearance
    @AppStorage(.theme) private var activeThemeName
    @State private var butler = CotButlerManager.shared
    @State private var botStore = AIBotStore.shared
    @State private var database = CotLocalDatabase.shared
    @State private var piKernel = PiKernelManager.shared
    @State private var userProfile = UserProfileManager.shared
    @State private var proactiveEngine = CotButlerProactiveEngine.shared
    @State private var meetingRoom = ButlerMeetingRoomManager.shared
    @State private var automationService = BotAutomationService.shared
    @State private var stickerStore = CotStickerLibraryStore.shared
    @State private var mediaLibrary = UserMediaLibraryStore.shared
    @State private var studioPalette = StudioPaletteManager.shared
    @State private var webController = BeautifulAgentWebController()
    @State private var availableModels: [BeautifulAgentModelPayload] = []
    @State private var quotedExcerpt: String? = nil
    @State private var streamListenerID: UUID? = nil
    @State private var cachedRecentTasks: [CotLocalDatabase.AutonomousTaskRow] = []
    @State private var cachedDocumentCandidates: [BeautifulAgentDocumentMentionPayload] = []
    
    private var resolvedIsDark: Bool {
        if let isDarkOverride {
            return isDarkOverride
        }
        switch self.documentAppearance {
            case .light: return false
            case .dark: return true
            case .default: return self.colorScheme == .dark
        }
    }
    
    private var floatingHasCustomBackground: Bool {
        self.hasCustomBackground || (
            self.mediaLibrary.boardAssignment(for: .butler) != nil
            && self.mediaLibrary.boardBackgroundImage(for: .butler) != nil
        )
    }
    
    private var resolvedEffectiveSurfaceColor: Color {
        if let surfaceColor {
            return surfaceColor
        }
        let isDark = self.resolvedIsDark
        if let theme = (try? ThemeManager.shared.setting(name: self.activeThemeName))
            ?? self.studioPalette.synthesizedTheme(named: self.activeThemeName)
        {
            return Color(nsColor: theme.background.color)
        }
        return self.studioPalette.tokens(for: nil, themeName: self.activeThemeName, isDark: isDark).canvasTop
    }
    
    private func resolvedThemeSurfaces(isDark: Bool) -> (pageHex: String?, canvasHex: String?) {
        let hasBg = self.floatingHasCustomBackground
        guard self.isDockedPane || hasBg else {
            return (nil, nil)
        }
        let fallbackSRGB = isDark
            ? NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)
            : NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1.0)
        let srgb = NSColor(self.resolvedEffectiveSurfaceColor).usingColorSpace(.sRGB) ?? fallbackSRGB
        let targetComponent: CGFloat = isDark ? 1.0 : 0.0
        let ratio: CGFloat = isDark ? 0.035 : 0.025
        let blended = NSColor(
            srgbRed: srgb.redComponent * (1 - ratio) + targetComponent * ratio,
            green: srgb.greenComponent * (1 - ratio) + targetComponent * ratio,
            blue: srgb.blueComponent * (1 - ratio) + targetComponent * ratio,
            alpha: 1.0
        )
        if hasBg {
            let pr = Int((srgb.redComponent * 255).rounded())
            let pg = Int((srgb.greenComponent * 255).rounded())
            let pb = Int((srgb.blueComponent * 255).rounded())
            let cr = Int((blended.redComponent * 255).rounded())
            let cg = Int((blended.greenComponent * 255).rounded())
            let cb = Int((blended.blueComponent * 255).rounded())
            return (
                "rgba(\(pr), \(pg), \(pb), 0.56)",
                "rgba(\(cr), \(cg), \(cb), 0.78)"
            )
        }
        return (StudioPaletteManager.hexString(from: srgb), StudioPaletteManager.hexString(from: blended))
    }
    
    private var activeModelID: String {
        let cfg = self.botStore.config(for: .butler)
        let custom = cfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return custom
        }
        return self.botStore.resolvedConfiguration(for: .butler).model
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
            ? (self.botStore.openCodeGoSelectableModels().profile?.displayModel ?? AIProvider.openCodeGo.defaultModel)
            : self.botStore.resolvedConfiguration(for: .butler).model
    }
    
    
    var body: some View {
        let _ = self.mediaLibrary.revision
        let _ = self.studioPalette.revision
        BeautifulAgentWebView(
            state: self.buildHostState(),
            controller: self.webController,
            callbacks: self.buildCallbacks(),
            cornerRadius: self.panelCornerRadius
        )
        .equatable()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if !self.isDockedPane && self.floatingHasCustomBackground {
                BoardBackgroundBackdropView(
                    slot: .butler,
                    baseSurface: self.resolvedEffectiveSurfaceColor,
                    isDark: self.resolvedIsDark
                )
            }
        }
        .onAppear {
            self.reloadModels()
            self.cachedRecentTasks = self.database.fetchRecentAutonomousTasks(limit: 40)
            self.cachedDocumentCandidates = self.buildDocumentMentionCandidates()
            self.consumeAnyPendingHandoff()
            self.webController.registerAsButlerPanel()
            if self.streamListenerID == nil {
                self.streamListenerID = self.butler.addStreamPatchListener { [weak webController] patch in
                    webController?.pushStreamPatch(patch)
                }
            }
            self.webController.focusComposer()
        }
        .onChange(of: self.proactiveEngine.revision) { _, _ in
            self.cachedRecentTasks = self.database.fetchRecentAutonomousTasks(limit: 40)
        }
        .onChange(of: self.butler.sessions.count) { _, _ in
            self.cachedRecentTasks = self.database.fetchRecentAutonomousTasks(limit: 40)
        }
        .onChange(of: self.database.documentsRevision) { _, _ in
            self.cachedDocumentCandidates = self.buildDocumentMentionCandidates()
        }
        .onChange(of: self.butler.activeWorkspacePath) { _, _ in
            self.cachedDocumentCandidates = self.buildDocumentMentionCandidates()
        }
        .onDisappear {
            if let id = self.streamListenerID {
                self.butler.removeStreamPatchListener(id)
                self.streamListenerID = nil
            }
        }
        .onChange(of: self.butler.pendingDraftText) { _, _ in
            self.consumeAnyPendingHandoff()
        }
        .onChange(of: self.butler.pendingQuoteExcerpt) { _, _ in
            self.consumeAnyPendingHandoff()
        }
        .onReceive(NotificationCenter.default.publisher(for: CotStickerLibraryStore.didChangeNotification)) { _ in
            self.webController.syncState(self.buildHostState(), force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: AIBotStore.customBotsDidChangeNotification)) { _ in
            self.webController.syncState(self.buildHostState(), force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: CotButlerManager.identityDidChangeNotification)) { _ in
            self.webController.syncState(self.buildHostState(), force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserProfileManager.activeProfileDidChangeNotification)) { _ in
            self.webController.syncState(self.buildHostState(), force: true)
        }
        .task {
            self.reloadModels()
            let targetProfile = self.botStore.resolvedEndpointProfile(for: .butler)
            if (try? await self.botStore.refreshGatewayModels(for: targetProfile)) != nil {
                self.reloadModels()
            }
        }
    }
    
    
    private func consumeAnyPendingHandoff() {
        let pair = self.butler.consumePendingDraftAndQuote()
        let seed = self.initialSeedPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = pair.draft?.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = pair.quote?.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if let quote, !quote.isEmpty {
            self.quotedExcerpt = quote
        }
        if let draft, !draft.isEmpty {
            self.webController.injectDraft(draft, quote: self.quotedExcerpt)
            self.webController.focusComposer()
        } else if let quote, !quote.isEmpty {
            self.webController.injectDraft("", quote: quote)
            self.webController.focusComposer()
        } else if !seed.isEmpty, self.butler.messages.isEmpty {
            self.webController.injectDraft(seed, quote: nil)
        }
    }
    
    
    /// Overlays the persisted triage outcome onto a briefing card so resolved cards stay resolved across reloads.
    private func resolvedBriefing(_ briefing: ButlerBriefingPayload?) -> ButlerBriefingPayload? {
        guard var payload = briefing else { return nil }
        guard payload.resolution == nil, let key = payload.dedupKey else { return payload }
        payload.resolution = ProactiveDailyJournalService.shared.triage(forDedupKey: key)?.resolution
        return payload
    }


    /// Overlays the live question state; a question whose daemon is gone can no longer be answered.
    private func resolvedNeedsYou(_ payload: ButlerNeedsYouPayload?) -> ButlerNeedsYouPayload? {
        guard var payload else { return nil }
        if let state = self.butler.needsYouState(for: payload.requestID) {
            payload.status = state.status
            payload.answer = state.answer
        } else if payload.status == nil {
            payload.status = "expired"
        }
        return payload
    }


    private func buildHostState() -> BeautifulAgentHostStatePayload {
        let isZh = AppLanguage.current == .simplifiedChinese
        let avatarDataURL = self.butler.resolvedAvatarDataURL(pointSize: 128)
        _ = self.database.documentsRevision
        
        let (payloadMessages, isActiveSessionStreaming) = self.buildMessagePayloads()
        
        let sessions = self.butler.sessions.map {
            BeautifulAgentSessionPayload(
                id: $0.id,
                title: $0.title,
                isPinned: $0.isPinned,
                messageCount: $0.messageCount,
                updatedAt: $0.updatedAt.timeIntervalSince1970 * 1000,
                workspaceID: $0.workspaceID,
                workspacePath: $0.workspacePath,
                workspaceName: $0.workspaceName,
                sortOrder: $0.sortOrder,
                botID: $0.botID,
                unreadCount: $0.unreadCount,
                lastMessagePreview: $0.lastMessagePreview
            )
        }
        
        let workspaces = self.butler.availableWorkspaces().map {
            BeautifulAgentWorkspacePayload(
                id: $0.id,
                path: $0.path,
                name: $0.name,
                folderPath: $0.folderPath,
                subtitle: $0.subtitle,
                isFolderBacked: $0.isFolderBacked,
                isOpenInEditor: $0.isOpenInEditor
            )
        }
        
        let availableDocuments = self.cachedDocumentCandidates
        let availableBots = self.buildBotMentionCandidates()
        
        let snap = CotAgentCoordinator.shared.lastWorkspaceSnapshot
        var contextSources: [BeautifulAgentContextSourcePayload] = [
            .init(
                key: "doc",
                name: AppLanguage.text("当前文档", en: "Active Doc"),
                desc: snap?.activeDocumentTitle ?? AppLanguage.text("带入正在编辑的文件正文", en: "Attach active document"),
                glyph: "doc",
                insertText: "@当前文档 "
            ),
            .init(
                key: "selection",
                name: AppLanguage.text("当前选区", en: "Selection"),
                desc: AppLanguage.text("带入编辑器中选中的片段", en: "Attach selected text"),
                glyph: "selection",
                insertText: "@选区 "
            ),
            .init(
                key: "watchlist",
                name: AppLanguage.text("自选行情", en: "Watchlist"),
                desc: AppLanguage.text("结合自选股池查行情与分析", en: "Include watchlist stocks"),
                glyph: "market",
                insertText: "@自选股 "
            ),
            .init(
                key: "news",
                name: AppLanguage.text("本地资讯", en: "NEWS"),
                desc: AppLanguage.text("关联最新缓存的科技与金融热点", en: "Include cached news"),
                glyph: "news",
                insertText: "@资讯 "
            ),
        ]
        if let activeTitle = snap?.activeDocumentTitle, !activeTitle.isEmpty {
            contextSources[0].desc = activeTitle
        }
        
        let slashCommands: [BeautifulAgentSlashCommandPayload] = [
            .init(key: "meeting", name: "/meeting", desc: AppLanguage.text("进入会议室召集所有 Bot 复盘汇报", en: "Convene all bots in Meeting Room"), insertText: "/meeting "),
            .init(key: "market", name: "/market", desc: AppLanguage.text("查实时股价并分析走势", en: "Lookup live stock quote"), insertText: "/market "),
            .init(key: "news", name: "/news", desc: AppLanguage.text("汇总今天最值得关注的 AI/科技热点", en: "Summarize today's news"), insertText: "/news "),
            .init(key: "memory", name: "/memory", desc: AppLanguage.text("记住我的长期偏好或习惯", en: "Save to long-term memory"), insertText: "/memory "),
            .init(key: "new", name: "/new", desc: AppLanguage.text("开启一段全新对话", en: "Start a fresh chat"), insertText: "/new"),
        ]
        
        let userDisplayName = self.userProfile.activeProfile.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let greetingName = userDisplayName.isEmpty ? self.butler.name : userDisplayName
        let isDark = self.resolvedIsDark
        let surfaces = self.resolvedThemeSurfaces(isDark: isDark)
        let homeNeedsYou = self.butler.pendingNeedsYouPayloads()
        let homeHistory: [BeautifulAgentHomeHistoryItem] = ProactiveDailyJournalService.shared.todayTips
            .prefix(12)
            .map {
                BeautifulAgentHomeHistoryItem(
                    id: $0.id,
                    category: $0.category,
                    headline: $0.headline,
                    createdAtMs: Int($0.createdAt.timeIntervalSince1970 * 1000)
                )
            }
        let _ = self.proactiveEngine.revision
        let _ = self.meetingRoom.revision
        let _ = self.stickerStore.revision
        let _ = self.botStore.customBotsRevision
        let _ = self.botStore.avatarRevision
        let _ = self.automationService.revision
        let homeAutomations: [BeautifulAgentHomeAutomationPayload] = self.automationService.automations
            .prefix(12)
            .map {
                BeautifulAgentHomeAutomationPayload(
                    id: $0.id,
                    botID: $0.botID,
                    botName: self.botStore.unifiedBot(id: $0.botID)?.name ?? $0.botID,
                    title: $0.title,
                    when: BotAutomationPlanner.triggerLabel(for: $0),
                    isPaused: $0.isPaused,
                    runCount: $0.runCount,
                    lastRunAtMs: $0.lastRunAt.map { Int($0.timeIntervalSince1970 * 1000) }
                )
            }
        let avatarRev = self.botStore.avatarRevision &+ self.botStore.customBotsRevision
        let rawUserHash = (self.userProfile.activeProfile.avatarData?.hashValue ?? 0)
            ^ self.userProfile.activeProfile.id.hashValue
        let userAvatarRev = Int(bitPattern: UInt(bitPattern: rawUserHash) & 0x7FFF_FFFF)
        let workers = self.proactiveEngine.workers
        let meetingBots = self.meetingRoom.participantRoster(botStore: self.botStore)
        let meetingSessions = self.meetingRoom.sessions.map {
            MeetingRoomSessionPayload(
                id: $0.id,
                title: $0.title,
                isPinned: $0.isPinned,
                updatedAt: $0.updatedAtMs,
                participantIDs: $0.participantIDs,
                ownerID: $0.ownerID
            )
        }
        let refreshedMeetingMessages: [MeetingRoomMessage] = self.meetingRoom.messages.map { msg in
            guard msg.role == "bot", let bid = msg.botID, !bid.isEmpty else { return msg }
            var copy = msg
            if let liveName = self.botStore.unifiedBot(id: bid)?.name, !liveName.isEmpty {
                copy.botName = liveName
            }
            copy.botAvatarURL = CotMediaSchemeHandler.botAvatarURLString(botID: bid, revision: avatarRev)
            return copy
        }
        let stickerCatalog: [BeautifulAgentStickerPayload] = self.stickerStore.stickers.map { stk in
            BeautifulAgentStickerPayload(
                id: stk.id,
                url: CotMediaSchemeHandler.stickerURLString(id: stk.id),
                category: stk.category,
                ocrText: stk.ocrText,
                meaning: stk.meaning,
                moods: stk.moods,
                tags: stk.tags,
                isFavorite: stk.isFavorite,
                isAnimated: stk.isAnimated,
                useCount: stk.useCount
            )
        }
        
        let contactSeeds: [IMContactSeed] = [
            IMContactSeed(
                id: AIBotID.butler.rawValue,
                name: self.butler.name,
                nickname: self.butler.nickname,
                handle: AIBotID.butler.handle,
                tagline: AIBotID.butler.tagline,
                accentHex: AIBotID.butler.accentHex,
                avatarURL: avatarDataURL ?? CotMediaSchemeHandler.botAvatarURLString(botID: AIBotID.butler.rawValue, revision: avatarRev),
                isCustom: false,
                isButler: true
            ),
        ] + availableBots.map { bot in
            IMContactSeed(
                id: bot.id,
                name: bot.name,
                nickname: bot.nickname,
                handle: bot.handle,
                tagline: bot.tagline,
                accentHex: bot.accentHex,
                avatarURL: bot.avatarURL,
                isCustom: bot.isCustom ?? false,
                isButler: false
            )
        }
        let contacts = IMContactListBuilder.build(sessions: self.butler.sessions, bots: contactSeeds)
        let activeBotID = self.butler.activeSession?.botID ?? AIBotID.butler.rawValue
        let activeBotName = contacts.first(where: { $0.id == activeBotID })?.name ?? self.butler.name
        let totalUnread = self.butler.totalUnreadCount
        let recentTasks = self.cachedRecentTasks
        let botActivities = self.buildBotActivities(avatarRev: avatarRev, tasks: recentTasks, activeBotID: activeBotID)
        let boardTimeline = self.buildBoardTimeline(avatarRev: avatarRev, tasks: recentTasks)
        
        return BeautifulAgentHostStatePayload(
            mode: "butler",
            isDark: isDark,
            locale: isZh ? "zh" : "en",
            botName: self.butler.name,
            botNickname: self.butler.nickname,
            botAvatarDataURL: avatarDataURL,
            piAvailable: self.piKernel.canRunRPC,
            piStatusLabel: self.piKernel.statusSummary,
            isPinnedPanel: self.isPinnedPanel.wrappedValue,
            isDockedPane: self.isDockedPane,
            showSidebar: true,
            homeNeedsYou: homeNeedsYou.isEmpty ? nil : homeNeedsYou,
            homeHistory: homeHistory.isEmpty ? nil : homeHistory,
            homeAutomations: homeAutomations.isEmpty ? nil : homeAutomations,
            sessions: sessions,
            activeSessionID: self.butler.activeSessionID,
            messages: payloadMessages,
            isStreaming: isActiveSessionStreaming,
            streamingStatusLabel: isActiveSessionStreaming && !self.butler.streamingStatusLabel.isEmpty ? self.butler.streamingStatusLabel : nil,
            errorMessage: self.butler.lastErrorMessage,
            placeholder: AppLanguage.text("发消息给 \(activeBotName)", en: "Message \(activeBotName)"),
            greetingName: greetingName,
            greetingSubtitle: nil,
            articleTitle: nil,
            articleSource: nil,
            quotedExcerpt: self.quotedExcerpt,
            availableModels: self.availableModels,
            selectedModelID: self.activeModelID,
            selectedModelTitle: self.activeModelID,
            effort: nil,
            suggestions: [],
            contextSources: contextSources,
            slashCommands: slashCommands,
            availableWorkspaces: workspaces,
            availableDocuments: availableDocuments,
            availableBots: availableBots,
            themePageHex: surfaces.pageHex,
            themeCanvasHex: surfaces.canvasHex,
            proactiveCards: nil,
            backgroundWorkers: workers,
            meetingRoomActive: self.meetingRoom.isActive,
            meetingRoomIsConvening: self.meetingRoom.isConvening,
            meetingRoomMessages: refreshedMeetingMessages,
            meetingRoomBots: meetingBots,
            meetingRoomSessions: meetingSessions,
            activeMeetingSessionID: self.meetingRoom.activeSessionID,
            stickerCatalog: stickerCatalog,
            userAvatarURL: CotMediaSchemeHandler.userAvatarURLString(revision: userAvatarRev),
            onlineStickerExpansionEnabled: OnlineStickerSearchService.isAutoExpansionEnabled,
            contacts: contacts,
            activeBotID: activeBotID,
            totalUnread: totalUnread,
            botActivities: botActivities,
            boardTimeline: boardTimeline
        )
    }
    
    
    /// Maps persisted butler messages plus the live streaming draft into host message payloads.
    private func buildMessagePayloads() -> (messages: [BeautifulAgentMessagePayload], isActiveSessionStreaming: Bool) {
        var payloadMessages: [BeautifulAgentMessagePayload] = self.butler.messages.map { msg in
            let meta = CotButlerManager.decodeMetadata(from: msg.actionsJSON)
            var chips: [BeautifulAgentToolReceipt] = meta.receipts.map {
                BeautifulAgentToolReceipt(id: $0.id, label: $0.summary, detail: nil, status: "done")
            }
            for chipLabel in meta.toolChips where !chips.contains(where: { $0.label == chipLabel }) {
                chips.append(BeautifulAgentToolReceipt(id: "tool-\(msg.id)-\(chipLabel)", label: chipLabel, detail: nil, status: "done"))
            }
            let resolvedStickerURL: String? = if let url = meta.stickerURL, !url.isEmpty {
                url
            } else if let sid = meta.stickerID, !sid.isEmpty {
                CotMediaSchemeHandler.stickerURLString(id: sid)
            } else {
                nil
            }
            return BeautifulAgentMessagePayload(
                id: msg.id,
                role: msg.role == "user" ? "user" : "assistant",
                text: msg.content,
                thinking: meta.thinking,
                thinkingDurationMs: meta.thinkingDurationMs,
                steps: meta.steps.isEmpty ? nil : meta.steps,
                toolChips: chips.isEmpty ? nil : chips,
                followUps: meta.followUps.isEmpty ? nil : meta.followUps,
                isStreaming: false,
                isError: meta.errorMessage != nil,
                quoteContext: meta.quoteContext,
                createdAt: msg.createdAt.timeIntervalSince1970 * 1000,
                attachedDocuments: meta.attachedDocuments.isEmpty ? nil : meta.attachedDocuments,
                delegatedBotID: meta.delegatedBotID,
                delegatedBotName: meta.delegatedBotName,
                delegatedModel: meta.delegatedModel,
                stickerID: meta.stickerID,
                stickerURL: resolvedStickerURL,
                stickerCaption: meta.stickerCaption,
                workReport: meta.workReport,
                briefing: self.resolvedBriefing(meta.briefing),
                needsYou: self.resolvedNeedsYou(meta.needsYou)
            )
        }
        
        let isActiveSessionStreaming = self.butler.isStreaming
            && self.butler.streamingSessionID == self.butler.activeSessionID
        if isActiveSessionStreaming, let streamID = self.butler.streamingMessageID {
            let startedAtMs = (self.butler.streamingStartedAt ?? Date()).timeIntervalSince1970 * 1000
            payloadMessages.append(BeautifulAgentMessagePayload(
                id: streamID,
                role: "assistant",
                text: self.butler.streamingDraft,
                thinking: self.butler.streamingThinking.isEmpty ? nil : self.butler.streamingThinking,
                thinkingDurationMs: nil,
                steps: self.butler.streamingSteps.isEmpty ? nil : self.butler.streamingSteps,
                toolChips: nil,
                followUps: nil,
                isStreaming: true,
                isError: false,
                quoteContext: nil,
                createdAt: startedAtMs
            ))
        }
        return (payloadMessages, isActiveSessionStreaming)
    }
    
    
    private func buildBotActivities(
        avatarRev: Int,
        tasks: [CotLocalDatabase.AutonomousTaskRow],
        activeBotID: String
    ) -> [BeautifulAgentBotActivityPayload] {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        var latestByBot: [String: CotLocalDatabase.AutonomousTaskRow] = [:]
        var todayCountByBot: [String: Int] = [:]
        for task in tasks {
            if latestByBot[task.botID] == nil {
                latestByBot[task.botID] = task
            }
            if task.createdAt >= startOfDay {
                todayCountByBot[task.botID, default: 0] += 1
            }
        }
        let runningWorkers = self.proactiveEngine.workers.filter { $0.status == "running" }
        
        return self.botStore.allUnifiedBots(includeDisabled: false).map { bot in
            let task = latestByBot[bot.id]
            let botSessions = self.butler.sessions.filter { $0.botID == bot.id }
            let liveWorker = runningWorkers.first {
                $0.id.contains(bot.id) || $0.title.localizedStandardContains(bot.name)
            }
            let meetingStatus = self.meetingRoom.botStatuses[bot.id]
            let isMeetingBusy = (meetingStatus == "thinking" || meetingStatus == "speaking")
            let isDirectBusy = self.butler.isStreaming && activeBotID == bot.id
            let isWorking = liveWorker != nil || isMeetingBusy || isDirectBusy
            
            let latestSession = botSessions
                .filter { $0.messageCount > 0 || !$0.lastMessagePreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .max { $0.updatedAt < $1.updatedAt }
            let chatPreviewRaw = (latestSession?.lastMessagePreview.isEmpty == false
                ? latestSession?.lastMessagePreview
                : latestSession?.previewText) ?? ""
            let chatPreview = chatPreviewRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasTodayTask = (todayCountByBot[bot.id] ?? 0) > 0
            let hasTodayChat = (latestSession?.updatedAt ?? .distantPast) >= startOfDay
            let status: String = isWorking ? "working" : ((hasTodayTask || hasTodayChat) ? "active" : "standby")
            
            let resolvedTitle: String? = {
                if let worker = liveWorker { return worker.title }
                if isMeetingBusy { return AppLanguage.text("群聊发言中", en: "Replying in group") }
                if isDirectBusy { return AppLanguage.text("对话回复中", en: "Replying in chat") }
                return task?.title
            }()
            let rawSummary: String? = {
                if let worker = liveWorker, let detail = worker.detail, !detail.isEmpty, detail != worker.title {
                    return detail
                }
                if let detail = task?.detail.trimmingCharacters(in: .whitespacesAndNewlines),
                   !detail.isEmpty,
                   detail != resolvedTitle,
                   detail != bot.roleLabel
                {
                    return detail
                }
                return nil
            }()
            let deliverableTitle = self.resolveBoardDeliverableTitle(
                kind: task?.deliverableType,
                targetID: task?.deliverableID,
                rawTitle: task?.deliverableTitle
            )
            let latestTimestampMs: Double? = {
                if liveWorker != nil { return Date().timeIntervalSince1970 * 1000 }
                if let taskDate = task?.createdAt { return taskDate.timeIntervalSince1970 * 1000 }
                if let sessDate = latestSession?.updatedAt { return sessDate.timeIntervalSince1970 * 1000 }
                return nil
            }()
            
            return BeautifulAgentBotActivityPayload(
                id: "act:\(bot.id)",
                botID: bot.id,
                botName: bot.name,
                botAvatarURL: CotMediaSchemeHandler.botAvatarURLString(botID: bot.id, revision: avatarRev),
                botAccentHex: bot.accentHex,
                moodLabel: bot.emotion.mood.displayLabel,
                roleLabel: bot.roleLabel,
                recentAction: resolvedTitle ?? "",
                recentDetail: rawSummary ?? "",
                updatedAtMs: latestTimestampMs,
                sessionCount: botSessions.count,
                reportedToButler: task != nil && bot.id != AIBotID.butler.rawValue,
                status: status,
                currentTaskTitle: resolvedTitle,
                currentTaskSummary: rawSummary,
                todayTaskCount: todayCountByBot[bot.id] ?? 0,
                deliverableKind: task?.deliverableType.isEmpty == false ? task?.deliverableType : nil,
                deliverableTargetID: task?.deliverableID.isEmpty == false ? task?.deliverableID : nil,
                deliverableTitle: deliverableTitle,
                lastChatPreview: chatPreview.isEmpty ? nil : chatPreview
            )
        }
    }
    
    
    private func buildBoardTimeline(
        avatarRev: Int,
        tasks: [CotLocalDatabase.AutonomousTaskRow]
    ) -> [BeautifulAgentBoardTimelineEventPayload] {
        let botsByID = Dictionary(
            uniqueKeysWithValues: self.botStore.allUnifiedBots(includeDisabled: true).map { ($0.id, $0) }
        )
        var events: [BeautifulAgentBoardTimelineEventPayload] = []
        
        for worker in self.proactiveEngine.workers where worker.status == "running" {
            let matchedBot = botsByID.values.first {
                worker.id.contains($0.id) || worker.title.localizedStandardContains($0.name)
            }
            let botID = matchedBot?.id ?? AIBotID.butler.rawValue
            let botName = matchedBot?.name ?? self.butler.name
            let accent = matchedBot?.accentHex ?? AIBotID.butler.accentHex
            let detail = worker.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
            events.append(BeautifulAgentBoardTimelineEventPayload(
                id: "w:\(worker.id)",
                botID: botID,
                botName: botName,
                botAvatarURL: CotMediaSchemeHandler.botAvatarURLString(botID: botID, revision: avatarRev),
                botAccentHex: accent,
                status: "running",
                title: worker.title,
                detail: (detail?.isEmpty == false && detail != worker.title) ? detail : nil,
                deliverableKind: nil,
                deliverableTargetID: nil,
                deliverableTitle: nil,
                timestampMs: worker.updatedAtMs
            ))
        }
        
        for task in tasks.prefix(12) {
            let bot = botsByID[task.botID]
            let botName = bot?.name ?? task.botID
            let accent = bot?.accentHex ?? AIBotID.butler.accentHex
            let cleanDetail = task.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            let deliverableTitle = self.resolveBoardDeliverableTitle(
                kind: task.deliverableType,
                targetID: task.deliverableID,
                rawTitle: task.deliverableTitle
            )
            events.append(BeautifulAgentBoardTimelineEventPayload(
                id: "t:\(task.id)",
                botID: task.botID,
                botName: botName,
                botAvatarURL: CotMediaSchemeHandler.botAvatarURLString(botID: task.botID, revision: avatarRev),
                botAccentHex: accent,
                status: DelegatedTaskStateMachine.boardStatus(forRowStatus: task.status),
                title: task.title,
                detail: (!cleanDetail.isEmpty && cleanDetail != task.title) ? cleanDetail : nil,
                deliverableKind: task.deliverableType.isEmpty ? nil : task.deliverableType,
                deliverableTargetID: task.deliverableID.isEmpty ? nil : task.deliverableID,
                deliverableTitle: deliverableTitle,
                timestampMs: task.createdAt.timeIntervalSince1970 * 1000
            ))
        }
        
        return Array(events.sorted { $0.timestampMs > $1.timestampMs }.prefix(12))
    }
    
    
    private func resolveBoardDeliverableTitle(
        kind: String?,
        targetID: String?,
        rawTitle: String?
    ) -> String? {
        let clean = (rawTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if kind == "document" {
            let matchedDoc = self.database.documents.first { $0.id == targetID || $0.title == clean }
            return DocumentReportTitleResolver.reportLabel(
                title: clean,
                content: matchedDoc?.content ?? "",
                hasFilePath: matchedDoc?.filePath != nil
            )
        }
        return clean
    }
    
    
    private func buildDocumentMentionCandidates() -> [BeautifulAgentDocumentMentionPayload] {
        var result: [BeautifulAgentDocumentMentionPayload] = []
        var seenPaths: Set<String> = []
        var seenIDs: Set<String> = []
        
        // 1. Live open editor tabs
        for openDoc in CotAgentCoordinator.shared.openEditorDocuments(maxContentChars: 120) {
            if let fp = openDoc.filePath { seenPaths.insert(fp) }
            guard seenIDs.insert(openDoc.id).inserted else { continue }
            let desc = openDoc.isActive
                ? AppLanguage.text("当前正在编辑", en: "Active tab")
                : AppLanguage.text("已打开标签页", en: "Open tab")
            result.append(BeautifulAgentDocumentMentionPayload(
                id: openDoc.id,
                title: openDoc.title,
                desc: desc,
                sourceKind: "open_tab",
                filePath: openDoc.filePath,
                isActive: openDoc.isActive
            ))
        }
        
        // 2. Files in active session's bound workspace folder
        if let wsPath = self.butler.activeWorkspacePath, !wsPath.isEmpty {
            let wsURL = URL(filePath: wsPath)
            let wsName = wsURL.lastPathComponent
            for file in CotAgentCoordinator.listWorkspaceFiles(at: wsURL, limit: 28) {
                guard !seenPaths.contains(file.fullPath) else { continue }
                seenPaths.insert(file.fullPath)
                let id = "ws:\(file.fullPath)"
                guard seenIDs.insert(id).inserted else { continue }
                result.append(BeautifulAgentDocumentMentionPayload(
                    id: id,
                    title: file.title,
                    desc: "\(wsName)/\(file.relativePath)",
                    sourceKind: "workspace_file",
                    filePath: file.fullPath,
                    isActive: false
                ))
            }
        }
        
        // 3. Stored Document Center documents
        for doc in self.database.documents where doc.deletedAt == nil {
            if result.count >= 64 { break }
            if let fp = doc.filePath, !fp.isEmpty, seenPaths.contains(fp) { continue }
            let id = "doc:\(doc.id)"
            guard seenIDs.insert(id).inserted else { continue }
            let desc = doc.groupName.isEmpty
                ? AppLanguage.text("文档库", en: "Document Library")
                : doc.groupName
            result.append(BeautifulAgentDocumentMentionPayload(
                id: id,
                title: doc.title,
                desc: desc,
                sourceKind: "stored_doc",
                filePath: doc.filePath,
                isActive: false
            ))
        }
        
        // 4. Recent weekly reports
        for rep in self.database.weeklyReports.prefix(8) {
            let id = "report:\(rep.id)"
            guard seenIDs.insert(id).inserted else { continue }
            result.append(BeautifulAgentDocumentMentionPayload(
                id: id,
                title: rep.title,
                desc: AppLanguage.text("周报 · \(rep.periodLabel)", en: "Report · \(rep.periodLabel)"),
                sourceKind: "weekly_report",
                filePath: rep.sourcePath,
                isActive: false
            ))
        }
        
        return result
    }
    
    
    private func buildBotMentionCandidates() -> [BeautifulAgentBotMentionPayload] {
        let avatarRev = self.botStore.avatarRevision &+ self.botStore.customBotsRevision
        var list: [BeautifulAgentBotMentionPayload] = []
        // Put user-created custom Bots first so newly added Bots immediately surface in @ menus
        for custom in self.botStore.customBots where custom.isEnabled {
            let trimmedPersona = custom.personaPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            list.append(BeautifulAgentBotMentionPayload(
                id: custom.id,
                name: custom.name,
                nickname: custom.nickname,
                handle: custom.handle,
                tagline: trimmedPersona.isEmpty ? "" : String(trimmedPersona.prefix(28)),
                accentHex: custom.accentHex,
                model: custom.modelOverride.isEmpty ? nil : custom.modelOverride,
                avatarURL: CotMediaSchemeHandler.botAvatarURLString(botID: custom.id, revision: avatarRev),
                isCustom: true
            ))
        }
        let delegatable: [AIBotID] = [
            .translate,
            .summarize,
            .explain,
            .weeklyReport,
            .interactiveChart,
            .organizeAndMerge,
            .ocrPolish,
            .readingCompanion,
            .persona,
        ]
        for botID in delegatable {
            let cfg = self.botStore.config(for: botID)
            guard cfg.isEnabled else { continue }
            let resolvedModel = cfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            list.append(BeautifulAgentBotMentionPayload(
                id: botID.rawValue,
                name: self.botStore.resolvedName(for: botID),
                nickname: self.botStore.resolvedNickname(for: botID),
                handle: botID.handle,
                tagline: botID.tagline,
                accentHex: botID.accentHex,
                model: resolvedModel.isEmpty ? nil : resolvedModel,
                avatarURL: CotMediaSchemeHandler.botAvatarURLString(botID: botID.rawValue, revision: avatarRev),
                isCustom: false
            ))
        }
        return list
    }
    
    
    private func presentWorkspaceFolderPicker(sessionID: String, createNewSession: Bool, workspaceID: String? = nil) {
        self.onSetSuppressDismiss?(true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = AppLanguage.text("关联文件夹", en: "Link Folder")
        panel.message = AppLanguage.text("可选：为该工作区关联一个本地文件夹（不选也可作为纯逻辑工作区使用）", en: "Optional: link a local folder to this workspace")
        if let existing = self.butler.activeWorkspacePath, FileManager.default.fileExists(atPath: existing) {
            panel.directoryURL = URL(filePath: existing)
        } else if let activeDir = CotAgentCoordinator.shared.activeWorkingDirectoryURL() {
            panel.directoryURL = activeDir
        }
        let response = panel.runModal()
        self.onSetSuppressDismiss?(false)
        guard response == .OK, let selectedURL = panel.url else { return }
        let path = selectedURL.standardizedFileURL.path(percentEncoded: false)
        if let workspaceID, !workspaceID.isEmpty {
            self.butler.updateWorkspaceFolder(workspaceID, folderPath: path)
        } else if createNewSession {
            self.butler.startNewSession(workspacePath: path)
        } else {
            let targetSessionID = sessionID.isEmpty ? self.butler.activeSessionID : sessionID
            if let existingWSID = self.butler.sessions.first(where: { $0.id == targetSessionID })?.workspaceID {
                self.butler.updateWorkspaceFolder(existingWSID, folderPath: path)
            } else {
                self.butler.setSessionWorkspace(targetSessionID, workspacePath: path)
            }
        }
        self.webController.focusComposer()
    }
    
    
    private func buildCallbacks() -> BeautifulAgentWebActionCallbacks {
        var cb = BeautifulAgentWebActionCallbacks()
        // Keep the shared send handler outside `cb` so `cb.onSend` does not capture
        // the mutable `cb` struct by reference box (which creates a retain cycle and
        // causes infinite recursion in SwiftUI's AG::LayoutDescriptor::compare_heap_objects).
        let handleSendRichWithSticker = self.makeSendHandler()
        cb.onSendRichWithSticker = handleSendRichWithSticker
        cb.onSendRich = { prompt, quote, attachedDocs, delegatedBotID in
            handleSendRichWithSticker(prompt, quote, attachedDocs, delegatedBotID, nil)
        }
        cb.onSend = { prompt, quote in
            handleSendRichWithSticker(prompt, quote, [], nil, nil)
        }
        cb.onAbort = {
            self.butler.abortStreaming()
        }
        cb.onRetry = {
            self.butler.retryLastMessage()
        }
        cb.onClearChat = {
            self.butler.clearCurrentSession()
        }
        cb.onClearQuote = {
            self.quotedExcerpt = nil
        }
        cb.onSelectModel = { model in
            var cfg = self.botStore.config(for: .butler)
            if let epStr = model.endpointID, let uuid = UUID(uuidString: epStr) {
                cfg.endpointID = uuid
            }
            cfg.modelOverride = model.modelID
            self.botStore.updateConfig(cfg, for: .butler)
            _ = try? PiKernelManager.shared.syncWorkspace()
        }
        cb.onNewSession = {
            self.meetingRoom.setActive(false)
            self.butler.startNewSession(workspaceID: self.butler.activeWorkspaceID, workspacePath: self.butler.activeWorkspacePath)
        }
        cb.onNewSessionInWorkspace = { wsPath in
            self.meetingRoom.setActive(false)
            self.butler.startNewSession(workspacePath: wsPath)
        }
        cb.onNewSessionInWorkspaceTarget = { wsID, wsPath in
            self.meetingRoom.setActive(false)
            self.butler.startNewSession(workspaceID: wsID, workspacePath: wsPath)
        }
        cb.onSelectSession = { id in
            self.meetingRoom.setActive(false)
            self.butler.selectSession(id)
        }
        cb.onDeleteSession = { id in
            self.butler.deleteSession(id)
        }
        cb.onRenameSession = { id, title in
            self.butler.renameSession(id, to: title)
        }
        cb.onTogglePinSession = { id in
            self.butler.togglePinSession(id)
        }
        cb.onSetSessionWorkspace = { sessionID, wsPath in
            self.butler.setSessionWorkspace(sessionID, workspacePath: wsPath)
        }
        cb.onSetSessionWorkspaceTarget = { sessionID, wsID, wsPath in
            if let wsID, !wsID.isEmpty {
                self.butler.setSessionWorkspace(sessionID, workspaceID: wsID)
            } else if let wsPath, !wsPath.isEmpty {
                self.butler.setSessionWorkspace(sessionID, workspacePath: wsPath)
            } else {
                self.butler.setSessionWorkspace(sessionID, workspaceID: nil)
            }
        }
        cb.onChooseWorkspaceFolder = { sessionID, createNew in
            self.presentWorkspaceFolderPicker(sessionID: sessionID, createNewSession: createNew)
        }
        cb.onCreateWorkspace = { name, folderPath, startSession, assignSessionID in
            _ = self.butler.createWorkspace(
                name: name,
                folderPath: folderPath,
                startSession: startSession,
                assignSessionID: assignSessionID
            )
            self.webController.focusComposer()
        }
        cb.onRenameWorkspace = { id, name in
            self.butler.renameWorkspace(id, to: name)
        }
        cb.onDeleteWorkspace = { id in
            self.butler.deleteWorkspace(id)
        }
        cb.onUpdateWorkspaceFolder = { id, folderPath in
            self.butler.updateWorkspaceFolder(id, folderPath: folderPath)
        }
        cb.onChooseWorkspaceFolderForWorkspace = { wsID in
            self.presentWorkspaceFolderPicker(sessionID: self.butler.activeSessionID, createNewSession: false, workspaceID: wsID)
        }
        cb.onReorderWorkspaces = { orderedIDs in
            self.butler.reorderWorkspaces(orderedIDs)
        }
        cb.onMoveSession = { sessionID, targetWSID, orderedIDs, isPinned in
            self.butler.moveSession(sessionID, toWorkspaceID: targetWSID, orderedSessionIDs: orderedIDs, isPinned: isPinned)
        }
        cb.onInsertToEditor = { text in
            CotAgentCoordinator.shared.insertTextIntoActiveEditor(text)
        }
        cb.onOpenNewDocument = { text in
            let firstLine = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#* >\t ")) }
                .first { !$0.isEmpty } ?? AppLanguage.text("总管笔记", en: "Butler Note")
            CotAgentCoordinator.shared.openNewMarkdownDocument(
                title: String(firstLine.prefix(24)),
                content: text,
                splitRight: true
            )
        }
        cb.onOpenSettings = { target in
            if !self.isDockedPane {
                self.onDismiss()
            }
            if target == "ai" {
                (NSApp.delegate as? AppDelegate)?.showAIPreferences(nil)
            } else {
                (NSApp.delegate as? AppDelegate)?.openBotSettings(selecting: .butler)
            }
        }
        cb.onTogglePinPanel = {
            self.isPinnedPanel.wrappedValue.toggle()
            self.webController.syncState(self.buildHostState(), force: true)
        }
        cb.onDockToPane = {
            self.onDockToPane?()
        }
        cb.onDismissPanel = {
            self.onDismiss()
        }
        cb.onDismissProactiveCard = { id in
            self.proactiveEngine.dismissCard(id: id)
        }
        cb.onOpenWorkerAction = { board, query in
            let splitRight = !self.isDockedPane
            Task {
                _ = await CotAgentCoordinator.shared.execute([
                    CotAgentAction(type: "open_board", board: board, query: query, splitRight: splitRight),
                ])
            }
        }
        cb.onDismissWorker = { id in
            self.proactiveEngine.dismissWorker(id: id)
        }
        self.installMeetingRoomCallbacks(into: &cb)
        self.installStickerAndBotCallbacks(into: &cb)
        cb.onOpenDirectChat = { botID in
            self.meetingRoom.setActive(false)
            _ = self.butler.openDirectChat(botID: botID)
            self.webController.focusComposer()
        }
        cb.onNewTopic = {
            self.meetingRoom.setActive(false)
            self.butler.startNewTopic()
            self.webController.focusComposer()
        }
        cb.onNewBotSession = { botID in
            self.meetingRoom.setActive(false)
            _ = self.butler.startNewSession(forBotID: botID)
            self.webController.focusComposer()
        }
        cb.onCreateGroupSession = { title, participantIDs in
            _ = self.meetingRoom.createSession(
                title: title,
                participantIDs: participantIDs,
                ownerID: "user",
                botStore: self.botStore
            )
            self.webController.focusComposer()
        }
        cb.onDissolveMeetingSession = { sessionID in
            self.meetingRoom.dissolveSession(sessionID)
        }
        cb.onDeleteBotHistory = { botID in
            self.butler.deleteBotChats(botID: botID)
        }
        cb.onOpenDeliverable = { kind, targetID, title in
            if !self.isDockedPane {
                self.onDismiss()
            }
            _ = CotAgentCoordinator.shared.openDeliverable(kind: kind, targetID: targetID, title: title)
        }
        cb.onRunAutonomousPatrol = {
            Task { @MainActor in
                _ = await CotAutonomousAgentEngine.shared.runProactivePatrol(manual: true)
            }
        }
        cb.onBriefingAction = { action in
            self.handleBriefingAction(action)
        }
        cb.onNeedsYouAnswer = { requestID, value, cancelled in
            Task { @MainActor in
                await self.butler.answerNeedsYou(requestID: requestID, value: value, cancelled: cancelled)
                self.webController.syncState(self.buildHostState(), force: true)
            }
        }
        return cb
    }


    /// Builds the shared rich-send handler so `buildCallbacks` never captures the mutable callback struct.
    private func makeSendHandler() -> (String, String, [ButlerDocumentAttachment], String?, String?) -> Void {
        return { prompt, quote, attachedDocs, delegatedBotID, stickerID in
            let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "/new" {
                self.meetingRoom.setActive(false)
                self.butler.startNewSession(workspaceID: self.butler.activeWorkspaceID, workspacePath: self.butler.activeWorkspacePath)
                return
            }
            if MeetingRoomRouter.isMeetingTriggerInButlerChat(trimmed) {
                let agenda = trimmed.hasPrefix("/meeting")
                    ? String(trimmed.dropFirst("/meeting".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    : trimmed
                self.meetingRoom.setActive(true)
                let finalAgenda = agenda.isEmpty ? AppLanguage.text("汇总一下今天的信息", en: "Summarize today's updates") : agenda
                Task {
                    await self.meetingRoom.submitPrompt(finalAgenda, stickerID: stickerID, explicitBotID: delegatedBotID)
                }
                return
            }
            let effectiveQuote = quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? self.quotedExcerpt
                : quote
            self.quotedExcerpt = nil
            
            var contextSources: [String] = []
            if trimmed.contains("@当前文档") || trimmed.contains("@Active Doc") { contextSources.append("doc") }
            if trimmed.contains("@选区") || trimmed.contains("@Selection") { contextSources.append("selection") }
            if trimmed.contains("@自选股") || trimmed.contains("@Watchlist") { contextSources.append("watchlist") }
            if trimmed.contains("@资讯") || trimmed.contains("@NEWS") { contextSources.append("news") }
            
            var resolvedPrompt = trimmed
            if resolvedPrompt.hasPrefix("/market ") {
                let target = String(resolvedPrompt.dropFirst("/market ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                resolvedPrompt = "帮我查询 \(target) 的实时行情、涨跌幅和近期K线走势，并给出简明分析。"
            } else if resolvedPrompt.hasPrefix("/news ") {
                let topic = String(resolvedPrompt.dropFirst("/news ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                resolvedPrompt = "帮我检索并总结关于「\(topic)」的最新资讯热点。"
            } else if resolvedPrompt.hasPrefix("/note ") {
                let topic = String(resolvedPrompt.dropFirst("/note ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                resolvedPrompt = "请帮我把「\(topic)」整理成结构清晰的 Markdown 笔记，并用 open_document 在编辑器新建文档。"
            } else if resolvedPrompt.hasPrefix("/memory ") {
                let mem = String(resolvedPrompt.dropFirst("/memory ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                resolvedPrompt = "请帮我记住这件事并存入我的长期记忆：\(mem)"
            }
            
            Task {
                await self.butler.sendMessage(
                    resolvedPrompt,
                    quote: effectiveQuote,
                    contextSources: contextSources,
                    attachedDocuments: attachedDocs,
                    delegatedBotID: delegatedBotID,
                    stickerID: stickerID
                )
            }
        }
    }
    
    
    /// Installs the Meeting Room callbacks on the shared callback struct.
    private func installMeetingRoomCallbacks(into cb: inout BeautifulAgentWebActionCallbacks) {
        cb.onToggleMeetingRoom = { active in
            self.meetingRoom.setActive(active)
        }
        cb.onSendMeetingPrompt = { prompt, botID in
            self.meetingRoom.setActive(true)
            Task {
                await self.meetingRoom.submitPrompt(prompt, explicitBotID: botID)
            }
        }
        cb.onSendMeetingPromptRich = { prompt, stickerID, botID in
            self.meetingRoom.setActive(true)
            Task {
                await self.meetingRoom.submitPrompt(prompt, stickerID: stickerID, explicitBotID: botID)
            }
        }
        cb.onClearMeetingRoom = {
            self.meetingRoom.clearMeeting()
        }
        cb.onAbortMeetingRoom = {
            self.meetingRoom.abortMeeting()
        }
        cb.onNewMeetingSession = {
            _ = self.meetingRoom.createSession()
        }
        cb.onSelectMeetingSession = { id in
            self.meetingRoom.selectSession(id)
        }
        cb.onRenameMeetingSession = { id, title in
            self.meetingRoom.renameSession(id, title: title)
        }
        cb.onDeleteMeetingSession = { id in
            self.meetingRoom.deleteSession(id)
        }
        cb.onTogglePinMeetingSession = { id in
            self.meetingRoom.togglePinSession(id)
        }
        cb.onToggleMeetingParticipant = { botID in
            self.meetingRoom.toggleParticipant(botID)
        }
    }
    
    
    /// Installs the sticker library and bot-settings callbacks on the shared callback struct.
    private func installStickerAndBotCallbacks(into cb: inout BeautifulAgentWebActionCallbacks) {
        cb.onUploadSticker = {
            self.onSetSuppressDismiss?(true)
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image, .png, .jpeg, .gif, .webP, .heic]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            let response = panel.runModal()
            self.onSetSuppressDismiss?(false)
            if response == .OK, !panel.urls.isEmpty {
                let urls = panel.urls
                Task { @MainActor in
                    _ = await CotStickerLibraryStore.shared.importFiles(urls, defaultCategory: "custom")
                }
            }
        }
        cb.onToggleFavoriteSticker = { id in
            CotStickerLibraryStore.shared.toggleFavorite(id: id)
        }
        cb.onSearchOnlineStickers = { query in
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return }
            Task {
                let results = await OnlineStickerSearchService.search(query: q, limitPerSource: 3)
                for candidate in results.prefix(3) {
                    _ = await OnlineStickerSearchService.downloadAndImport(candidate: candidate)
                }
            }
        }
        cb.onOpenCreateBotSheet = {
            if !self.isDockedPane {
                self.onDismiss()
            }
            (NSApp.delegate as? AppDelegate)?.openCreateCustomBotSettings()
        }
        cb.onOpenBotConfig = { targetID in
            if !self.isDockedPane {
                self.onDismiss()
            }
            if targetID == "user" {
                (NSApp.delegate as? AppDelegate)?.openUserProfileSettings()
            } else {
                (NSApp.delegate as? AppDelegate)?.openBotConfig(idString: targetID)
            }
        }
        cb.onRefreshStickers = {
            self.stickerStore.syncWithDiskAndDatabase()
            self.webController.syncState(self.buildHostState(), force: true)
        }
    }
    
    
    /// Executes one briefing card action: triage is persisted in the journal ledger, navigation reuses existing coordinators.
    private func handleBriefingAction(_ action: BeautifulAgentBriefingActionPayload) {
        let journal = ProactiveDailyJournalService.shared
        let headline = (action.headline ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = (action.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceTitle = (action.sourceTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        switch action.kind {
            case "open":
                let docID = (action.sourceDocumentId ?? action.payload ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !docID.isEmpty else { return }
                if !self.openStoredDocumentInEditor(id: docID) {
                    _ = CotAgentCoordinator.shared.openDeliverable(kind: "document", targetID: docID, title: sourceTitle)
                }

            case "report":
                journal.openTodayJournalWindow()

            case "note":
                var lines: [String] = []
                if !headline.isEmpty { lines.append(headline) }
                if !body.isEmpty { lines.append(body) }
                if !sourceTitle.isEmpty { lines.append(sourceTitle) }
                let content = lines.joined(separator: "\n\n")
                guard !content.isEmpty else { return }
                CotAgentCoordinator.shared.openNewMarkdownDocument(
                    title: String((headline.isEmpty ? sourceTitle : headline).prefix(24)),
                    content: content,
                    splitRight: true
                )

            case "board":
                let board = (action.payload ?? "market").trimmingCharacters(in: .whitespacesAndNewlines)
                let splitRight = !self.isDockedPane
                Task {
                    _ = await CotAgentCoordinator.shared.execute([
                        CotAgentAction(type: "open_board", board: board, query: nil, splitRight: splitRight),
                    ])
                }

            case "follow":
                if let dedupKey = action.dedupKey {
                    journal.resolveTip(dedupKey: dedupKey, resolution: "followed")
                }
                guard !headline.isEmpty else { return }
                Task {
                    await self.butler.sendMessage(
                        "跟进：\(headline)",
                        quote: nil,
                        contextSources: [],
                        attachedDocuments: [],
                        delegatedBotID: nil,
                        stickerID: nil
                    )
                }

            case "later", "done":
                if let dedupKey = action.dedupKey {
                    journal.resolveTip(dedupKey: dedupKey, resolution: action.kind)
                }

            default:
                return
        }

        self.webController.syncState(self.buildHostState(), force: true)
    }


    /// Opens a stored document in the active editor window; returns `false` when no window or record resolves.
    private func openStoredDocumentInEditor(id: String) -> Bool {
        guard let record = self.database.fetchDocumentRecord(id: id, filePath: nil) else { return false }
        let controller = (NSApp.mainWindow?.windowController as? DocumentWindowController)
            ?? NSApp.orderedWindows.compactMap { $0.windowController as? DocumentWindowController }.first
        guard let windowController = controller,
              let docVC = windowController.workspaceContentViewController?.documentViewController
                ?? windowController.documentViewController
        else { return false }
        docVC.openStoredDocumentRecord(record)
        windowController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
    
    
    private func reloadModels() {
        let groups = self.botStore.selectableGatewayGroups()
        let showGatewayLabel = groups.count > 1
        var list: [BeautifulAgentModelPayload] = []
        for group in groups {
            let endpointID = group.profile.id.uuidString
            let gatewaySuffix = showGatewayLabel ? group.title : nil
            list.append(contentsOf: Self.mapModels(group.models, endpointID: endpointID, gatewayLabel: gatewaySuffix))
        }
        self.availableModels = list
    }
    
    
    private static func mapModels(
        _ ids: [String],
        endpointID: String?,
        gatewayLabel: String? = nil
    ) -> [BeautifulAgentModelPayload] {
        ids.map { mid in
            let lower = mid.lowercased()
            let isFlagship = lower.contains("opus") || lower.contains("gpt-5") || lower.contains("glm-5") || lower.contains("deepseek-v4") || lower.contains("gemini-2.5-pro")
            let tierTag: String? = if lower.contains("flash") || lower.contains("haiku") || lower.contains("mini") {
                AppLanguage.text("快推", en: "Fast")
            } else if lower.contains("opus") || lower.contains("pro") || lower.contains("reasoner") {
                AppLanguage.text("深度", en: "Deep")
            } else if lower.contains("glm-5") || lower.contains("sonnet") || lower.contains("gpt-5") {
                AppLanguage.text("主力", en: "Flagship")
            } else {
                nil
            }
            let combinedTag: String? = switch (gatewayLabel, tierTag) {
                case let (gw?, tier?): "\(gw) · \(tier)"
                case let (gw?, nil): gw
                case let (nil, tier?): tier
                case (nil, nil): nil
            }
            return BeautifulAgentModelPayload(
                id: "\(endpointID ?? "default"):\(mid)",
                modelID: mid,
                title: mid,
                endpointID: endpointID,
                tag: combinedTag,
                isFlagship: isFlagship
            )
        }
    }
}


// MARK: - Memory History Window

/// The recorded `MEMORY.md` changes of one bot, newest first, with the one change the app can still undo.
private struct BotMemoryHistoryView: View {

    @State private var botID: AIBotID = .butler
    @State private var rows: [BotMemoryHistory.Row] = []


    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: self.$botID) {
                ForEach(AIBotID.allCases) { bot in
                    Text(bot.displayName).tag(bot)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if self.rows.isEmpty {
                Text(AppLanguage.text("暂无记忆改动", en: "No memory changes yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(self.rows) { row in
                    BotMemoryHistoryRowView(row: row) { self.undo() }
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 420, minHeight: 320)
        .task { self.reload() }
        .onChange(of: self.botID) { _, _ in self.reload() }
    }


    private func reload() {
        self.rows = CotMemoryStore.shared.memoryHistoryRows(for: self.botID)
    }


    private func undo() {
        _ = CotMemoryStore.shared.undoLastMemoryChange(for: self.botID)
        self.reload()
    }
}


/// One recorded change: when it happened, who made it, how many facts moved, and whether it is still undoable.
private struct BotMemoryHistoryRowView: View {

    let row: BotMemoryHistory.Row
    let onUndo: () -> Void


    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(self.row.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12))
                    .monospacedDigit()
                Text(self.row.author)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text("+\(self.row.addedCount)  −\(self.row.removedCount)")
                .font(.system(size: 12))
                .monospacedDigit()

            if self.row.undoneAt != nil {
                Text(AppLanguage.text("已撤销", en: "Undone"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else if self.row.canUndo {
                Button(AppLanguage.text("撤销", en: "Undo")) { self.onUndo() }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 3)
    }
}
