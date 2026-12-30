//
//  CenterLifecycleMemoryGovernanceTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import Darwin
import Foundation
import MetalKit
import SwiftUI
import Testing
import WebKit
@testable import CotEditor

struct CenterLifecycleMemoryGovernanceTests {
    
    // MARK: - Mach phys_footprint & RunLoop Drain Helpers
    
    static func currentPhysFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
    
    
    @MainActor
    static func drainMainRunLoop(cycles: Int = 4, stepSeconds: TimeInterval = 0.005) {
        for _ in 0..<cycles {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: stepSeconds))
        }
    }
    
    
    @MainActor
    static func findFirstDescendant<V: NSView>(of type: V.Type, in root: NSView) -> V? {
        if let direct = root as? V {
            return direct
        }
        for child in root.subviews {
            if let found = Self.findFirstDescendant(of: type, in: child) {
                return found
            }
        }
        return nil
    }
    
    
    // MARK: - T4-01: Analytics Dashboard & TradingView Lightweight Chart 10x Open->Close Teardown
    
    @MainActor
    @Test func analyticsDashboardAndTradingViewChartReleaseAcross10OpenCloseCycles() {
        let doc = Document()
        let wc = DocumentWindowController(document: doc)
        wc.window?.isReleasedWhenClosed = false
        defer { wc.close() }
        
        guard let window = wc.window,
              let contentVC = wc.workspaceContentViewController
        else {
            Issue.record("DocumentWindowController must provide window and workspaceContentViewController")
            return
        }
        contentVC.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 1180, height: 780))
        contentVC.view.layoutSubtreeIfNeeded()
        
        // 1. 10x In-Window Analytics Dashboard open -> layout -> close cycles leave zero retained NSHostingView
        for cycle in 0..<10 {
            weak var weakCenterHostView: NSView?
            autoreleasepool {
                contentVC.showInWindowCenter(.dashboard)
                contentVC.view.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 2)
                #expect(contentVC.activeCenter == .dashboard)
                
                let mountedHost = contentVC.view.subviews.first { sub in
                    String(describing: type(of: sub)).contains("NSHostingView")
                }
                #expect(mountedHost != nil, "Cycle \(cycle): Dashboard NSHostingView must mount on showInWindowCenter")
                weakCenterHostView = mountedHost
                
                AnalyticsDashboardWindowController.shared.closeInWindow(preferredWindow: window)
                contentVC.view.layoutSubtreeIfNeeded()
            }
            Self.drainMainRunLoop(cycles: 3)
            #expect(contentVC.activeCenter == nil)
            #expect(AnalyticsManager.shared.activeRefreshTaskCount == 0)
            #expect(weakCenterHostView == nil, "Cycle \(cycle): Dashboard NSHostingView must deallocate on close")
        }
        
        // 2. 10x TradingViewLightweightChartView mount -> update -> dismantle cycles release WKWebView & payloads
        let instrument = MarketInstrument(namespace: .shanghai, symbol: "600703", name: "三安光电")
        let bars: [MarketBar] = (0..<30).map { idx in
            let base = 13.0 + Double(idx % 7) * 0.15
            return MarketBar(
                timeLabel: String(format: "2026-11-%02d", (idx % 28) + 1),
                date: nil,
                open: base,
                close: base + 0.12,
                high: base + 0.25,
                low: base - 0.10,
                volume: 120_000 + Double(idx * 1_500)
            )
        }
        
        let chartWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        chartWindow.isReleasedWhenClosed = false
        defer { chartWindow.close() }
        
        for cycle in 0..<10 {
            weak var weakWebView: WKWebView?
            autoreleasepool {
                let chartView = TradingViewLightweightChartView(
                    instrument: instrument,
                    period: .intraday,
                    bars: bars,
                    previousClose: 13.05,
                    isDark: cycle % 2 == 0,
                    showMovingAverages: true
                )
                let coordinator = chartView.makeCoordinator()
                coordinator.pendingPayloadJSON = "{\"symbol\":\"600703\"}"
                coordinator.lastPushedJSON = "{\"symbol\":\"600703\"}"
                coordinator.isLoaded = true
                
                let host = NSHostingController(rootView: chartView)
                chartWindow.contentViewController = host
                chartWindow.setContentSize(NSSize(width: 640, height: 360))
                host.view.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 2)
                
                let foundWebView = Self.findFirstDescendant(of: WKWebView.self, in: host.view)
                #expect(foundWebView != nil, "Cycle \(cycle): TradingView WKWebView must mount")
                weakWebView = foundWebView
                
                if let foundWebView {
                    TradingViewLightweightChartView.dismantleNSView(foundWebView, coordinator: coordinator)
                    #expect(foundWebView.navigationDelegate == nil)
                    #expect(foundWebView.configuration.userContentController.userScripts.isEmpty)
                    #expect(coordinator.isLoaded == false)
                    #expect(coordinator.pendingPayloadJSON == nil)
                    #expect(coordinator.lastPushedJSON == nil)
                }
                
                chartWindow.contentViewController = NSViewController()
            }
            Self.drainMainRunLoop(cycles: 4)
            #expect(weakWebView == nil, "Cycle \(cycle): TradingView WKWebView must deallocate after dismantle")
        }
    }
    
    
    // MARK: - T4-02: Document Center & Weekly Report Center 10x Open->Close Lifecycle Hygiene
    
    @MainActor
    @Test func documentCenterAndWeeklyReportCenterReleaseHostsMonitorsAndLiveDocsAcross10Cycles() {
        let doc = Document()
        doc.textStorage.replaceCharacters(
            in: NSRange(location: 0, length: 0),
            with: "# Lifecycle Verification\nBody text that must never stay retained after Document Center closes."
        )
        let wc = DocumentWindowController(document: doc)
        wc.window?.isReleasedWhenClosed = false
        defer { wc.close() }
        
        guard let window = wc.window,
              let contentVC = wc.workspaceContentViewController
        else {
            Issue.record("DocumentWindowController must provide window and workspaceContentViewController")
            return
        }
        contentVC.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 1180, height: 780))
        contentVC.view.layoutSubtreeIfNeeded()
        
        // 1. 10x In-Window Document Center + Weekly Report Center open -> layout -> close cycles
        for cycle in 0..<10 {
            weak var weakDocHost: NSView?
            autoreleasepool {
                contentVC.showInWindowCenter(.documents)
                contentVC.view.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 2)
                #expect(contentVC.activeCenter == .documents)
                
                let mounted = contentVC.view.subviews.first {
                    String(describing: type(of: $0)).contains("NSHostingView")
                }
                #expect(mounted != nil, "Cycle \(cycle): Document Center NSHostingView must mount")
                weakDocHost = mounted
                
                contentVC.hideInWindowCenter()
                contentVC.view.layoutSubtreeIfNeeded()
            }
            Self.drainMainRunLoop(cycles: 3)
            #expect(contentVC.activeCenter == nil)
            #expect(weakDocHost == nil, "Cycle \(cycle): Document Center NSHostingView must deallocate on close")
            
            weak var weakWeeklyHost: NSView?
            autoreleasepool {
                contentVC.showInWindowCenter(.weeklyReports)
                contentVC.view.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 2)
                #expect(contentVC.activeCenter == .weeklyReports)
                
                let mounted = contentVC.view.subviews.first {
                    String(describing: type(of: $0)).contains("NSHostingView")
                }
                #expect(mounted != nil, "Cycle \(cycle): Weekly Report Center NSHostingView must mount")
                weakWeeklyHost = mounted
                
                contentVC.hideInWindowCenter()
                contentVC.view.layoutSubtreeIfNeeded()
            }
            Self.drainMainRunLoop(cycles: 3)
            #expect(contentVC.activeCenter == nil)
            #expect(weakWeeklyHost == nil, "Cycle \(cycle): Weekly Report Center NSHostingView must deallocate on close")
        }
        
        // 2. DocumentCenterState teardownOnClose releases strong Document references, hydrated bodies, and pending search
        let standaloneDocState = DocumentCenterState()
        for cycle in 0..<10 {
            weak var weakTransientDoc: Document?
            autoreleasepool {
                let transientDoc = Document()
                transientDoc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "Cycle \(cycle) note")
                weakTransientDoc = transientDoc
                
                _ = standaloneDocState.scheduleSearch("pending_cycle_\(cycle)", debounce: .milliseconds(300))
                #expect(standaloneDocState.hasActiveSearchTask == true)
                standaloneDocState.activeResolvedBody = ResolvedDocumentBody(
                    docID: "doc:\(cycle)",
                    content: String(repeating: "Large hydrated markdown body ", count: 200),
                    syncState: .scratchpad,
                    updatedAt: Date()
                )
                
                standaloneDocState.teardownOnClose()
                #expect(standaloneDocState.hasActiveSearchTask == false)
                #expect(standaloneDocState.retainedLiveDocumentCount == 0)
                #expect(standaloneDocState.activeResolvedBody == nil)
                #expect(standaloneDocState.activeRevisions.isEmpty)
            }
            Self.drainMainRunLoop(cycles: 2)
            #expect(weakTransientDoc == nil, "Cycle \(cycle): Transient Document must not leak")
        }
        
        // 3. 10x Standalone WeeklyReportWindowController lazy mount -> search -> windowWillClose teardown cycles
        let weeklyController = WeeklyReportWindowController()
        defer { weeklyController.close() }
        guard let weeklyWindow = weeklyController.window else {
            Issue.record("WeeklyReportWindowController must own a window")
            return
        }
        #expect(weeklyController.hasMountedSwiftUIContent == false)
        
        for cycle in 0..<10 {
            weak var weakHostingVC: NSViewController?
            autoreleasepool {
                weeklyController.ensureSwiftUIContentMounted()
                #expect(weeklyController.hasMountedSwiftUIContent == true)
                weeklyWindow.contentViewController?.view.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 2)
                weakHostingVC = weeklyWindow.contentViewController
                
                _ = weeklyController.state.scheduleSearch("weekly_cycle_\(cycle)", debounce: .milliseconds(300))
                weeklyController.state.openSources = [
                    .init(id: "src-\(cycle)", title: "Open Tab", content: "Tab snapshot", isSelected: true),
                ]
                #expect(weeklyController.state.hasActiveSearchTask == true)
                
                weeklyController.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: weeklyWindow))
            }
            Self.drainMainRunLoop(cycles: 3)
            #expect(weeklyController.hasMountedSwiftUIContent == false)
            #expect(weeklyController.state.hasActiveSearchTask == false)
            #expect(weeklyController.state.openSources.isEmpty)
            #expect(weakHostingVC == nil, "Cycle \(cycle): Standalone WeeklyReport NSHostingController must deallocate on close")
        }
    }
    
    
    // MARK: - T4-03: Butler Floating Panel & BeautifulAgentWebController 10x Teardown Governance
    
    private final class ClosureCaptureSentinel {}
    
    @MainActor
    @Test func butlerFloatingPanelAndBeautifulAgentWebControllerReleaseAcross10Cycles() {
        BeautifulAgentWebController.resetButlerTabRouting()
        
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 920, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        defer { hostWindow.close() }
        
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 920, height: 640))
        hostWindow.contentView = container
        
        let butlerButton = ToolbarButlerBotButtonView(frame: NSRect(x: 780, y: 600, width: 88, height: 28))
        container.addSubview(butlerButton)
        container.layoutSubtreeIfNeeded()
        #expect(butlerButton.hasAllocatedFloatingPanel == false)
        #expect(butlerButton.hasActiveMonitors == false)
        
        // 1. 10x ToolbarButlerBotButtonView open -> mount WKWebView -> destroyFloatingPanel cycles
        for cycle in 0..<10 {
            weak var weakChildPanel: NSWindow?
            weak var weakWebView: WKWebView?
            autoreleasepool {
                butlerButton.presentFloatingPanelForLifecycleTest()
                Self.drainMainRunLoop(cycles: 3)
                #expect(butlerButton.hasAllocatedFloatingPanel == true)
                #expect(butlerButton.hasActiveMonitors == true)
                
                let childPanel = hostWindow.childWindows?.first
                #expect(childPanel != nil, "Cycle \(cycle): Butler child NSPanel must attach to hostWindow")
                childPanel?.contentView?.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 2)
                weakChildPanel = childPanel
                if let root = childPanel?.contentView {
                    weakWebView = Self.findFirstDescendant(of: WKWebView.self, in: root)
                }
                
                butlerButton.destroyFloatingPanelForLifecycleTest()
            }
            Self.drainMainRunLoop(cycles: 4)
            #expect(butlerButton.hasAllocatedFloatingPanel == false)
            #expect(butlerButton.hasActiveMonitors == false)
            #expect(BeautifulAgentWebController.registeredButlerPanelCount == 0)
            #expect(weakChildPanel == nil, "Cycle \(cycle): Butler floating NSPanel must deallocate")
            #expect(weakWebView == nil, "Cycle \(cycle): Butler WKWebView must deallocate")
        }
        
        // 2. 10x BeautifulAgentWebView + BeautifulAgentWebController closure & payload teardown cycles
        let webWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        webWindow.isReleasedWhenClosed = false
        defer { webWindow.close() }
        
        for cycle in 0..<10 {
            weak var weakController: BeautifulAgentWebController?
            weak var weakSentinel: ClosureCaptureSentinel?
            weak var weakWebView: WKWebView?
            autoreleasepool {
                let controller = BeautifulAgentWebController()
                let sentinel = ClosureCaptureSentinel()
                weakController = controller
                weakSentinel = sentinel
                
                var callbacks = BeautifulAgentWebActionCallbacks()
                callbacks.onSend = { [sentinel] _, _ in _ = sentinel }
                callbacks.onSelectSession = { [sentinel] _ in _ = sentinel }
                
                let payload = BeautifulAgentHostStatePayload(
                    mode: "butler",
                    isDark: cycle % 2 == 0,
                    locale: "zh",
                    botName: "曜",
                    botNickname: "总管",
                    botAvatarDataURL: nil,
                    piAvailable: false,
                    piStatusLabel: nil,
                    sessions: [],
                    activeSessionID: "s-\(cycle)",
                    messages: [
                        BeautifulAgentMessagePayload(
                            id: "m-\(cycle)",
                            role: "assistant",
                            text: String(repeating: "Payload memory check ", count: 64)
                        ),
                    ],
                    isStreaming: false,
                    streamingStatusLabel: nil,
                    errorMessage: nil,
                    placeholder: "输入问题",
                    availableModels: [],
                    selectedModelID: "deepseek-chat",
                    selectedModelTitle: "DeepSeek",
                    suggestions: [],
                    contextSources: [],
                    slashCommands: []
                )
                
                controller.registerAsButlerPanel()
                #expect(BeautifulAgentWebController.registeredButlerPanelCount == 1)
                
                let representable = BeautifulAgentWebView(
                    state: payload,
                    controller: controller,
                    callbacks: callbacks,
                    cornerRadius: 12
                )
                let coordinator = representable.makeCoordinator()
                let host = NSHostingController(rootView: representable)
                webWindow.contentViewController = host
                webWindow.setContentSize(NSSize(width: 540, height: 420))
                host.view.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 2)
                
                let foundWebView = Self.findFirstDescendant(of: WKWebView.self, in: host.view)
                #expect(foundWebView != nil)
                weakWebView = foundWebView
                #expect(controller.hasRetainedPayloads == true)
                
                if let foundWebView {
                    BeautifulAgentWebView.dismantleNSView(foundWebView, coordinator: coordinator)
                    #expect(foundWebView.navigationDelegate == nil)
                    #expect(foundWebView.configuration.userContentController.userScripts.isEmpty)
                    #expect(controller.hasRetainedPayloads == false)
                    #expect(BeautifulAgentWebController.registeredButlerPanelCount == 0)
                }
                webWindow.contentViewController = NSViewController()
            }
            Self.drainMainRunLoop(cycles: 4)
            #expect(weakSentinel == nil, "Cycle \(cycle): Captured callback closure sentinel must deallocate")
            #expect(weakController == nil, "Cycle \(cycle): BeautifulAgentWebController must deallocate")
            #expect(weakWebView == nil, "Cycle \(cycle): BeautifulAgent WKWebView must deallocate")
        }
    }
    
    
    // MARK: - T4-04: Avatar & Capsule Todo Toolbar Popovers 12x Teardown + Zero Idle Timer Wakeups
    
    @MainActor
    @Test func avatarAndTodoToolbarPanelsReleaseAcross12CyclesWithZeroIdleTimerWakeups() {
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 880, height: 540),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        defer { hostWindow.close() }
        
        let toolbarBar = NSView(frame: NSRect(x: 0, y: 0, width: 880, height: 540))
        hostWindow.contentView = toolbarBar
        
        let avatarButton = UserAvatarToolbarButtonView(frame: NSRect(x: 830, y: 500, width: 28, height: 28))
        let todoButton = ToolbarCapsuleTodoButtonView(frame: NSRect(x: 690, y: 500, width: 120, height: 28))
        toolbarBar.addSubview(todoButton)
        toolbarBar.addSubview(avatarButton)
        toolbarBar.layoutSubtreeIfNeeded()
        
        #expect(avatarButton.hasAllocatedFloatingPanel == false)
        #expect(avatarButton.hasActiveMonitors == false)
        #expect(todoButton.hasAllocatedDropdownPanel == false)
        #expect(todoButton.hasActiveMonitors == false)
        
        for cycle in 0..<12 {
            weak var weakAvatarPanel: NSWindow?
            weak var weakAvatarContentView: NSView?
            autoreleasepool {
                avatarButton.presentFloatingPanelForLifecycleTest()
                Self.drainMainRunLoop(cycles: 2)
                #expect(avatarButton.hasAllocatedFloatingPanel == true)
                #expect(avatarButton.hasActiveMonitors == true)
                
                let child = hostWindow.childWindows?.first
                #expect(child != nil, "Cycle \(cycle): Avatar child NSPanel must attach")
                child?.contentView?.layoutSubtreeIfNeeded()
                weakAvatarPanel = child
                weakAvatarContentView = child?.contentView
                
                avatarButton.closeFloatingPanelForLifecycleTest()
            }
            Self.drainMainRunLoop(cycles: 3)
            #expect(avatarButton.hasAllocatedFloatingPanel == false)
            #expect(avatarButton.hasActiveMonitors == false)
            #expect(weakAvatarPanel == nil, "Cycle \(cycle): Avatar NSPanel must deallocate")
            #expect(weakAvatarContentView == nil, "Cycle \(cycle): Avatar content hierarchy must deallocate")
            
            weak var weakTodoPanel: NSWindow?
            weak var weakTodoContentView: NSView?
            autoreleasepool {
                todoButton.presentDropdownForLifecycleTest()
                Self.drainMainRunLoop(cycles: 2)
                #expect(todoButton.hasAllocatedDropdownPanel == true)
                #expect(todoButton.hasActiveMonitors == true)
                
                let child = hostWindow.childWindows?.first
                #expect(child != nil, "Cycle \(cycle): Todo dropdown NSPanel must attach")
                child?.contentView?.layoutSubtreeIfNeeded()
                weakTodoPanel = child
                weakTodoContentView = child?.contentView
                
                todoButton.closeDropdownForLifecycleTest()
            }
            Self.drainMainRunLoop(cycles: 3)
            #expect(todoButton.hasAllocatedDropdownPanel == false)
            #expect(todoButton.hasActiveMonitors == false)
            #expect(weakTodoPanel == nil, "Cycle \(cycle): Todo NSPanel must deallocate")
            #expect(weakTodoContentView == nil, "Cycle \(cycle): Todo content hierarchy must deallocate")
        }
        
        // Detaching buttons from window while open must immediately tear down panels & monitors
        avatarButton.presentFloatingPanelForLifecycleTest()
        todoButton.presentDropdownForLifecycleTest()
        #expect(avatarButton.hasAllocatedFloatingPanel == true)
        #expect(todoButton.hasAllocatedDropdownPanel == true)
        avatarButton.removeFromSuperview()
        todoButton.removeFromSuperview()
        Self.drainMainRunLoop(cycles: 2)
        #expect(avatarButton.hasAllocatedFloatingPanel == false)
        #expect(avatarButton.hasActiveMonitors == false)
        #expect(todoButton.hasAllocatedDropdownPanel == false)
        #expect(todoButton.hasActiveMonitors == false)
        
        // Zero idle timer wakeups when popovers are closed or settled
        let now = Date()
        #expect(IdleRenderPolicy.todoRefreshInterval(for: [], now: now) == nil)
        let pausedSchedule = GatedPeriodicTimelineSchedule(from: now, by: 1.0, paused: true)
        var entries = pausedSchedule.entries(from: now, mode: .normal)
        #expect(entries.next() != nil)
        #expect(entries.next() == nil)
        #expect(IdleRenderPolicy.shouldAnimateAmbientStage(
            hasContent: true,
            isInteracting: false,
            isSettled: true,
            reduceMotion: false,
            isAppActive: true,
            isWindowVisible: true
        ) == false)
        
        AnalyticsManager.shared.cancelInFlightRefreshTasks()
    }
    
    
    // MARK: - T4-05: SidebarSettingsWindowController Pane Switches + 10x Open->Close Teardown
    
    @MainActor
    @Test func sidebarSettingsWindowControllerTearsDownPanesMetalAndKeyMonitorsAcross10Cycles() {
        let controller = SidebarSettingsWindowController()
        defer { controller.close() }
        guard let window = controller.window else {
            Issue.record("SidebarSettingsWindowController must own a window")
            return
        }
        #expect(controller.isSwiftUIContentMounted == false)
        
        let panesToCycle: [SidebarSettingsItem] = [.profile, .models, .bots, .keyBindings, .pass]
        for cycle in 0..<10 {
            weak var weakHostingVC: NSViewController?
            weak var weakMTKView: MTKView?
            autoreleasepool {
                controller.showWindow(nil)
                #expect(controller.isSwiftUIContentMounted == true)
                weakHostingVC = window.contentViewController
                
                for pane in panesToCycle {
                    controller.settingsState.selectedItem = pane
                    window.contentViewController?.view.layoutSubtreeIfNeeded()
                    Self.drainMainRunLoop(cycles: 1)
                    if pane == .pass, let root = window.contentViewController?.view {
                        weakMTKView = Self.findFirstDescendant(of: MTKView.self, in: root)
                    }
                }
                
                controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
                window.orderOut(nil)
            }
            Self.drainMainRunLoop(cycles: 4)
            #expect(controller.isSwiftUIContentMounted == false)
            #expect(weakHostingVC == nil, "Cycle \(cycle): Settings NSHostingController must deallocate on close")
            #expect(weakMTKView == nil, "Cycle \(cycle): CotPass MTKView must deallocate and release drawables on close")
        }
        
        // Verify KeyBindingModel recording monitor & command tree tear down cleanly across 10 cycles
        for cycle in 0..<10 {
            let kbModel = KeyBindingModel()
            kbModel.load()
            let firstRow = kbModel.curatedSections().first?.rows.first
            if let item = firstRow?.item {
                kbModel.startRecording(item)
                #expect(kbModel.hasActiveKeyMonitor == true, "Cycle \(cycle): KeyBindingModel must attach key monitor")
                #expect(kbModel.recordingItemID != nil)
            }
            kbModel.teardownOnClose()
            #expect(kbModel.hasActiveKeyMonitor == false, "Cycle \(cycle): KeyBindingModel must remove key monitor")
            #expect(kbModel.recordingItemID == nil)
            #expect(kbModel.tree.isEmpty)
        }
    }
    
    
    // MARK: - T4-06: 5-Center Marathon (8x5 Cycles) Footprint Residual & Zero-Idle-Wakeup Governance
    
    private final class WeakLifecycleRef {
        weak var object: AnyObject?
        let label: String
        
        init(_ object: AnyObject, label: String) {
            self.object = object
            self.label = label
        }
    }
    
    
    @MainActor
    private static func runSingleFiveCenterCycle(
        cycleLabel: String,
        window: NSWindow,
        contentVC: ContentViewController,
        butlerHostWindow: NSWindow,
        butlerButton: ToolbarButlerBotButtonView,
        settingsController: SidebarSettingsWindowController,
        webHostWindow: NSWindow
    ) -> [WeakLifecycleRef] {
        var refs: [WeakLifecycleRef] = []
        
        // 1. Document Center + Weekly Report Center in-window stages
        autoreleasepool {
            contentVC.showInWindowCenter(.documents)
            contentVC.view.layoutSubtreeIfNeeded()
            Self.drainMainRunLoop(cycles: 2)
            if let host = contentVC.view.subviews.first(where: { String(describing: type(of: $0)).contains("NSHostingView") }) {
                refs.append(WeakLifecycleRef(host, label: "\(cycleLabel):DocumentCenterHost"))
            }
            contentVC.hideInWindowCenter()
            contentVC.view.layoutSubtreeIfNeeded()
            
            contentVC.showInWindowCenter(.weeklyReports)
            contentVC.view.layoutSubtreeIfNeeded()
            Self.drainMainRunLoop(cycles: 2)
            if let host = contentVC.view.subviews.first(where: { String(describing: type(of: $0)).contains("NSHostingView") }) {
                refs.append(WeakLifecycleRef(host, label: "\(cycleLabel):WeeklyReportHost"))
            }
            contentVC.hideInWindowCenter()
            contentVC.view.layoutSubtreeIfNeeded()
        }
        
        // 2. Analytics Dashboard stage
        autoreleasepool {
            contentVC.showInWindowCenter(.dashboard)
            contentVC.view.layoutSubtreeIfNeeded()
            Self.drainMainRunLoop(cycles: 2)
            if let host = contentVC.view.subviews.first(where: { String(describing: type(of: $0)).contains("NSHostingView") }) {
                refs.append(WeakLifecycleRef(host, label: "\(cycleLabel):AnalyticsDashboardHost"))
            }
            AnalyticsDashboardWindowController.shared.closeInWindow(preferredWindow: window)
            contentVC.view.layoutSubtreeIfNeeded()
        }
        
        // 3. Butler Floating NSPanel + WKWebView
        autoreleasepool {
            butlerButton.presentFloatingPanelForLifecycleTest()
            Self.drainMainRunLoop(cycles: 2)
            if let panel = butlerHostWindow.childWindows?.first {
                panel.contentView?.layoutSubtreeIfNeeded()
                Self.drainMainRunLoop(cycles: 1)
                refs.append(WeakLifecycleRef(panel, label: "\(cycleLabel):ButlerFloatingPanel"))
                if let root = panel.contentView,
                   let webView = Self.findFirstDescendant(of: WKWebView.self, in: root) {
                    refs.append(WeakLifecycleRef(webView, label: "\(cycleLabel):ButlerWebView"))
                }
            }
            butlerButton.destroyFloatingPanelForLifecycleTest()
        }
        
        // 4. Sidebar Settings Window (.profile -> .models -> .keyBindings -> .pass Metal MTKView)
        if let settingsWindow = settingsController.window {
            autoreleasepool {
                settingsController.showWindow(nil)
                if let hostVC = settingsWindow.contentViewController {
                    refs.append(WeakLifecycleRef(hostVC, label: "\(cycleLabel):SettingsHostVC"))
                }
                for pane in [SidebarSettingsItem.profile, .models, .keyBindings, .pass] {
                    settingsController.settingsState.selectedItem = pane
                    settingsWindow.contentViewController?.view.layoutSubtreeIfNeeded()
                    Self.drainMainRunLoop(cycles: 1)
                    if pane == .pass,
                       let root = settingsWindow.contentViewController?.view,
                       let mtk = Self.findFirstDescendant(of: MTKView.self, in: root) {
                        refs.append(WeakLifecycleRef(mtk, label: "\(cycleLabel):CotPassMTKView"))
                    }
                }
                settingsController.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: settingsWindow))
                settingsWindow.orderOut(nil)
            }
        }
        
        // 5. Standalone BeautifulAgent WebUI + callback closure sentinel
        autoreleasepool {
            let controller = BeautifulAgentWebController()
            let sentinel = ClosureCaptureSentinel()
            refs.append(WeakLifecycleRef(controller, label: "\(cycleLabel):WebUIController"))
            refs.append(WeakLifecycleRef(sentinel, label: "\(cycleLabel):WebUICallbackSentinel"))
            
            var callbacks = BeautifulAgentWebActionCallbacks()
            callbacks.onSend = { [sentinel] _, _ in _ = sentinel }
            controller.registerAsButlerPanel()
            
            let payload = BeautifulAgentHostStatePayload(
                mode: "butler", isDark: true, locale: "zh", botName: "曜", botNickname: "总管",
                botAvatarDataURL: nil, piAvailable: false, piStatusLabel: nil, sessions: [],
                activeSessionID: "m-\(cycleLabel)",
                messages: [BeautifulAgentMessagePayload(id: "msg", role: "assistant", text: String(repeating: "Marathon ", count: 64))],
                isStreaming: false, streamingStatusLabel: nil, errorMessage: nil, placeholder: "输入问题",
                availableModels: [], selectedModelID: "deepseek-chat", selectedModelTitle: "DeepSeek",
                suggestions: [], contextSources: [], slashCommands: []
            )
            let rep = BeautifulAgentWebView(state: payload, controller: controller, callbacks: callbacks, cornerRadius: 12)
            let coord = rep.makeCoordinator()
            let host = NSHostingController(rootView: rep)
            webHostWindow.contentViewController = host
            host.view.layoutSubtreeIfNeeded()
            Self.drainMainRunLoop(cycles: 2)
            if let webView = Self.findFirstDescendant(of: WKWebView.self, in: host.view) {
                refs.append(WeakLifecycleRef(webView, label: "\(cycleLabel):StandaloneWebUIWebView"))
                BeautifulAgentWebView.dismantleNSView(webView, coordinator: coord)
            }
            webHostWindow.contentViewController = NSViewController()
        }
        
        MemoryPressureCoordinator.shared.purgeAll()
        Self.drainMainRunLoop(cycles: 4)
        return refs
    }
    
    
    @MainActor
    @Test func fiveCenterMarathonOpenClosePurgeBoundsFootprintAndZeroIdleWakeups() {
        BeautifulAgentWebController.resetButlerTabRouting()
        
        let doc = Document()
        doc.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "# Marathon Memory Governance\nContent body.")
        let wc = DocumentWindowController(document: doc)
        wc.window?.isReleasedWhenClosed = false
        defer { wc.close() }
        
        guard let window = wc.window,
              let contentVC = wc.workspaceContentViewController
        else {
            Issue.record("DocumentWindowController must provide window and workspaceContentViewController")
            return
        }
        contentVC.loadViewIfNeeded()
        window.setContentSize(NSSize(width: 1180, height: 780))
        contentVC.view.layoutSubtreeIfNeeded()
        
        let butlerHostWindow = NSWindow(
            contentRect: NSRect(x: 60, y: 60, width: 900, height: 620),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        butlerHostWindow.isReleasedWhenClosed = false
        defer { butlerHostWindow.close() }
        let butlerBar = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 620))
        butlerHostWindow.contentView = butlerBar
        let butlerButton = ToolbarButlerBotButtonView(frame: NSRect(x: 760, y: 580, width: 88, height: 28))
        butlerBar.addSubview(butlerButton)
        butlerBar.layoutSubtreeIfNeeded()
        
        let settingsController = SidebarSettingsWindowController()
        defer { settingsController.close() }
        
        let webHostWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        webHostWindow.isReleasedWhenClosed = false
        defer { webHostWindow.close() }
        
        // Warm-up cycle primes singleton Metal shaders, WebKit process pool, and SQLite statement caches
        let warmupRefs = Self.runSingleFiveCenterCycle(
            cycleLabel: "warmup",
            window: window,
            contentVC: contentVC,
            butlerHostWindow: butlerHostWindow,
            butlerButton: butlerButton,
            settingsController: settingsController,
            webHostWindow: webHostWindow
        )
        Self.drainMainRunLoop(cycles: 6)
        #expect(warmupRefs.count >= 8)
        #expect(warmupRefs.allSatisfy { $0.object == nil })
        
        let warmFootprintBytes = Self.currentPhysFootprintBytes()
        var marathonRefs: [WeakLifecycleRef] = []
        
        for cycle in 0..<8 {
            let cycleRefs = Self.runSingleFiveCenterCycle(
                cycleLabel: "cycle-\(cycle)",
                window: window,
                contentVC: contentVC,
                butlerHostWindow: butlerHostWindow,
                butlerButton: butlerButton,
                settingsController: settingsController,
                webHostWindow: webHostWindow
            )
            #expect(cycleRefs.count >= 8, "Cycle \(cycle): All 5 centers and WebUI/Metal views must mount")
            marathonRefs.append(contentsOf: cycleRefs)
            
            #expect(contentVC.activeCenter == nil)
            #expect(AnalyticsManager.shared.activeRefreshTaskCount == 0)
            #expect(butlerButton.hasAllocatedFloatingPanel == false)
            #expect(butlerButton.hasActiveMonitors == false)
            #expect(BeautifulAgentWebController.registeredButlerPanelCount == 0)
            #expect(settingsController.isSwiftUIContentMounted == false)
        }
        
        MemoryPressureCoordinator.shared.purgeAll()
        Self.drainMainRunLoop(cycles: 6)
        
        let leakedLabels = marathonRefs.filter { $0.object != nil }.map(\.label)
        #expect(leakedLabels.isEmpty, "Marathon leaked objects: \(leakedLabels)")
        
        let finalFootprintBytes = Self.currentPhysFootprintBytes()
        let warmMB = Double(warmFootprintBytes) / (1024.0 * 1024.0)
        let finalMB = Double(finalFootprintBytes) / (1024.0 * 1024.0)
        let deltaMB = Double(Int64(finalFootprintBytes) - Int64(warmFootprintBytes)) / (1024.0 * 1024.0)
        print(String(
            format: "[T4-06-BENCH] marathon_8x5_centers tracked=%d leaked=%d warm_mb=%.2f final_mb=%.2f delta_mb=%+.2f",
            marathonRefs.count, leakedLabels.count, warmMB, finalMB, deltaMB
        ))
        #expect(deltaMB < 48.0, "Post-purge phys_footprint delta (\(String(format: "%.2f", deltaMB)) MB) must remain bounded (< 48 MB)")
        
        // Enforce resting idle zero-timer wakeup invariants after marathon teardown
        let now = Date()
        #expect(IdleRenderPolicy.todoRefreshInterval(for: [], now: now) == nil)
        #expect(IdleRenderPolicy.shouldAnimateOrb(
            state: .idle, isSettled: true, isHovering: false,
            reduceMotion: false, explicitlyPaused: false, isAppActive: true, isWindowVisible: true
        ) == false)
        #expect(IdleRenderPolicy.shouldAnimateAmbientStage(
            hasContent: true, isInteracting: false, isSettled: true,
            reduceMotion: false, isAppActive: true, isWindowVisible: true
        ) == false)
        var pausedEntries = GatedPeriodicTimelineSchedule(from: now, by: 0.5, paused: true).entries(from: now, mode: .normal)
        #expect(pausedEntries.next() != nil)
        #expect(pausedEntries.next() == nil)
    }
}
