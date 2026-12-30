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
    
    
    // MARK: - T2-04: ButlerAuxiliaryPanelsModule Deep Seam & Streaming Chrome Isolation
    
    @Test func butlerAuxiliaryPanelsModuleSynthesizesPoliciesDelegationAndWindowsBehindThreeEntries() {
        // 1. Entry Point 1: Pure deterministic policy calibration report synthesis
        let baseTime = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = ButlerAuxiliaryPanelsModule.evaluatePolicyCalibration(
            meetingRounds: [
                ["我们先看架构边界", "架构边界应该收敛到三个入口"],
                ["性能回归需要看 p95", "p95 指标已经稳定"],
            ],
            memoryWrites: (0..<8).map { baseTime.addingTimeInterval(Double($0) * 600) },
            automationGaps: [180, 240, 300, 360, 420, 600],
            delegationAttempts: [(1, true), (2, true), (1, true), (3, false)],
            current: [:]
        )
        #expect(rows.count == 4)
        #expect(rows.map(\.id).contains(CotLocalDatabase.ConfigKey.delegationMaxAttempts))
        
        // 2. Entry Point 2: Pure delegated-task action availability state machine
        let failedRetryable = ButlerAuxiliaryPanelsModule.evaluateDelegatedTaskAvailability(
            phase: .failed,
            attempt: 1,
            workspacePath: "/tmp/worktree-a",
            worktreeExists: true,
            maxAttempts: 3
        )
        #expect(failedRetryable.canLand)
        #expect(failedRetryable.canClean)
        #expect(failedRetryable.canRetry)
        #expect(failedRetryable.canReveal)
        
        let runningNoWorktree = ButlerAuxiliaryPanelsModule.evaluateDelegatedTaskAvailability(
            phase: .running,
            attempt: 1,
            workspacePath: "",
            worktreeExists: false,
            maxAttempts: 3
        )
        #expect(!runningNoWorktree.canLand)
        #expect(!runningNoWorktree.canClean)
        #expect(!runningNoWorktree.canRetry)
        #expect(!runningNoWorktree.canReveal)
        
        // 3. Entry Point 3: Standalone utility window factory for all 5 panels
        let memoryWin = ButlerAuxiliaryPanelsModule.makeAuxiliaryWindow(for: .memoryHistory)
        defer { memoryWin.close() }
        memoryWin.contentView?.layoutSubtreeIfNeeded()
        #expect((memoryWin.contentView?.bounds.width ?? 0) >= 420)
        
        let calibWin = ButlerAuxiliaryPanelsModule.makeAuxiliaryWindow(for: .policyCalibration(onClose: {}))
        defer { calibWin.close() }
        calibWin.contentView?.layoutSubtreeIfNeeded()
        #expect((calibWin.contentView?.bounds.width ?? 0) >= 540)
        
        // 4. SE-0395 Streaming & Badge Observation Isolation Proof:
        // ButlerToolbarIdentityChromeLeaf only observes (nickname, name, customAvatarImage),
        // while ButlerToolbarStreamingBadgeLeaf observes (isStreaming, totalUnreadCount, journalService.revision).
        let butler = CotButlerManager.shared
        let journal = ProactiveDailyJournalService.shared
        
        let identityInvalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = butler.nickname
            _ = butler.name
            _ = butler.customAvatarImage
        } onChange: {
            identityInvalidations.withLock { $0 += 1 }
        }
        
        let badgeInvalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = butler.isStreaming
            _ = butler.totalUnreadCount
            _ = journal.revision
        } onChange: {
            badgeInvalidations.withLock { $0 += 1 }
        }
        
        journal.reloadFromDatabase()
        #expect(identityInvalidations.withLock { $0 } == 0)
        #expect(badgeInvalidations.withLock { $0 } == 1)
    }
    
    
    // MARK: - T2-05: AvatarColorAndDanmakuModule & ToolbarTodoCapsuleModule Deep Seams
    
    @Test func avatarAndTodoToolbarModulesIsolateTodoMutationsFromAvatarPopover() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        
        // 1. AvatarColorAndDanmakuModule Entry Points 1 & 2
        let profile = UserProfileManager.shared.activeProfile
        let visuals = AvatarColorAndDanmakuModule.resolveAmbientVisuals(for: profile, image: nil)
        #expect(visuals.palette.primary != .clear)
        
        let tags: [UserPersonalityTag] = (0..<6).map { idx in
            UserPersonalityTag(
                id: "orbit-\(idx)",
                label: "深模块 #\(idx)",
                explanation: "细粒度观察半径",
                tone: idx.isMultiple(of: 2) ? .calm : .sharp
            )
        }
        let scheduled = AvatarColorAndDanmakuModule.scheduleOrbitTags(tags, elapsed: 1.8)
        #expect(scheduled.count == 6)
        for item in scheduled {
            #expect(abs(item.y) >= 34) // Strictly clears central 68x68 avatar sanctuary
        }
        
        // 2. ToolbarTodoCapsuleModule Entry Points 1, 2 & 3
        let ddl15 = ToolbarTodoCapsuleModule.resolveQuickDeadline(.min15, from: now)
        #expect(ddl15 == now.addingTimeInterval(15 * 60))
        #expect(ToolbarTodoCapsuleModule.resolveQuickDeadline(.none, from: now) == nil)
        
        let dueSoon = UserReminder(
            id: "todo-1",
            title: "收敛深模块接口",
            notes: "",
            dueDate: now.addingTimeInterval(420),
            dueDayKey: "2027-01-15",
            priority: .high,
            isCompleted: false,
            createdAt: now.addingTimeInterval(-600),
            completedAt: nil,
            isPinned: true,
            hasDeadline: true
        )
        let snapshot = ToolbarTodoCapsuleModule.evaluateCapsuleSnapshot(todos: [dueSoon], now: now)
        #expect(snapshot.prioritizedTodos.count == 1)
        #expect(snapshot.topUrgencyLevel == 3)
        #expect(snapshot.topBadgeText != nil)
        #expect(snapshot.topCountdownProgress > 0.08 && snapshot.topCountdownProgress <= 1.0)
        
        let todoButton = ToolbarTodoCapsuleModule.makeToolbarButtonView()
        #expect(todoButton.intrinsicContentSize.height == 28)
        
        // 3. SE-0395 Observation Radius Proof:
        // UserProfilePopoverView root body now observes ONLY UserProfileManager.activeProfile (zero AnalyticsManager dependency),
        // while ToolbarCapsuleTodoTriggerView observes AnalyticsManager.pinnedTodos.
        let profileMgr = UserProfileManager.shared
        let analytics = AnalyticsManager.shared
        
        let avatarRootInvalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = profileMgr.activeProfile
        } onChange: {
            avatarRootInvalidations.withLock { $0 += 1 }
        }
        
        let todoCapsuleInvalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = analytics.pinnedTodos
        } onChange: {
            todoCapsuleInvalidations.withLock { $0 += 1 }
        }
        
        analytics.addPinnedTodo(title: "测试隔离待办", deadline: now.addingTimeInterval(900))
        if let added = analytics.pinnedTodos.first(where: { $0.title == "测试隔离待办" }) {
            analytics.unpinReminder(id: added.id)
        }
        #expect(avatarRootInvalidations.withLock { $0 } == 0)
        #expect(todoCapsuleInvalidations.withLock { $0 } == 1)
    }
    
    
    // MARK: - T2-06: CotDatabaseRecordCodec Deep Seam & No-Op @Observable Write Narrowing
    
    @Test func cotDatabaseRecordCodecDecodesRowsAndSuppressesNoOpLargeConfigObservation() throws {
        // 1. Entry Point 1: Deterministic FNV-1a 64-bit payload fingerprint & >4KB deferred classification
        let smallFP = CotDatabaseRecordCodec.fingerprint("compact-config")
        let largePayload = String(repeating: "{\"node\":\"deep-module-seam\",\"ok\":true}\n", count: 160)
        let largeFP = CotDatabaseRecordCodec.fingerprint(largePayload)
        #expect(!smallFP.isDeferredLargePayload)
        #expect(largeFP.isDeferredLargePayload)
        #expect(largeFP == CotDatabaseRecordCodec.fingerprint(largePayload))
        #expect(largeFP != smallFP)
        
        // 2. Entry Point 3: Off-thread weekly report period & Markdown template synthesis (zero DateFormatter)
        let refDate = Date(timeIntervalSince1970: 1_800_000_000)
        let periodResp = try CotDatabaseRecordCodec.resolveWeeklyReports(
            .periodInfo(referenceDate: refDate, weekOffset: 0)
        )
        let info = try #require(periodResp.periodInfo)
        #expect(info.yearMonth.count == 6)
        #expect(info.periodLabel.contains("-"))
        
        let templateResp = try CotDatabaseRecordCodec.resolveWeeklyReports(
            .composeTemplate(author: "陈明扬", periodLabel: info.periodLabel, fragments: "完成深模块拆解\n压降观察半径")
        )
        #expect(templateResp.templateMarkdown.contains("# 陈明扬-周报-\(info.periodLabel)"))
        #expect(templateResp.templateMarkdown.contains("1. 完成深模块拆解"))
        
        // 3. Entry Point 2 (Typed RowSchema decoding) & SE-0395 No-Op Write Narrowing on CotLocalDatabase
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-deep-t206-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appendingPathComponent("codec.sqlite3"))
        db.saveDocument(
            id: "doc:codec-1",
            title: "数据库深模块契约",
            filePath: nil,
            syntax: "Markdown",
            content: "验证 RowSchema 解码与大配置无操作写入消减。",
            groupName: "架构"
        )
        let fetched = try #require(db.fetchDocumentRecord(id: "doc:codec-1", filePath: nil))
        #expect(fetched.title == "数据库深模块契约")
        #expect(fetched.groupName == "架构")
        
        // Seed both a small (<4KB) and a large (>4KB deferred) config entry
        db.set("v1", forKey: "test.small.key")
        db.set(largePayload, forKey: "test.large.snapshot")
        let settledRevision = db.configRevision
        
        let configInvalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = db.configRevision
        } onChange: {
            configInvalidations.withLock { $0 += 1 }
        }
        
        // Repeated identical writes (both inline and >4KB deferred!) must be elided with 0 @Observable invalidations
        db.set("v1", forKey: "test.small.key")
        db.set(largePayload, forKey: "test.large.snapshot")
        db.set(largePayload, forKey: "test.large.snapshot")
        #expect(db.configRevision == settledRevision)
        #expect(configInvalidations.withLock { $0 } == 0)
        
        // Actual payload mutation must immediately advance configRevision and notify observers once
        let mutatedLargePayload = largePayload + "// updated\n"
        db.set(mutatedLargePayload, forKey: "test.large.snapshot")
        #expect(db.configRevision == settledRevision + 1)
        #expect(configInvalidations.withLock { $0 } == 1)
        #expect(db.string(forKey: "test.large.snapshot") == mutatedLargePayload)
    }
}
