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
    
    
    // MARK: - T2-03: ConstellationStarMapModule Deep Seam & 120Hz Pan/Zoom Observation Isolation
    
    @Test func constellationStarMapModuleSolvesLayoutSearchAndIsolates120HzPanObservation() {
        // 1. Entry Point 1: Pure deterministic O(N) bidirectional tree & orbital layout
        let clusters: [StarMapClusterNode] = (0..<3).map { cIdx in
            let leaves: [StarMapLeafNode] = (0..<4).map { lIdx in
                StarMapLeafNode(
                    id: "leaf-\(cIdx)-\(lIdx)",
                    clusterID: "cluster-\(cIdx)",
                    title: "架构演进笔记 \(cIdx)-\(lIdx)",
                    metaLine: "1.2k 字 · 今天",
                    statusBadge: lIdx == 0 ? "置顶" : nil,
                    dotColor: .accentColor,
                    weight: 1.0,
                    isHighlighted: false
                )
            }
            return StarMapClusterNode(
                id: "cluster-\(cIdx)",
                title: "专题 \(cIdx)",
                countText: "\(leaves.count)",
                accent: .accentColor,
                isCollapsed: cIdx == 2,
                leaves: leaves,
                timelineLabel: "2026-12"
            )
        }
        
        let timelineLayout = ConstellationStarMapModule.computeLayout(clusters: clusters, style: .timeline)
        #expect(timelineLayout.clusters.count == 3)
        #expect(timelineLayout.leaves.count == 8) // cluster-2 is collapsed
        #expect(timelineLayout.usesTimelineSpine)
        
        let orbitalLayout = ConstellationStarMapModule.computeLayout(clusters: clusters, style: .orbital)
        #expect(orbitalLayout.usesOrbitalLayout)
        #expect(orbitalLayout.leaves.count == 8)
        
        // 2. Entry Point 2: Multi-keyword ranked corpus search & snippet extraction
        let corpus: [ConstellationStarMapModule.SearchableCorpusItem] = [
            .init(id: "doc:1", title: "SwiftUI Deep Module 指南", category: "架构", metadata: "/docs/deep.md", content: "通过极窄接口隔离 120Hz panOffset 与观察半径。"),
            .init(id: "doc:2", title: "日常随笔", category: "草稿", metadata: "/docs/note.md", content: "今天天气不错。"),
            .init(id: "doc:3", title: "星图布局笔记", category: "架构", metadata: "/docs/starmap.md", content: "Deep Module 让 panOffset 只触发局部 Canvas 重绘。"),
        ]
        let searchResult = ConstellationStarMapModule.searchCorpus(corpus, query: "Deep panOffset")
        #expect(searchResult.hits.count == 2)
        #expect(searchResult.hits.first?.id == "doc:1") // title hit boosts doc:1 above doc:3
        #expect(searchResult.evaluationsByID["doc:2"] == nil)
        
        // 3. Entry Point 3 & SE-0395 120Hz Pan Observation Isolation:
        // Mutating camera.panOffset 120 times does NOT invalidate quantizedZoomPercent HUD observers!
        let camera = StarMapCameraState()
        let zoomHUDInvalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = camera.quantizedZoomPercent
        } onChange: {
            zoomHUDInvalidations.withLock { $0 += 1 }
        }
        
        let canvasStageInvalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = camera.panOffset
        } onChange: {
            canvasStageInvalidations.withLock { $0 += 1 }
        }
        
        for frame in 1...120 {
            camera.panOffset = CGSize(width: CGFloat(frame) * 1.5, height: CGFloat(frame) * -0.75)
        }
        #expect(zoomHUDInvalidations.withLock { $0 } == 0)
        #expect(canvasStageInvalidations.withLock { $0 } == 1)
        
        // Mount stage via Entry Point 3 to verify clean view hierarchy layout
        let stage = ConstellationStarMapModule.makeStage(
            hubTitle: "知识星图",
            hubSubtitle: "8 篇文档",
            clusters: clusters,
            selectedLeafID: "leaf-0-0",
            focusedClusterID: nil,
            searchQuery: "",
            onSelectLeaf: { _ in },
            onDoubleClickLeaf: { _ in },
            onToggleCluster: { _ in },
            clusterContextMenu: { _ in EmptyView() },
            leafContextMenu: { _ in EmptyView() }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingController(rootView: stage)
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(NSSize(width: 960, height: 640))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect((window.contentView?.bounds.width ?? 0) == 960)
    }
}
