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
    private var automationFormWindow: NSWindow?
    private var policyCalibrationWindow: NSWindow?
    private var delegatedTasksWindow: NSWindow?
    private var automationsWindow: NSWindow?
    private var panelMoveObserver: (any NSObjectProtocol)?
    private var idleUnloadTask: Task<Void, Never>?
    private var memoryPressureToken: UUID?
    
    /// Exposed for memory-governance tests: true only while a live floating panel (and its WebView) is allocated.
    var hasAllocatedFloatingPanel: Bool { self.panel != nil }
    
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
        self.memoryPressureToken = MemoryPressureCoordinator.shared.register { [weak self] in
            Task { @MainActor [weak self] in
                self?.unloadFloatingPanelIfHidden()
            }
        }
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
        self.idleUnloadTask?.cancel()
        if let memoryPressureToken {
            MemoryPressureCoordinator.shared.unregister(memoryPressureToken)
        }
        if let identityObserver {
            NotificationCenter.default.removeObserver(identityObserver)
        }
        if let openHubObserver {
            NotificationCenter.default.removeObserver(openHubObserver)
        }
        ButlerToolbarTipBubbleController.shared.unregisterAnchor(self)
        self.destroyFloatingPanel()
    }
    
    
    var isFloatingChatVisible: Bool {
        self.panel?.isVisible == true
    }
    
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.window != nil {
            ButlerToolbarTipBubbleController.shared.registerAnchor(self)
        } else {
            ButlerToolbarTipBubbleController.shared.unregisterAnchor(self)
            self.unloadFloatingPanelIfHidden()
        }
    }
    
    
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        
        let openJournal = NSMenuItem(
            title: AppLanguage.text("今日随记", en: "Today's Journal"),
            action: #selector(self.openTodayJournal(_:)),
            keyEquivalent: ""
        )
        openJournal.target = self
        menu.addItem(openJournal)
        
        let openMemory = NSMenuItem(
            title: AppLanguage.text("打开记忆 (MEMORY.md)", en: "Open MEMORY.md"),
            action: #selector(self.openMemoryDocument(_:)),
            keyEquivalent: ""
        )
        openMemory.target = self
        menu.addItem(openMemory)
        
        let newAutomation = NSMenuItem(
            title: AppLanguage.text("新建自动化…", en: "New Automation…"),
            action: #selector(self.openNewAutomation(_:)),
            keyEquivalent: ""
        )
        newAutomation.target = self
        menu.addItem(newAutomation)
        
        menu.addItem(.separator())
        
        let toggleItem = NSMenuItem(
            title: AppLanguage.text("主动提醒气泡", en: "Proactive Tip Bubbles"),
            action: #selector(self.toggleProactiveTips(_:)),
            keyEquivalent: ""
        )
        toggleItem.target = self
        toggleItem.state = ProactiveDailyJournalService.shared.tipsEnabled ? .on : .off
        menu.addItem(toggleItem)
        
        // Progressive disclosure: rare maintenance & diagnostic controls live under one 1-level submenu.
        let moreSubmenu = NSMenu()
        
        let openSoul = NSMenuItem(
            title: AppLanguage.text("打开人格 (SOUL.md)", en: "Open SOUL.md"),
            action: #selector(self.openSoulDocument(_:)),
            keyEquivalent: ""
        )
        openSoul.target = self
        moreSubmenu.addItem(openSoul)
        
        let undoMemory = NSMenuItem(
            title: AppLanguage.text("撤销上次记忆改动", en: "Undo Last Memory Change"),
            action: #selector(self.undoMemoryChange(_:)),
            keyEquivalent: ""
        )
        undoMemory.target = self
        moreSubmenu.addItem(undoMemory)
        
        let memoryHistory = NSMenuItem(
            title: AppLanguage.text("记忆历史…", en: "Memory History…"),
            action: #selector(self.openMemoryHistory(_:)),
            keyEquivalent: ""
        )
        memoryHistory.target = self
        moreSubmenu.addItem(memoryHistory)
        
        moreSubmenu.addItem(.separator())
        
        let automations = NSMenuItem(
            title: AppLanguage.text("管理自动化…", en: "Automations…"),
            action: #selector(self.openAutomations(_:)),
            keyEquivalent: ""
        )
        automations.target = self
        moreSubmenu.addItem(automations)
        
        let calibrate = NSMenuItem(
            title: AppLanguage.text("策略校准…", en: "Calibrate Policies…"),
            action: #selector(self.openPolicyCalibration(_:)),
            keyEquivalent: ""
        )
        calibrate.target = self
        moreSubmenu.addItem(calibrate)
        
        let delegatedTasks = NSMenuItem(
            title: AppLanguage.text("委派任务…", en: "Delegated Tasks…"),
            action: #selector(self.openDelegatedTasks(_:)),
            keyEquivalent: ""
        )
        delegatedTasks.target = self
        moreSubmenu.addItem(delegatedTasks)
        
        let recordTip = NSMenuItem(
            title: AppLanguage.text("立即测试主动提醒", en: "Show Proactive Tip Now"),
            action: #selector(self.triggerProactiveTipNow(_:)),
            keyEquivalent: ""
        )
        recordTip.target = self
        moreSubmenu.addItem(recordTip)
        
        moreSubmenu.addItem(.separator())
        
        let botsSettingsItem = NSMenuItem(
            title: AppLanguage.text("Bots 设置…", en: "Bots Settings…"),
            action: #selector(self.openBotsSettings(_:)),
            keyEquivalent: ""
        )
        botsSettingsItem.target = self
        moreSubmenu.addItem(botsSettingsItem)
        
        let moreRoot = NSMenuItem(
            title: AppLanguage.text("更多与维护", en: "More & Maintenance"),
            action: nil,
            keyEquivalent: ""
        )
        moreRoot.submenu = moreSubmenu
        menu.addItem(moreRoot)
        
        menu.addItem(.separator())
        
        let aiSettingsItem = NSMenuItem(
            title: AppLanguage.text("API 网关设置…", en: "API Gateway Settings…"),
            action: #selector(AppDelegate.showAIPreferences(_:)),
            keyEquivalent: ""
        )
        aiSettingsItem.target = NSApp.delegate
        menu.addItem(aiSettingsItem)
        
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
    
    
    @objc private func openAutomations(_ sender: Any?) {
        self.automationsWindow?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: AutomationsView {
            self.automationsWindow?.close()
        } onEdit: { [weak self] record in
            self?.openAutomationEditor(for: record)
        }))
        window.title = AppLanguage.text("自动化", en: "Automations")
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 580, height: 400))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.automationsWindow = window
    }
    
    
    /// Opens the form over one existing automation; the list stays open behind it.
    private func openAutomationEditor(for record: BotAutomationRecord) {
        self.automationFormWindow?.close()
        let draft = BotAutomationDraft(
            botID: record.botID,
            title: record.title,
            prompt: record.prompt,
            trigger: BotAutomationTriggerKind(rawValue: record.triggerKind) ?? .schedule,
            schedule: BotAutomationScheduleKind(rawValue: record.scheduleKind) ?? .daily,
            hour: record.hour,
            minute: record.minute,
            weekday: record.weekday,
            cron: record.cron,
            event: ProactiveSignalKind(rawValue: record.eventKind) ?? .documentSaved
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: BotAutomationFormView(
            onClose: { [weak self] in self?.automationFormWindow?.close() },
            editingID: record.id,
            initialDraft: draft
        )))
        window.title = AppLanguage.text("编辑自动化", en: "Edit Automation")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.automationFormWindow = window
    }
    
    
    @objc private func openDelegatedTasks(_ sender: Any?) {
        self.delegatedTasksWindow?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: DelegatedTasksView { [weak self] in
            self?.delegatedTasksWindow?.close()
        }))
        window.title = AppLanguage.text("委派任务", en: "Delegated Tasks")
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 600, height: 420))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.delegatedTasksWindow = window
    }
    
    
    @objc private func openPolicyCalibration(_ sender: Any?) {
        self.policyCalibrationWindow?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: PolicyCalibrationView { [weak self] in
            self?.policyCalibrationWindow?.close()
        }))
        window.title = AppLanguage.text("策略校准", en: "Policy Calibration")
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 560, height: 400))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.policyCalibrationWindow = window
    }
    
    
    @objc private func openNewAutomation(_ sender: Any?) {
        self.automationFormWindow?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: BotAutomationFormView { [weak self] in
            self?.automationFormWindow?.close()
        }))
        window.title = AppLanguage.text("新建自动化", en: "New Automation")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.automationFormWindow = window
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
    
    
    /// Unloads the floating `WKWebView` panel whenever hidden and not actively streaming,
    /// terminating the resident `WebContent` subprocess to reclaim cross-process `phys_footprint`.
    func unloadFloatingPanelIfHidden() {
        guard !self.isPanelVisible,
              self.panel != nil,
              !CotButlerManager.shared.isStreaming,
              !ButlerMeetingRoomManager.shared.isActive,
              !ButlerMeetingRoomManager.shared.isConvening
        else { return }
        self.destroyFloatingPanel()
    }
    
    
    private func scheduleHiddenPanelUnload() {
        self.idleUnloadTask?.cancel()
        self.idleUnloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.unloadFloatingPanelIfHidden()
        }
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
        self.idleUnloadTask?.cancel()
        self.idleUnloadTask = nil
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
            self.scheduleHiddenPanelUnload()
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
                self.scheduleHiddenPanelUnload()
            }
        }
    }
    
    
    private func destroyFloatingPanel() {
        self.idleUnloadTask?.cancel()
        self.idleUnloadTask = nil
        self.teardownMonitors()
        if self.isPanelVisible {
            self.isPanelVisible = false
            Self.openPanelCount = max(0, Self.openPanelCount - 1)
        }
        if let panel = self.panel {
            Self.persistPanelFrame(panel.frame)
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.contentViewController = nil
            panel.contentView = nil
        }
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
        let isDark = (self.colorScheme == .dark)
        let tokens = self.studioPalette.tokens(isDark: isDark)
        let artwork = self.butler.resolvedArtwork()
        let portrait = self.butler.customAvatarImage ?? self.imageLoader.thumbnail(for: artwork, maxPixelSize: 64)
        let shownLabel = self.butler.nickname.isEmpty ? self.butler.name : self.butler.nickname
        let pillFill: Color = if self.isHovered {
            isDark ? Color.white.opacity(0.10) : Color.primary.opacity(0.06)
        } else {
            .clear
        }
        
        HStack(spacing: 6) {
            ZStack {
                if let portrait {
                    Image(nsImage: portrait)
                        .resizable()
                        .scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                    Text(String(shownLabel.prefix(1)))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            
            Text(shownLabel)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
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
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 16)
                    .frame(height: 16)
                    .background(
                        Capsule()
                            .fill(Color.accentColor)
                    )
            } else if self.journalService.unreadCount > 0 {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(pillFill, in: Capsule())
        .contentShape(Capsule())
        .onHover { self.isHovered = $0 }
    }
}


// MARK: - Unified Beautiful UI Butler Command Hub (Powered by Pi 1.6+ RPC Kernel)

/// The four home counters; "done this week" comes from a cached SQL aggregate rather than per-frame row scans.
@MainActor private func cotHomeStatsPayload(
    needsYou: Int,
    inProgress: Int,
    todayReports: Int,
    weekCompleted: Int
) -> BeautifulAgentHomeStatsPayload {
    BeautifulAgentHomeStatsPayload(
        needsYou: needsYou,
        inProgress: inProgress,
        todayReports: todayReports,
        weekCompleted: weekCompleted
    )
}


/// Meeting rows with cached last-message previews; zero SQLite reads during SwiftUI body evaluation.
@MainActor private func cotMeetingSessionPayloads(
    _ sessions: [MeetingRoomSession],
    previews: [String: String]
) -> [MeetingRoomSessionPayload] {
    sessions.map { session in
        MeetingRoomSessionPayload(
            id: session.id,
            title: session.title,
            isPinned: session.isPinned,
            updatedAt: session.updatedAtMs,
            participantIDs: session.participantIDs,
            ownerID: session.ownerID,
            lastMessagePreview: previews[session.id]
        )
    }
}


private let cotMeetingPreviewDecoder = JSONDecoder()

/// Last message of one meeting room, trimmed to a one-line preview; `nil` when the room has no messages yet.
@MainActor private func cotMeetingPreview(forSessionID sessionID: String) -> String? {
    guard let last = CotLocalDatabase.shared.fetchLastMeetingRoomMessagePayload(sessionID: sessionID),
          let message = try? cotMeetingPreviewDecoder.decode(MeetingRoomMessage.self, from: Data(last.utf8))
    else { return nil }
    let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    let speaker = message.role == "bot" ? (message.botName ?? "") : ""
    let line = speaker.isEmpty ? text : "\(speaker)：\(text)"
    return String(line.prefix(60))
}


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
    @State private var cachedWeekCompletedCount: Int = 0
    @State private var cachedMeetingPreviews: [String: String] = [:]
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
            self.refreshCachedTaskMetrics()
            self.refreshCachedMeetingPreviews()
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
            self.refreshCachedTaskMetrics()
        }
        .onChange(of: self.butler.sessions.count) { _, _ in
            self.refreshCachedTaskMetrics()
        }
        .onChange(of: self.meetingRoom.revision) { _, _ in
            self.refreshCachedMeetingPreviews()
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


    private func refreshCachedTaskMetrics() {
        self.cachedRecentTasks = self.database.fetchRecentAutonomousTasks(limit: 40)
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        self.cachedWeekCompletedCount = self.database.countCompletedAutonomousTasks(since: weekAgo)
    }
    
    
    private func refreshCachedMeetingPreviews() {
        var next: [String: String] = [:]
        for session in self.meetingRoom.sessions {
            if let preview = cotMeetingPreview(forSessionID: session.id) {
                next[session.id] = preview
            }
        }
        self.cachedMeetingPreviews = next
    }
    
    
    private func buildHostState() -> BeautifulAgentHostStatePayload {
        let isZh = AppLanguage.current == .simplifiedChinese
        let avatarRev = self.botStore.avatarRevision &+ self.botStore.customBotsRevision
        let avatarDataURL = CotMediaSchemeHandler.botAvatarURLString(botID: AIBotID.butler.rawValue, revision: avatarRev)
        _ = self.database.documentsRevision
        
        let (payloadMessages, isActiveSessionStreaming) = self.buildMessagePayloads()
        let sessions = self.buildSessionPayloads()
        let workspaces = self.buildWorkspacePayloads()
        
        let availableDocuments = self.cachedDocumentCandidates
        let availableBots = self.buildBotMentionCandidates()
        let contextSources = self.buildContextSources()
        let slashCommands = self.buildSlashCommands()
        
        let userDisplayName = self.userProfile.activeProfile.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let greetingName = userDisplayName.isEmpty ? self.butler.name : userDisplayName
        let isDark = self.resolvedIsDark
        let surfaces = self.resolvedThemeSurfaces(isDark: isDark)
        let homeNeedsYou = self.butler.pendingNeedsYouPayloads()
        let homeHistory = self.buildHomeHistoryPayloads()
        let _ = self.proactiveEngine.revision
        let _ = self.meetingRoom.revision
        let _ = self.stickerStore.revision
        let _ = self.botStore.customBotsRevision
        let _ = self.botStore.avatarRevision
        let _ = self.automationService.revision
        let homeAutomations = self.buildHomeAutomationPayloads()
        let homeStats = cotHomeStatsPayload(
            needsYou: homeNeedsYou.count,
            inProgress: self.proactiveEngine.workers.filter { $0.status == "running" }.count,
            todayReports: homeHistory.count,
            weekCompleted: self.cachedWeekCompletedCount
        )
        let rawUserHash = (self.userProfile.activeProfile.avatarData?.hashValue ?? 0)
            ^ self.userProfile.activeProfile.id.hashValue
        let userAvatarRev = Int(bitPattern: UInt(bitPattern: rawUserHash) & 0x7FFF_FFFF)
        let workers = self.proactiveEngine.workers
        let meetingBots = self.meetingRoom.participantRoster(botStore: self.botStore)
        let meetingSessions = cotMeetingSessionPayloads(self.meetingRoom.sessions, previews: self.cachedMeetingPreviews)
        let refreshedMeetingMessages = self.buildRefreshedMeetingMessages(avatarRev: avatarRev)
        let stickerCatalog = self.buildStickerCatalogPayloads()
        
        let contacts = self.buildIMContacts(avatarDataURL: avatarDataURL, availableBots: availableBots)
        let activeBotID = self.butler.activeSession?.botID ?? AIBotID.butler.rawValue
        let activeBotName = contacts.first(where: { $0.id == activeBotID })?.name ?? self.butler.name
        let totalUnread = self.butler.totalUnreadCount
        let recentTasks = self.cachedRecentTasks
        let (docsByID, docsByTitle) = self.buildDocumentLookupMaps()
        let botActivities = self.buildBotActivities(
            avatarRev: avatarRev,
            tasks: recentTasks,
            activeBotID: activeBotID,
            docsByID: docsByID,
            docsByTitle: docsByTitle
        )
        let boardTimeline = self.buildBoardTimeline(
            avatarRev: avatarRev,
            tasks: recentTasks,
            docsByID: docsByID,
            docsByTitle: docsByTitle
        )
        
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
            homeStats: homeStats,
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
    
    
    private func buildSessionPayloads() -> [BeautifulAgentSessionPayload] {
        self.butler.sessions.map {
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
    }
    
    
    private func buildWorkspacePayloads() -> [BeautifulAgentWorkspacePayload] {
        self.butler.availableWorkspaces().map {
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
    }
    
    
    private func buildHomeHistoryPayloads() -> [BeautifulAgentHomeHistoryItem] {
        ProactiveDailyJournalService.shared.todayTips
            .prefix(12)
            .map {
                BeautifulAgentHomeHistoryItem(
                    id: $0.id,
                    category: $0.category,
                    headline: $0.headline,
                    createdAtMs: Int($0.createdAt.timeIntervalSince1970 * 1000)
                )
            }
    }
    
    
    private func buildHomeAutomationPayloads() -> [BeautifulAgentHomeAutomationPayload] {
        self.automationService.automations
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
    }
    
    
    private func buildRefreshedMeetingMessages(avatarRev: Int) -> [MeetingRoomMessage] {
        self.meetingRoom.messages.map { msg in
            guard msg.role == "bot", let bid = msg.botID, !bid.isEmpty else { return msg }
            var copy = msg
            if let liveName = self.botStore.unifiedBot(id: bid)?.name, !liveName.isEmpty {
                copy.botName = liveName
            }
            copy.botAvatarURL = CotMediaSchemeHandler.botAvatarURLString(botID: bid, revision: avatarRev)
            return copy
        }
    }
    
    
    private func buildStickerCatalogPayloads() -> [BeautifulAgentStickerPayload] {
        self.stickerStore.stickers.map { stk in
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
    }
    
    
    private func buildContextSources() -> [BeautifulAgentContextSourcePayload] {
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
                desc: AppLanguage.text("收藏摘要、近期已读与热点", en: "Bookmarked briefs, recent & feed"),
                glyph: "news",
                insertText: "@资讯 "
            ),
            .init(
                key: "weekly",
                name: AppLanguage.text("周报素材", en: "Weekly Drafts"),
                desc: AppLanguage.text("从资讯与文档收集的周报条目", en: "Queued weekly report bullets"),
                glyph: "doc",
                insertText: "@周报 "
            ),
        ]
        if let activeTitle = snap?.activeDocumentTitle, !activeTitle.isEmpty {
            contextSources[0].desc = activeTitle
        }
        return contextSources
    }
    
    
    private func buildSlashCommands() -> [BeautifulAgentSlashCommandPayload] {
        [
            .init(key: "meeting", name: "/meeting", desc: AppLanguage.text("进入会议室召集所有 Bot 复盘汇报", en: "Convene all bots in Meeting Room"), insertText: "/meeting "),
            .init(key: "market", name: "/market", desc: AppLanguage.text("查实时股价并分析走势", en: "Lookup live stock quote"), insertText: "/market "),
            .init(key: "news", name: "/news", desc: AppLanguage.text("汇总今天最值得关注的 AI/科技热点", en: "Summarize today's news"), insertText: "/news "),
            .init(key: "memory", name: "/memory", desc: AppLanguage.text("记住我的长期偏好或习惯", en: "Save to long-term memory"), insertText: "/memory "),
            .init(key: "new", name: "/new", desc: AppLanguage.text("开启一段全新对话", en: "Start a fresh chat"), insertText: "/new"),
        ]
    }
    
    
    private func buildIMContacts(
        avatarDataURL: String,
        availableBots: [BeautifulAgentBotMentionPayload]
    ) -> [BeautifulAgentContactPayload] {
        let contactSeeds: [IMContactSeed] = [
            IMContactSeed(
                id: AIBotID.butler.rawValue,
                name: self.butler.name,
                nickname: self.butler.nickname,
                handle: AIBotID.butler.handle,
                tagline: AIBotID.butler.tagline,
                accentHex: AIBotID.butler.accentHex,
                avatarURL: avatarDataURL,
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
        return IMContactListBuilder.build(sessions: self.butler.sessions, bots: contactSeeds)
    }
    
    
    private func buildDocumentLookupMaps() -> (byID: [String: StoredDocumentRecord], byTitle: [String: StoredDocumentRecord]) {
        var docsByID: [String: StoredDocumentRecord] = [:]
        var docsByTitle: [String: StoredDocumentRecord] = [:]
        for doc in self.database.documents where doc.deletedAt == nil {
            if docsByID[doc.id] == nil { docsByID[doc.id] = doc }
            if docsByTitle[doc.title] == nil { docsByTitle[doc.title] = doc }
        }
        return (docsByID, docsByTitle)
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
        activeBotID: String,
        docsByID: [String: StoredDocumentRecord],
        docsByTitle: [String: StoredDocumentRecord]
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
                rawTitle: task?.deliverableTitle,
                docsByID: docsByID,
                docsByTitle: docsByTitle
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
        tasks: [CotLocalDatabase.AutonomousTaskRow],
        docsByID: [String: StoredDocumentRecord],
        docsByTitle: [String: StoredDocumentRecord]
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
                rawTitle: task.deliverableTitle,
                docsByID: docsByID,
                docsByTitle: docsByTitle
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
        rawTitle: String?,
        docsByID: [String: StoredDocumentRecord],
        docsByTitle: [String: StoredDocumentRecord]
    ) -> String? {
        let clean = (rawTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if kind == "document" {
            let matchedDoc = targetID.flatMap { docsByID[$0] } ?? docsByTitle[clean]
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
        self.installWorkspaceAndSessionCallbacks(into: &cb)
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
        self.installDirectChatAndBriefingCallbacks(into: &cb)
        return cb
    }
    
    
    private func installWorkspaceAndSessionCallbacks(into cb: inout BeautifulAgentWebActionCallbacks) {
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
    }
    
    
    private func installDirectChatAndBriefingCallbacks(into cb: inout BeautifulAgentWebActionCallbacks) {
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
            if trimmed.contains("@周报") || trimmed.contains("@Weekly") { contextSources.append("weekly") }
            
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


// MARK: - New Automation Window

/// Collects one automation; every field maps straight onto `BotAutomationDraft`, which owns the validation.
private struct BotAutomationFormView: View {

    let onClose: () -> Void
    /// The automation being edited; `nil` creates a new one.
    var editingID: String? = nil
    var initialDraft: BotAutomationDraft? = nil

    @State private var draft = BotAutomationDraft()
    @State private var bots: [UnifiedBotDescriptor] = []
    @State private var rejection: String?


    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            self.botRow
            self.titleRow
            self.promptRow
            self.triggerRow
            if self.draft.trigger == .schedule {
                self.scheduleRows
            } else {
                self.eventRow
            }
            if let rejection {
                Text(rejection)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                Button(AppLanguage.text("取消", en: "Cancel")) { self.onClose() }
                Button(self.editingID == nil
                    ? AppLanguage.text("创建", en: "Create")
                    : AppLanguage.text("保存", en: "Save")) { self.save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 440)
        .task {
            if let initialDraft { self.draft = initialDraft }
            self.loadBots()
        }
    }


    private var botRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("Bot", en: "Bot"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.botID) {
                ForEach(self.bots) { bot in
                    Text(bot.name).tag(bot.id)
                }
            }
            .labelsHidden()
            .frame(width: 220)
        }
    }


    private var titleRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("名称", en: "Title"))
                .font(.system(size: 13))
            Spacer()
            TextField("", text: self.$draft.title)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
        }
    }


    private var promptRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AppLanguage.text("任务", en: "Task"))
                .font(.system(size: 13))
            TextEditor(text: self.$draft.prompt)
                .font(.system(size: 13))
                .frame(height: 96)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        }
    }


    private var triggerRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("触发", en: "Trigger"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.trigger) {
                Text(AppLanguage.text("定时", en: "Schedule")).tag(BotAutomationTriggerKind.schedule)
                Text(AppLanguage.text("事件", en: "Event")).tag(BotAutomationTriggerKind.event)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 220)
        }
    }


    @ViewBuilder private var scheduleRows: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("频率", en: "Frequency"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.schedule) {
                Text(AppLanguage.text("每小时", en: "Hourly")).tag(BotAutomationScheduleKind.hourly)
                Text(AppLanguage.text("每天", en: "Daily")).tag(BotAutomationScheduleKind.daily)
                Text(AppLanguage.text("工作日", en: "Weekdays")).tag(BotAutomationScheduleKind.weekdays)
                Text(AppLanguage.text("每周", en: "Weekly")).tag(BotAutomationScheduleKind.weekly)
                Text("cron").tag(BotAutomationScheduleKind.cron)
            }
            .labelsHidden()
            .frame(width: 220)
        }

        if self.draft.schedule == .cron {
            HStack(spacing: 10) {
                Text("cron")
                    .font(.system(size: 13))
                Spacer()
                TextField("0 9 * * *", text: self.$draft.cron)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 220)
            }
        } else {
            HStack(spacing: 10) {
                Text(AppLanguage.text("时间", en: "Time"))
                    .font(.system(size: 13))
                Spacer()
                Stepper(value: self.$draft.hour, in: 0...23) {
                    Text("\(self.draft.hour)")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .frame(width: 24, alignment: .trailing)
                }
                Stepper(value: self.$draft.minute, in: 0...59) {
                    Text("\(self.draft.minute)")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .frame(width: 24, alignment: .trailing)
                }
            }
        }

        if self.draft.schedule == .weekly {
            HStack(spacing: 10) {
                Text(AppLanguage.text("星期", en: "Weekday"))
                    .font(.system(size: 13))
                Spacer()
                Picker("", selection: self.$draft.weekday) {
                    ForEach(1...7, id: \.self) { day in
                        Text(Self.weekdayName(day)).tag(day)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }
        }
    }


    private var eventRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("事件", en: "Event"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.event) {
                Text(AppLanguage.text("文档保存时", en: "On document save")).tag(ProactiveSignalKind.documentSaved)
                Text(AppLanguage.text("行情刷新时", en: "On quote refresh")).tag(ProactiveSignalKind.marketRefreshed)
                Text(AppLanguage.text("回合结束时", en: "On turn settle")).tag(ProactiveSignalKind.harnessSettled)
            }
            .labelsHidden()
            .frame(width: 220)
        }
    }


    private static func weekdayName(_ day: Int) -> String {
        let names = [
            AppLanguage.text("周日", en: "Sun"), AppLanguage.text("周一", en: "Mon"),
            AppLanguage.text("周二", en: "Tue"), AppLanguage.text("周三", en: "Wed"),
            AppLanguage.text("周四", en: "Thu"), AppLanguage.text("周五", en: "Fri"),
            AppLanguage.text("周六", en: "Sat"),
        ]
        return names[min(max(day, 1), 7) - 1]
    }


    private func loadBots() {
        let available = AIBotStore.shared.allUnifiedBots(includeDisabled: false)
        self.bots = available
        if self.draft.botID.isEmpty {
            self.draft.botID = available.first(where: { $0.id == AIBotID.butler.rawValue })?.id
                ?? available.first?.id
                ?? ""
        }
    }


    private func save() {
        if self.draft.trigger == .schedule,
           self.draft.schedule == .cron,
           BotAutomationCronSpec.parse(self.draft.cron) == nil
        {
            self.rejection = AppLanguage.text("cron 只支持「分 时 * * *」", en: "cron only supports \"minute hour * * *\"")
            return
        }
        let saved = self.editingID.map { BotAutomationService.shared.update(id: $0, draft: self.draft) }
            ?? BotAutomationService.shared.create(draft: self.draft)
        guard saved != nil else {
            self.rejection = AppLanguage.text("Bot、名称与任务都不能为空", en: "Bot, title, and task are all required")
            return
        }
        self.onClose()
    }
}


