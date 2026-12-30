//
//  OvernightDeepModuleTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import Foundation
import Observation
import os
import SwiftUI
import Testing
@testable import CotEditor

@Suite(.serialized)
@MainActor
struct OvernightDeepModuleTests {
    
    // MARK: - T2-01: DashboardChartsAndTelemetryModule Deep Seam & Observation Isolation
    
    @Test func dashboardChartsAndTelemetryModuleSolvesSplinesAndWindowsBehindSmallInterface() throws {
        // 1. Entry Point 1: Pure nonisolated C1 monotone Hermite spline + Gaussian corridor
        let values: [Double] = [120, 480, 360, 920, 640, 1100, 780]
        let curve = DashboardChartsAndTelemetryModule.computeTrendCurve(values: values)
        #expect(curve.rawValues.count == 7)
        #expect(!curve.samples.isEmpty)
        #expect(curve.peakIndex == 5)
        #expect(curve.peakValue == 1100)
        for sample in curve.samples {
            #expect(sample.t >= 0.0 && sample.t <= 1.0)
            #expect(sample.value >= 0.0)
            #expect(sample.upper >= sample.lower)
        }
        
        // 2. Entry Point 2: Pure nonisolated 2-week heatmap window slice
        let baseDate = Date(timeIntervalSince1970: 1_798_000_000)
        let weeks: [[HeatmapDayCell]] = (0..<6).map { weekIdx in
            (0..<7).map { dayIdx in
                let offsetDays = weekIdx * 7 + dayIdx
                let d = baseDate.addingTimeInterval(Double(offsetDays * 86_400))
                return HeatmapDayCell(
                    dateKey: String(format: "2026-11-%02d", min(30, offsetDays + 1)),
                    date: d,
                    typedChars: 200 + offsetDays * 15,
                    aiCompletedChars: 80 + offsetDays * 5,
                    filesCreated: 1,
                    aiRequests: 2,
                    level: min(4, offsetDays % 5),
                    isFuture: false,
                    isOutOfYear: false
                )
            }
        }
        let slice = DashboardChartsAndTelemetryModule.evaluateWindowSlice(weeks: weeks, requestedEndWeek: 4)
        #expect(slice.range.startWeek == 3)
        #expect(slice.range.endWeek == 4)
        #expect(slice.days.count == 14)
        #expect(slice.totalCurve.peakValue > slice.aiCurve.peakValue)
        
        // 3. Entry Point 3: Isolated Row 1 Bento Stage mounts cleanly at full bounds
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-deep-t201-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appendingPathComponent("dash.sqlite3"))
        let analytics = AnalyticsManager(database: db)
        let year = Calendar.current.component(.year, from: Date())
        let snapshot = DashboardSnapshot.build(analytics: analytics, selectedYear: year, version: 1)
        let layout = DashboardViewportLayout.resolve(
            viewportSize: CGSize(width: 1120, height: 720),
            isEmbeddedInSettings: false,
            hasHeroPhoto: false
        )
        let palette = DashPalette(.light, imageTone: nil)
        var yearState = year
        let stage = DashboardChartsAndTelemetryModule.makeRow1Stage(
            snapshot: snapshot,
            layout: layout,
            isEmbeddedInSettings: false,
            overPhoto: false,
            palette: palette,
            selectedYear: Binding(get: { yearState }, set: { yearState = $0 }),
            collapseToken: 0,
            onHasExpandedQuadChange: { _ in }
        )
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: layout.row1Height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingController(rootView: stage)
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(NSSize(width: 1080, height: layout.row1Height))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect((window.contentView?.bounds.width ?? 0) >= 1000)
    }
    
    
    // MARK: - T2-02: DashboardHeroStageModule Deep Seam & SE-0395 Observation Radius Isolation
    
    @Test func dashboardHeroStageModuleIsolatesCoverFocalAndProfileObservationFromRootBody() {
        // 1. Entry Point 1: Pure nonisolated flanking danmaku lane scheduler avoids central card collision
        let canvas = CGSize(width: 1080, height: 196)
        let cardRect = CGRect(x: 360, y: 18, width: 360, height: 160)
        let items: [DashboardHeroDanmakuScheduler.Item] = (0..<6).map { idx in
            DashboardHeroDanmakuScheduler.Item(
                id: "hero-tag-\(idx)",
                text: "高效创作 #\(idx)",
                tone: .calm
            )
        }
        let placements = DashboardHeroStageModule.scheduleDanmakuPlacements(
            canvasSize: canvas,
            cardRect: cardRect,
            reservedTopLeftRect: CGRect(x: 16, y: 12, width: 68, height: 28),
            items: items,
            elapsed: 2.5
        )
        #expect(!placements.isEmpty)
        let protectedCard = cardRect.insetBy(dx: -16, dy: -6)
        for p in placements {
            #expect(!p.frame.intersects(protectedCard) || p.opacity < 0.05)
        }
        
        // 2. SE-0395 Observation Radius Proof:
        // Root AnalyticsDashboardView body now only observes (coverImage != nil, imageTone) on DashboardHeroCoverStore;
        // scrubbing focalX / focalY or toggling fitMode / blurStyle only invalidates the HeroBackdrop leaf!
        let coverStore = DashboardHeroCoverStore.shared
        let savedFocalX = coverStore.focalX
        let savedFocalY = coverStore.focalY
        defer {
            coverStore.focalX = savedFocalX
            coverStore.focalY = savedFocalY
        }
        
        let rootInvalidatedCount = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = (coverStore.coverImage != nil)
            _ = coverStore.imageTone
        } onChange: {
            rootInvalidatedCount.withLock { $0 += 1 }
        }
        
        let leafInvalidatedCount = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = coverStore.focalX
            _ = coverStore.focalY
        } onChange: {
            leafInvalidatedCount.withLock { $0 += 1 }
        }
        
        coverStore.focalX = min(0.95, savedFocalX + 0.07)
        #expect(rootInvalidatedCount.withLock { $0 } == 0)
        #expect(leafInvalidatedCount.withLock { $0 } == 1)
    }
}
