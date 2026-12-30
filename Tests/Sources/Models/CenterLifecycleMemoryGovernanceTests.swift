//
//  CenterLifecycleMemoryGovernanceTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import Darwin
import Foundation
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
}
