//
//  OvernightDeepModuleTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import Foundation
import Observation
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
}