// MARK: - Automations Window

/// Lists every automation with the three things the owner needs: pause / resume, edit, delete.
private struct AutomationsView: View {

    let onClose: () -> Void
    let onEdit: (BotAutomationRecord) -> Void

    @State private var automations: [BotAutomationRecord] = []


    var body: some View {
        VStack(spacing: 0) {
            if self.automations.isEmpty {
                Text(AppLanguage.text("暂无自动化", en: "No automations yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(self.automations) { record in
                    AutomationRowView(
                        record: record,
                        onTogglePause: { self.togglePause(record) },
                        onEdit: { self.onEdit(record) },
                        onDelete: { self.delete(record) }
                    )
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Spacer()
                Button(AppLanguage.text("关闭", en: "Close")) { self.onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 540, minHeight: 360)
        .task { self.reload() }
    }


    private func reload() {
        BotAutomationService.shared.reload()
        self.automations = BotAutomationService.shared.automations
    }


    private func togglePause(_ record: BotAutomationRecord) {
        _ = BotAutomationService.shared.setPaused(!record.isPaused, id: record.id)
        self.reload()
    }


    private func delete(_ record: BotAutomationRecord) {
        _ = BotAutomationService.shared.delete(id: record.id)
        self.reload()
    }
}


/// One automation: what it is, when it runs, how often it ran, and the three actions.
private struct AutomationRowView: View {

    let record: BotAutomationRecord
    let onTogglePause: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void


    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(self.record.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Text(BotAutomationPlanner.triggerLabel(for: self.record))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text(self.summary)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(self.record.isPaused
                    ? AppLanguage.text("恢复", en: "Resume")
                    : AppLanguage.text("暂停", en: "Pause")) { self.onTogglePause() }
                    .buttonStyle(.borderless)
                Button(AppLanguage.text("编辑", en: "Edit")) { self.onEdit() }
                    .buttonStyle(.borderless)
                Button(AppLanguage.text("删除", en: "Delete")) { self.onDelete() }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }


    private var summary: String {
        let botName = AIBotStore.shared.unifiedBot(id: self.record.botID)?.name ?? self.record.botID
        let runs = AppLanguage.text("已运行 \(self.record.runCount) 次", en: "ran \(self.record.runCount) times")
        let state = self.record.isPaused
            ? AppLanguage.text("已暂停", en: "paused")
            : AppLanguage.text("启用中", en: "active")
        return "\(botName) · \(runs) · \(state)"
    }
}


// MARK: - Policy Calibration Window

/// Pure assembly of the four calibration rows from observed samples and the knobs as currently persisted.
nonisolated enum PolicyCalibrationReport {

    struct Row: Equatable, Sendable, Identifiable {

        /// The `ConfigKey` this row writes.
        var id: String
        var title: String
        var currentText: String
        var sampleText: String
        var recommendedText: String
        /// `nil` when the sample is too thin to recommend anything.
        var recommendedRaw: String?
        var defaultRaw: String
        var note: String?
    }


    static func rows(
        meetingRounds: [[String]],
        memoryWrites: [Date],
        automationGaps: [TimeInterval],
        delegationAttempts: [(attempt: Int, completed: Bool)],
        current: [String: String]
    ) -> [Row] {
        let keys = CotLocalDatabase.ConfigKey.self
        let dedup = MeetingReplyDeduplication.calibration(rounds: meetingRounds)
        let quiet = BotMemoryTidyPlanner.calibrateQuietInterval(writeTimestamps: memoryWrites)
        let cooldown = BotAutomationPlanner.calibrateEventCooldown(gaps: automationGaps)
        let attempts = DelegatedTaskStateMachine.calibrateMaxAttempts(attempts: delegationAttempts)

        let attemptsCap = PolicyKnob.int(
            raw: current[keys.delegationMaxAttempts],
            fallback: DelegatedTaskStateMachine.maxAttempts,
            range: DelegatedTaskStateMachine.maxAttemptsRange
        )

        return [
            Row(
                id: keys.meetingDedupSimilarity,
                title: AppLanguage.text("群聊复读去重阈值", en: "Group-chat repeat threshold"),
                currentText: Self.percent(PolicyKnob.double(
                    raw: current[keys.meetingDedupSimilarity],
                    fallback: MeetingReplyDeduplication.similarityThreshold,
                    range: 0.3...0.95
                )),
                sampleText: AppLanguage.text(
                    "\(dedup.roundCount) 轮 / \(dedup.replyCount) 条回复",
                    en: "\(dedup.roundCount) rounds / \(dedup.replyCount) replies"
                ),
                recommendedText: dedup.recommendedThreshold.map(Self.percent)
                    ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: dedup.recommendedThreshold.map { PolicyKnob.text($0) },
                defaultRaw: PolicyKnob.text(MeetingReplyDeduplication.similarityThreshold),
                note: dedup.borderline.isEmpty ? nil : AppLanguage.text(
                    "当前阈值下会丢掉 \(Self.percent(dedup.droppedShare)) 的回复；另有 \(dedup.borderline.count) 对相似度贴近阈值。",
                    en: "\(Self.percent(dedup.droppedShare)) of replies would drop today; \(dedup.borderline.count) pairs sit near the threshold."
                )
            ),
            Row(
                id: keys.memoryTidyUpQuietInterval,
                title: AppLanguage.text("夜间整理静默期", en: "Nightly tidy-up quiet window"),
                currentText: Self.minutes(PolicyKnob.double(
                    raw: current[keys.memoryTidyUpQuietInterval],
                    fallback: BotMemoryTidyPlanner.quietInterval,
                    range: BotMemoryTidyPlanner.quietIntervalRange
                )),
                sampleText: AppLanguage.text("\(memoryWrites.count) 次记忆写入", en: "\(memoryWrites.count) memory writes"),
                recommendedText: quiet.map(Self.minutes) ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: quiet.map { PolicyKnob.text($0) },
                defaultRaw: PolicyKnob.text(BotMemoryTidyPlanner.quietInterval),
                note: nil
            ),
            Row(
                id: keys.botAutomationEventInterval,
                title: AppLanguage.text("事件触发冷却", en: "Event trigger cooldown"),
                currentText: Self.minutes(PolicyKnob.double(
                    raw: current[keys.botAutomationEventInterval],
                    fallback: BotAutomationPlanner.eventMinInterval,
                    range: BotAutomationPlanner.eventIntervalRange
                )),
                sampleText: AppLanguage.text("\(automationGaps.count) 个运行间隔", en: "\(automationGaps.count) run gaps"),
                recommendedText: cooldown.map(Self.minutes) ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: cooldown.map { PolicyKnob.text($0) },
                defaultRaw: PolicyKnob.text(BotAutomationPlanner.eventMinInterval),
                note: nil
            ),
            Row(
                id: keys.delegationMaxAttempts,
                title: AppLanguage.text("委派尝试上限", en: "Delegation attempt cap"),
                currentText: "\(attemptsCap)",
                sampleText: AppLanguage.text("\(delegationAttempts.count) 个已结束的委派", en: "\(delegationAttempts.count) finished tasks"),
                recommendedText: attempts.map { "\($0)" } ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: attempts.map { PolicyKnob.text(Double($0)) },
                defaultRaw: PolicyKnob.text(Double(DelegatedTaskStateMachine.maxAttempts)),
                note: nil
            ),
        ]
    }


    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }


    private static func minutes(_ seconds: TimeInterval) -> String {
        seconds < 120
            ? AppLanguage.text("\(Int(seconds)) 秒", en: "\(Int(seconds)) s")
            : AppLanguage.text("\(Int((seconds / 60).rounded())) 分钟", en: "\(Int((seconds / 60).rounded())) min")
    }
}


/// Shows what the stored history says about the four shipped policy knobs, and applies a recommendation on request.
private struct PolicyCalibrationView: View {

    let onClose: () -> Void

    @State private var rows: [PolicyCalibrationReport.Row] = []


    var body: some View {
        VStack(spacing: 0) {
            List(self.rows) { row in
                PolicyCalibrationRowView(
                    row: row,
                    onApply: { self.apply(row) },
                    onReset: { self.reset(row) }
                )
            }
            .listStyle(.inset)

            Divider()

            HStack {
                Spacer()
                Button(AppLanguage.text("关闭", en: "Close")) { self.onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 540, minHeight: 360)
        .task { self.reload() }
    }


    private func reload() {
        let database = CotLocalDatabase.shared
        let messages = database.fetchMeetingRoomSessions().flatMap { session in
            database.fetchMeetingRoomMessagePayloads(sessionID: session.id).compactMap { json in
                try? JSONDecoder().decode(MeetingRoomMessage.self, from: Data(json.utf8))
            }
        }
        let taskRows = database.fetchRecentAutonomousTasks(limit: 500)
        var current: [String: String] = [:]
        for key in [
            CotLocalDatabase.ConfigKey.meetingDedupSimilarity,
            CotLocalDatabase.ConfigKey.memoryTidyUpQuietInterval,
            CotLocalDatabase.ConfigKey.botAutomationEventInterval,
            CotLocalDatabase.ConfigKey.delegationMaxAttempts,
        ] {
            current[key] = database.string(forKey: key)
        }
        self.rows = PolicyCalibrationReport.rows(
            meetingRounds: MeetingReplyDeduplication.rounds(from: messages),
            memoryWrites: database.botMemoryHistoryTimestamps(),
            automationGaps: PolicyCalibrationSamples.automationGaps(from: taskRows),
            delegationAttempts: PolicyCalibrationSamples.delegationAttempts(from: taskRows),
            current: current
        )
    }


    private func apply(_ row: PolicyCalibrationReport.Row) {
        guard let raw = row.recommendedRaw else { return }
        CotLocalDatabase.shared.set(raw, forKey: row.id)
        self.reload()
    }


    private func reset(_ row: PolicyCalibrationReport.Row) {
        CotLocalDatabase.shared.set(row.defaultRaw, forKey: row.id)
        self.reload()
    }
}


/// One knob: what it is now, what the history recommends, and the two actions.
private struct PolicyCalibrationRowView: View {

    let row: PolicyCalibrationReport.Row
    let onApply: () -> Void
    let onReset: () -> Void


    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(self.row.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Text(self.row.currentText)
                    .font(.system(size: 13))
                    .monospacedDigit()
                Text("→")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text(self.row.recommendedText)
                    .font(.system(size: 13))
                    .monospacedDigit()
            }

            HStack(spacing: 10) {
                Text(self.row.sampleText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if self.row.recommendedRaw != nil {
                    Button(AppLanguage.text("采用", en: "Apply")) { self.onApply() }
                        .buttonStyle(.borderless)
                }
                Button(AppLanguage.text("恢复默认", en: "Reset")) { self.onReset() }
                    .buttonStyle(.borderless)
            }

            if let note = self.row.note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}


// MARK: - Delegated Tasks Window

/// What one delegated row can still do, decided from the row alone plus whether its worktree survives.
nonisolated enum DelegatedTaskActions {

    struct Availability: Equatable, Sendable {

        var canLand: Bool
        var canClean: Bool
        var canRetry: Bool
        var canReveal: Bool
    }


    static func availability(
        phase: DelegatedTaskPhase,
        attempt: Int,
        workspacePath: String,
        worktreeExists: Bool,
        maxAttempts: Int = DelegatedTaskStateMachine.maxAttempts
    ) -> Availability {
        let hasWorkspace = !workspacePath.isEmpty
        let terminal = phase == .completed || phase == .failed
        return Availability(
            canLand: terminal && worktreeExists,
            canClean: worktreeExists,
            canRetry: phase == .failed && attempt < maxAttempts,
            canReveal: hasWorkspace
        )
    }
}


/// Lists the Chief Butler's delegated tasks and gives their isolated worktrees a landing and a cleanup.
private struct DelegatedTasksView: View {

    let onClose: () -> Void

    @State private var rows: [DelegatedTaskRecord] = []
    @State private var notes: [String: String] = [:]


    var body: some View {
        VStack(spacing: 0) {
            if self.rows.isEmpty {
                Text(AppLanguage.text("暂无委派任务", en: "No delegated tasks yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(self.rows) { row in
                    DelegatedTaskRowView(
                        row: row,
                        note: self.notes[row.id],
                        onLand: { self.land(row) },
                        onClean: { self.clean(row) },
                        onRetry: { self.retry(row) },
                        onReveal: { self.reveal(row) }
                    )
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Spacer()
                Button(AppLanguage.text("关闭", en: "Close")) { self.onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 560, minHeight: 380)
        .task { self.reload() }
    }


    private func reload() {
        self.rows = CotLocalDatabase.shared.fetchRecentAutonomousTasks(limit: 100)
            .compactMap(DelegatedTaskStateMachine.record(from:))
    }


    private func handle(for row: DelegatedTaskRecord) -> DelegatedWorktreeHandle? {
        DelegatedWorktree.handle(taskID: row.id, attempt: row.attempt, workspacePath: row.workspacePath)
    }


    private func land(_ row: DelegatedTaskRecord) {
        guard let handle = self.handle(for: row) else {
            self.notes[row.id] = AppLanguage.text("这个回合的 worktree 已经不在了", en: "This attempt's worktree is gone")
            return
        }
        if let reason = DelegatedWorktree.land(handle) {
            self.notes[row.id] = reason
        } else {
            self.notes[row.id] = AppLanguage.text("改动已落地到工作区", en: "Changes landed in the workspace")
        }
    }


    private func clean(_ row: DelegatedTaskRecord) {
        guard let handle = self.handle(for: row) else { return }
        self.notes[row.id] = DelegatedWorktree.cleanup(handle)
            ? AppLanguage.text("已清理 worktree 与分支", en: "Worktree and branch removed")
            : AppLanguage.text("清理失败", en: "Cleanup failed")
    }


    private func retry(_ row: DelegatedTaskRecord) {
        let id = row.id
        Task { @MainActor in
            _ = await CotAutonomousAgentEngine.shared.retryDelegatedTask(id: id)
            self.reload()
        }
    }


    private func reveal(_ row: DelegatedTaskRecord) {
        guard !row.workspacePath.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: row.workspacePath)])
    }
}


/// One delegated task: what it is, what its worktree can still do, and the actions.
private struct DelegatedTaskRowView: View {

    let row: DelegatedTaskRecord
    let note: String?
    let onLand: () -> Void
    let onClean: () -> Void
    let onRetry: () -> Void
    let onReveal: () -> Void

    @State private var worktreeExists: Bool = false


    var body: some View {
        let availability = DelegatedTaskActions.availability(
            phase: self.row.phase,
            attempt: self.row.attempt,
            workspacePath: self.row.workspacePath,
            worktreeExists: self.worktreeExists
        )
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(self.row.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Text(DelegatedTaskStateMachine.rowDetail(for: self.row))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                Text(AppLanguage.text(
                    "第 \(self.row.attempt) 次尝试",
                    en: "Attempt \(self.row.attempt)"
                ))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Button(AppLanguage.text("落地改动", en: "Land changes")) { self.onLand() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canLand)
                Button(AppLanguage.text("清理 worktree", en: "Clean worktree")) { self.onClean() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canClean)
                Button(AppLanguage.text("重试", en: "Retry")) { self.onRetry() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canRetry)
                Button(AppLanguage.text("打开工作区", en: "Reveal workspace")) { self.onReveal() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canReveal)
            }

            if let note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .task {
            self.worktreeExists = DelegatedWorktree.handle(
                taskID: self.row.id,
                attempt: self.row.attempt,
                workspacePath: self.row.workspacePath
            ) != nil
        }
    }
}
