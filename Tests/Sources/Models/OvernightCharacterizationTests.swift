//
//  OvernightCharacterizationTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import Foundation
import LineEnding
import SwiftUI
import Testing
@testable import CotEditor

@Suite(.serialized)
@MainActor
struct OvernightCharacterizationTests {
    
    // MARK: - 1. DocumentWindowController & DocumentViewController Characterization
    
    @Test func toolbarFactoryAndMenuValidationPreserveExactContracts() throws {
        let doc = Document()
        let windowController = DocumentWindowController(document: doc)
        defer { windowController.close() }
        
        let toolbar = NSToolbar(identifier: "CharacterizationToolbar")
        let allowedIdentifiers = windowController.toolbarAllowedItemIdentifiers(toolbar)
        #expect(allowedIdentifiers.count >= 12)
        
        for identifier in allowedIdentifiers where identifier != .space && identifier != .flexibleSpace {
            let item = windowController.toolbar(toolbar, itemForItemIdentifier: identifier, willBeInsertedIntoToolbar: false)
            #expect(item != nil, "Expected non-nil toolbar item for \(identifier.rawValue)")
            #expect(item?.itemIdentifier == identifier)
        }
        
        let docVC = try #require(windowController.documentViewController)
        docVC.loadViewIfNeeded()
        
        let lockItem = NSMenuItem(title: "", action: #selector(DocumentViewController.toggleEditable), keyEquivalent: "")
        #expect(docVC.validateUserInterfaceItem(lockItem) == true)
        #expect(!lockItem.title.isEmpty)
        
        let lineNumItem = NSMenuItem(title: "", action: #selector(DocumentViewController.toggleLineNumber), keyEquivalent: "")
        _ = docVC.validateUserInterfaceItem(lineNumItem)
        #expect(!lineNumItem.title.isEmpty)
        
        let wrapItem = NSMenuItem(title: "", action: #selector(DocumentViewController.toggleLineWrap), keyEquivalent: "")
        _ = docVC.validateUserInterfaceItem(wrapItem)
        #expect(!wrapItem.title.isEmpty)
        
        let closeSplitItem = NSMenuItem(title: "", action: #selector(DocumentViewController.closeSplitTextView), keyEquivalent: "")
        #expect(docVC.validateUserInterfaceItem(closeSplitItem) == false)
        
        let splitVItem = NSMenuItem(title: "", action: #selector(DocumentViewController.splitEditorVertically), keyEquivalent: "")
        #expect(docVC.validateUserInterfaceItem(splitVItem) == false)
        
        // Non-existent dropped tab ID safely returns false without mutating pane count
        if let primaryPane = docVC.focusedEditorViewController {
            #expect(docVC.handleDroppedTab(id: UUID(), onto: primaryPane, before: nil) == false)
        }
    }
    
    
    // MARK: - 2. CotLocalDatabase Structured DDL & AnalyticsManager Backfill Characterization
    
    @Test func structuredMemoryTablesAndHistoricalBackfillPreserveInvariants() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-char-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let dbURL = tempDir.appendingPathComponent("char.sqlite3")
        let db = CotLocalDatabase(customURL: dbURL)
        db.createStructuredAssetTablesIfNeeded(skipStarterSeeds: true)
        
        db.saveDocument(
            id: "char-doc-1",
            title: "Architecture Characterization Notes",
            filePath: nil,
            syntax: "Markdown",
            content: String(repeating: "Deterministic modular design and frame budget verification.\n", count: 16),
            groupName: "Engineering"
        )
        #expect(db.documents.count == 1)
        
        let manager = AnalyticsManager(database: db)
        let futureReference = Date().addingTimeInterval(3 * 86_400)
        manager.backfillHistoricalStatsIfNeeded(referenceDate: futureReference, force: true)
        
        #expect(db.bool(forKey: CotLocalDatabase.ConfigKey.analyticsHistoricalBackfillV2, default: false) == true)
        let backfilled = db.fetchDailyWritingStats(sinceDateKey: "2000-01-01")
        #expect(!backfilled.isEmpty)
        #expect(backfilled.contains { $0.typedChars > 0 && $0.documentsSaved > 0 })
    }
    
    
    // MARK: - 3. VimEngine Normal, Count, Visual & Motion Characterization
    
    @Test func vimEngineNormalVisualMotionsAndOperatorsPreserveExactLocations() throws {
        let sample = """
        alpha beta gamma
        delta epsilon
        
        zeta eta theta
        """
        let textStorage = NSTextStorage(string: sample)
        let scanner = LineEndingScanner(textStorage: textStorage, lineEnding: .lf)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 220))
        let textView = EditorTextView(
            frame: NSRect(x: 0, y: 0, width: 520, height: 220),
            textStorage: textStorage,
            lineEndingScanner: scanner
        )
        textView.allowsUndo = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        scrollView.documentView = textView
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        defer { hostWindow.close() }
        hostWindow.contentView = scrollView
        scrollView.layoutSubtreeIfNeeded()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        
        let engine = VimEngine(textView: textView)
        let previousMode = VimState.shared.mode
        defer { VimState.shared.mode = previousMode }
        VimState.shared.mode = .normal
        
        func send(_ chars: String, modifiers: NSEvent.ModifierFlags = [], ts: TimeInterval) throws {
            let ev = try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: ts,
                windowNumber: 0,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: 0
            ))
            _ = engine.handleKeyDown(ev)
        }
        
        // `w` -> moves from 'alpha' (0) to 'beta' (6)
        try send("w", ts: 1.0)
        #expect(textView.selectedRange().location == 6)
        
        // `$` -> moves to last character of line 1 ('a' at index 15)
        try send("$", modifiers: [.shift], ts: 1.2)
        #expect(textView.selectedRange().location == 15)
        
        // `j` -> moves to line 2 clamping to last character ('n' at index 29) while remembering sticky goal
        try send("j", ts: 1.4)
        #expect(textView.selectedRange().location == 29)
        
        // `0` -> moves to start of line 2 (index 17)
        try send("0", ts: 1.6)
        #expect(textView.selectedRange().location == 17)
        
        // `v` + `e` -> enters visual mode and selects "delta" (17..<22, length 5)
        try send("v", ts: 1.8)
        #expect(VimState.shared.mode == .visual)
        try send("e", ts: 2.0)
        #expect(textView.selectedRange() == NSRange(location: 17, length: 5))
        
        // Escape / `v` toggles back to normal mode
        try send("v", ts: 2.2)
        #expect(VimState.shared.mode == .normal)
        
        // `x` deletes character under cursor ('d' of "delta"), `u` undoes back to original text
        let original = textView.string
        try send("x", ts: 2.4)
        #expect(textView.string != original)
        try send("u", ts: 2.6)
        #expect(textView.string == original)
    }
    
    
    // MARK: - 4. EditorTextView Selection & Inline Image Context Menu Characterization
    
    @Test func editorTextViewSelectionAndInlineImageMenuPreserveContracts() {
        let doc = Document()
        let textView = EditorTextView(textStorage: doc.textStorage, lineEndingScanner: doc.lineEndingScanner)
        textView.string = "let alphaValue = 1\nlet alphaBeta = 2\n"
        
        textView.setSelectedRanges([NSValue(range: NSRange(location: 4, length: 10))], affinity: .downstream, stillSelecting: false)
        #expect(textView.selectedRange() == NSRange(location: 4, length: 10))
        
        let completions = EditorTextView.documentCompletionWords(in: textView.string as NSString, matchingPrefix: "alpha")
        #expect(completions.contains("alphaValue"))
        #expect(completions.contains("alphaBeta"))
        
        textView.isEditable = true
        let editableMenu = textView.makeInlineImageContextMenu(for: "synthetic-img-id", tokenRange: NSRange(location: 0, length: 0))
        #expect(editableMenu.items.count >= 6)
        #expect(editableMenu.items.contains { $0.action != nil })
        
        textView.isEditable = false
        let readOnlyMenu = textView.makeInlineImageContextMenu(for: "synthetic-img-id", tokenRange: NSRange(location: 0, length: 0))
        #expect(readOnlyMenu.items.count < editableMenu.items.count)
    }
    
    
    // MARK: - 5. T3-01: VimEngine Inline-Image Token Semantics & 1,000-Motion 5-Run Median Benchmark
    
    @Test func vimEngine1000MotionsPreserveInlineImageTokenJumpsAndMeet5RunMedianBudget() throws {
        // Part A: Characterize inline-image atomic token jump semantics when an inline image token IS present
        let tokenSample = "head ⟦🖼img-01⟧ tail\nsecond line\n"
        let tokenStorage = NSTextStorage(string: tokenSample)
        let tokenScanner = LineEndingScanner(textStorage: tokenStorage, lineEnding: .lf)
        let tokenTV = EditorTextView(
            frame: NSRect(x: 0, y: 0, width: 520, height: 180),
            textStorage: tokenStorage,
            lineEndingScanner: tokenScanner
        )
        tokenTV.setSelectedRange(NSRange(location: 4, length: 0)) // space before token
        let tokenEngine = VimEngine(textView: tokenTV)
        let savedMode = VimState.shared.mode
        defer { VimState.shared.mode = savedMode }
        VimState.shared.mode = .normal
        
        func sendKey(_ chars: String, to engine: VimEngine, ts: TimeInterval) throws {
            let ev = try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ts,
                windowNumber: 0,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: 0
            ))
            _ = engine.handleKeyDown(ev)
        }
        
        try sendKey("l", to: tokenEngine, ts: 10.0) // lands on leading '⟦' at index 5
        #expect(tokenTV.selectedRange().location == 5)
        try sendKey("l", to: tokenEngine, ts: 10.2) // jumps atomically past entire token to space after '⟧'
        #expect(tokenTV.selectedRange().location > 6)
        try sendKey("h", to: tokenEngine, ts: 10.4) // steps back onto leading '⟦' at index 5
        #expect(tokenTV.selectedRange().location == 5)
        
        // Part B: 5-run median microbenchmark of 1,000 h/j/k/l/w/b motions on a plain-text code document
        let lines = (0..<180).map { idx in
            "func computeModuleTelemetry_\(idx)(input: [Double], scale: Double = 1.25) -> Double { return input.count > 0 ? scale * 2.0 : 0.0 }"
        }
        let plainDoc = lines.joined(separator: "\n")
        let benchStorage = NSTextStorage(string: plainDoc)
        let benchScanner = LineEndingScanner(textStorage: benchStorage, lineEnding: .lf)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 680, height: 420))
        let benchTV = EditorTextView(
            frame: NSRect(x: 0, y: 0, width: 680, height: 420),
            textStorage: benchStorage,
            lineEndingScanner: benchScanner
        )
        benchTV.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        scrollView.documentView = benchTV
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = scrollView
        scrollView.layoutSubtreeIfNeeded()
        
        let benchEngine = VimEngine(textView: benchTV)
        let sequence = ["w", "w", "l", "l", "j", "w", "b", "h", "j", "k"] // 10 motions x 100 = 1,000 motions
        let prebuiltEvents: [NSEvent] = try (0..<1000).map { step in
            let key = sequence[step % sequence.count]
            return try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 100.0 + Double(step) * 0.20,
                windowNumber: 0,
                context: nil,
                characters: key,
                charactersIgnoringModifiers: key,
                isARepeat: false,
                keyCode: 0
            ))
        }
        
        // Warmup 1 pass
        benchTV.setSelectedRange(NSRange(location: 0, length: 0))
        for ev in prebuiltEvents.prefix(100) { _ = benchEngine.handleKeyDown(ev) }
        
        var runSamplesMs: [Double] = []
        var finalCursorLocation = 0
        for _ in 0..<5 {
            VimState.shared.mode = .normal
            benchTV.setSelectedRange(NSRange(location: 0, length: 0))
            let t0 = ContinuousClock.now
            for ev in prebuiltEvents {
                _ = benchEngine.handleKeyDown(ev)
            }
            let elapsed = t0.duration(to: ContinuousClock.now)
            let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
            runSamplesMs.append(ms)
            finalCursorLocation = benchTV.selectedRange().location
        }
        let sortedSamples = runSamplesMs.sorted()
        let medianMs = sortedSamples[sortedSamples.count / 2]
        print("[T3-01-BENCH] vim_1000_motions samples_ms=\(runSamplesMs) median_ms=\(String(format: "%.3f", medianMs)) final_loc=\(finalCursorLocation)")
        #expect(finalCursorLocation == 7259)
        #expect(medianMs < 56.5)
        
        // Part C: Verify per-edit cache invalidates immediately when an inline image token is inserted later
        benchStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "A ⟦🖼dyn-02⟧ B ")
        benchTV.setSelectedRange(NSRange(location: 1, length: 0))
        try sendKey("l", to: benchEngine, ts: 500.0)
        #expect(benchTV.selectedRange().location == 2)
        try sendKey("l", to: benchEngine, ts: 500.2)
        #expect(benchTV.selectedRange().location > 3)
    }
    
    
    // MARK: - 6. T3-02: EditorTextView UTF-16 Document Completion Semantics & 5-Run Median Benchmark
    
    @Test func editorTextViewDocumentCompletionPreservesExactOrderUnicodeAndBeatsBaselineMedian() {
        // 1. Characterize word boundaries, deduplication order, Unicode identifiers, and NSTextStorage gap buffer
        let mixedCorpus = "myframeWork frame frameBudgetMs frameSchedulerStep(frameRate: frameBudget) frameDelta 函数_alpha 函数_beta frameBudgetMs"
        let contiguousMatches = EditorTextView.documentCompletionWords(in: mixedCorpus as NSString, matchingPrefix: "frame")
        #expect(contiguousMatches == ["frameBudgetMs", "frameSchedulerStep", "frameRate", "frameBudget", "frameDelta"])
        
        let storage = NSTextStorage(string: mixedCorpus)
        let gapBufferMatches = EditorTextView.documentCompletionWords(in: storage.mutableString, matchingPrefix: "frame")
        #expect(gapBufferMatches == contiguousMatches)
        
        let unicodeMatches = EditorTextView.documentCompletionWords(in: storage.mutableString, matchingPrefix: "函数_")
        #expect(unicodeMatches == ["函数_alpha", "函数_beta"])
        
        // 2. 5-run median benchmark on the Round 0 baseline 250x corpus (Round 0 baseline P50 = 1.107ms)
        let sample = """
        let frameBudgetMs = 8.33
        func frameSchedulerStep(frameRate: Double, frameBudget: Double) -> Double {
            let frameDelta = min(frameBudget, 1000.0 / frameRate)
            return frameDelta
        }
        """
        let bulkText = String(repeating: sample + "\n", count: 250) as NSString
        
        // Warmup
        _ = EditorTextView.documentCompletionWords(in: bulkText, matchingPrefix: "frame")
        
        var samplesMs: [Double] = []
        for _ in 0..<5 {
            let t0 = ContinuousClock.now
            let matches = EditorTextView.documentCompletionWords(in: bulkText, matchingPrefix: "frame")
            let elapsed = t0.duration(to: ContinuousClock.now)
            let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
            #expect(matches.count == 5)
            samplesMs.append(ms)
        }
        let sorted = samplesMs.sorted()
        let medianMs = sorted[sorted.count / 2]
        print("[T3-02-BENCH] document_completion_250x samples_ms=\(samplesMs) median_ms=\(String(format: "%.3f", medianMs)) baseline_p50_ms=1.107")
        #expect(medianMs < 0.95) // >= 14% faster than 1.107ms baseline
    }
    
    
    // MARK: - 7. T3-03: DocumentViewController Cooperative Task Cancellation Contract
    
    @Test func documentViewControllerCancelsSupersededAIAndBoardWorkflowsWithoutStaleMutation() async throws {
        let doc = Document()
        let wc = DocumentWindowController(document: doc)
        defer { wc.close() }
        let docVC = try #require(wc.documentViewController)
        docVC.loadViewIfNeeded()
        
        var committedOutputs: [String] = []
        var firstStarted = false
        var firstWasCancelled = false
        
        // Launch workflow #1 (simulating slow AI translation/chart request)
        let firstTask = docVC.replaceActiveAIWorkflowTask {
            firstStarted = true
            do {
                try await Task.sleep(for: .milliseconds(250))
                try Task.checkCancellation()
                committedOutputs.append("stale-workflow-1")
            } catch is CancellationError {
                firstWasCancelled = true
            } catch {}
        }
        #expect(docVC.hasActiveAIWorkflowTask == true)
        await Task.yield()
        #expect(firstStarted == true)
        
        // Supersede mid-flight with workflow #2 -> must cancel workflow #1 cooperatively
        let secondTask = docVC.replaceActiveAIWorkflowTask {
            do {
                try await Task.sleep(for: .milliseconds(20))
                try Task.checkCancellation()
                committedOutputs.append("fresh-workflow-2")
            } catch {}
        }
        await firstTask.value
        await secondTask.value
        
        #expect(firstWasCancelled == true)
        #expect(committedOutputs == ["fresh-workflow-2"])
        #expect(docVC.hasActiveAIWorkflowTask == false)
        
        // Verify per-tab board intent refinement task cancels immediately when reverted to editor
        let pane = try #require(docVC.focusedEditorViewController)
        let tab = pane.selectedTab
        var boardStarted = false
        var boardWasCancelled = false
        var boardStaleCommitRan = false
        let boardTask = docVC.replaceBoardIntentTask(for: tab.id) {
            boardStarted = true
            do {
                try await Task.sleep(for: .milliseconds(250))
                try Task.checkCancellation()
                boardStaleCommitRan = true
            } catch is CancellationError {
                boardWasCancelled = true
            } catch {}
        }
        #expect(docVC.activeBoardIntentTaskCount == 1)
        await Task.yield()
        #expect(boardStarted == true)
        
        docVC.revertBoardToDocument(tab, in: pane)
        await boardTask.value
        #expect(boardWasCancelled == true)
        #expect(boardStaleCommitRan == false)
        #expect(docVC.activeBoardIntentTaskCount == 0)
        #expect(tab.boardState == nil)
    }
    
    
    // MARK: - 8. T3-04: AnalyticsManager 365-Day Heatmap, Snapshot & Todo Scan Benchmark
    
    @Test func analyticsManager365DaySnapshotAndTodoScanPreserveExactMetricsAndBeatBaseline() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-analytics-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appendingPathComponent("analytics_bench.sqlite3"))
        db.createStructuredAssetTablesIfNeeded(skipStarterSeeds: true)
        
        let calendar = Calendar.current
        let now = Date()
        let todayStart = calendar.startOfDay(for: now)
        
        db.withTransaction {
            for offset in 0..<365 {
                let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) ?? todayStart
                let key = AnalyticsManager.dateKey(for: day)
                if offset % 7 != 6 {
                    db.incrementDailyWritingStats(
                        dateKey: key,
                        typedChars: 350 + (offset % 19) * 95,
                        aiCompletedChars: 80 + (offset % 11) * 24,
                        aiCompletionAccepts: 2 + (offset % 5),
                        filesCreated: offset % 4 == 0 ? 1 : 0,
                        documentsSaved: 1 + (offset % 6),
                        aiRequests: 2 + (offset % 7),
                        inputTokens: 900 + offset * 4,
                        outputTokens: 280 + offset * 2,
                        localHits: 1 + (offset % 4),
                        hourBucket: (9 + offset) % 24
                    )
                }
            }
            for i in 0..<80 {
                let isTodayDoc = (i < 12)
                let body = """
                # 架构演进记录 \(i)
                今天围绕核心模块拆解与渲染帧率做了系统性压测，重点检查主线程是否存在同步阻塞或重复遍历。
                - [ ] 核对子系统 \(i % 6) 的异步取消边界与状态隔离
                TODO: 明天补齐通道 \(i % 5) 的多轮生命周期压力验证
                补充观察：保持接口精简与纯函数可测性可以显著降低回归风险。
                """
                db.saveDocument(
                    id: "bench-doc-\(i)",
                    title: "架构演进记录-\(i)",
                    filePath: nil,
                    syntax: "Markdown",
                    content: String(repeating: body + "\n", count: isTodayDoc ? 3 : 2),
                    groupName: "Engineering"
                )
            }
            for e in 0..<240 {
                let ts = now.addingTimeInterval(-Double(e * 3_600))
                db.insertAIUsageEvent(AIUsageEvent(
                    dateKey: AnalyticsManager.dateKey(for: ts),
                    timestamp: ts,
                    feature: e % 3 == 0 ? "nextToken" : "summarize",
                    model: e % 2 == 0 ? "deepseek-chat" : "gpt-4o-mini",
                    provider: "Custom",
                    inputTokens: 420 + (e % 50) * 10,
                    outputTokens: 140 + (e % 30) * 6,
                    latencyMs: 310 + (e % 90) * 4,
                    success: true
                ))
            }
        }
        
        let bulkAnchor = calendar.date(byAdding: .day, value: -180, to: todayStart) ?? todayStart
        let benchmarkYear = calendar.component(.year, from: bulkAnchor)
        
        let manager = AnalyticsManager(database: db)
        let initialSnapshot = DashboardSnapshot.build(analytics: manager, selectedYear: benchmarkYear, version: 0)
        let initialTodos = manager.detectedNoteTodos(limit: 4)
        #expect(initialSnapshot.yearlyHeatmap.activeDays >= 150)
        #expect(initialSnapshot.currentStreak == 6)
        #expect(initialSnapshot.days14.count == 14)
        #expect(initialTodos.count == 4)
        
        // Warmup 1 iteration
        _ = DashboardSnapshot.build(analytics: manager, selectedYear: benchmarkYear, version: 1)
        _ = manager.detectedNoteTodos(limit: 4)
        
        // 5-run median over 20 revision-invalidated DashboardSnapshot + detectedNoteTodos cycles per sample
        let clock = ContinuousClock()
        var samplesMs: [Double] = []
        for sampleIdx in 0..<5 {
            let start = clock.now
            for step in 0..<20 {
                manager.bumpRevisionForBenchmark()
                let snap = DashboardSnapshot.build(analytics: manager, selectedYear: benchmarkYear, version: sampleIdx * 20 + step)
                let todos = manager.detectedNoteTodos(limit: 4)
                #expect(snap.yearlyHeatmap.activeDays == initialSnapshot.yearlyHeatmap.activeDays)
                #expect(snap.yearlyHeatmap.totalTypedChars == initialSnapshot.yearlyHeatmap.totalTypedChars)
                #expect(todos.count == 4)
            }
            let elapsed = start.duration(to: clock.now)
            let ms = Double(elapsed.components.seconds) * 1_000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
            samplesMs.append(ms)
        }
        let sorted = samplesMs.sorted()
        let medianMs = sorted[sorted.count / 2]
        let baselineMedianMs = 565.510
        print("[T3-04-BENCH] analytics_20x_snapshot samples_ms=\(samplesMs) median_ms=\(String(format: "%.3f", medianMs)) baseline_ms=\(baselineMedianMs) activeDays=\(initialSnapshot.yearlyHeatmap.activeDays) streak=\(initialSnapshot.currentStreak) totalTyped=\(initialSnapshot.yearlyHeatmap.totalTypedChars)")
        
        // Exact functional invariants + >= 10% 5-run median improvement over 565.510ms baseline
        #expect(initialSnapshot.currentStreak == 6)
        #expect(medianMs <= baselineMedianMs * 0.90)
        
        // Cooperative cancellation verification across AnalyticsManager refresh handles
        var committedRefreshOutputs: [String] = []
        var staleDigestCancelled = false
        var firstDigestStarted = false
        
        let staleDigestTask = manager.replaceDigestRefreshTask {
            firstDigestStarted = true
            do {
                try await Task.sleep(for: .milliseconds(250))
                try Task.checkCancellation()
                committedRefreshOutputs.append("stale-digest")
            } catch is CancellationError {
                staleDigestCancelled = true
            } catch {}
        }
        await Task.yield()
        #expect(firstDigestStarted == true)
        #expect(manager.activeRefreshTaskCount == 1)
        
        let freshDigestTask = manager.replaceDigestRefreshTask {
            do {
                try await Task.sleep(for: .milliseconds(15))
                try Task.checkCancellation()
                committedRefreshOutputs.append("fresh-digest")
            } catch {}
        }
        await staleDigestTask.value
        await freshDigestTask.value
        #expect(staleDigestCancelled == true)
        #expect(committedRefreshOutputs == ["fresh-digest"])
        #expect(manager.activeRefreshTaskCount == 0)
        
        // Bulk cancelInFlightRefreshTasks cancels personality, doneToday, and actionPrediction tasks cleanly
        var bulkCancelledCount = 0
        let t1 = manager.replacePersonalityRefreshTask {
            do { try await Task.sleep(for: .milliseconds(250)) } catch is CancellationError { bulkCancelledCount += 1 } catch {}
        }
        let t2 = manager.replaceDoneTodayRefreshTask {
            do { try await Task.sleep(for: .milliseconds(250)) } catch is CancellationError { bulkCancelledCount += 1 } catch {}
        }
        let t3 = manager.replaceActionPredictionRefreshTask {
            do { try await Task.sleep(for: .milliseconds(250)) } catch is CancellationError { bulkCancelledCount += 1 } catch {}
        }
        await Task.yield()
        #expect(manager.activeRefreshTaskCount == 3)
        manager.cancelInFlightRefreshTasks()
        #expect(manager.activeRefreshTaskCount == 0)
        await t1.value
        await t2.value
        await t3.value
        #expect(bulkCancelledCount == 3)
    }
    
    
    // MARK: - 9. T3-05: 300-Document Multi-Keyword Corpus Search & Cooperative Search Cancellation
    
    @Test func documentCenter300DocCorpusSearchPreservesExactRankingSnippetsAndBeatsBaseline() async throws {
        let corpus300: [ConstellationStarMapModule.SearchableCorpusItem] = (0..<300).map { idx in
            let matchesAll = (idx % 3 == 0)
            let isTitleMatch = (idx == 12 || idx == 96)
            let padding = String(
                repeating: "这是一段真实工程笔记，记录主线程帧预算、SQLite 索引投影以及视图树状态拆解细节。\n",
                count: 24
            )
            let matchParagraph = matchesAll
                ? "核心结论：在 星图拓扑 画布中将 panOffset 高频手势下沉到叶子节点，并配合 异步取消 句柄消除陈旧搜索重算（节点 #\(idx)）。\n"
                : "常规记录：本节仅讨论 星图拓扑 的基础布局间距与视觉克制原则（节点 #\(idx)）。\n"
            return ConstellationStarMapModule.SearchableCorpusItem(
                id: String(format: "doc-%03d", idx),
                title: isTitleMatch ? "星图拓扑 panOffset 异步取消 方案 \(idx)" : "工程架构笔记 \(idx)",
                category: idx % 2 == 0 ? "架构设计" : "性能优化",
                metadata: "notes/arch_\(idx).md",
                content: padding + matchParagraph + padding
            )
        }
        
        let query = "星图拓扑 panOffset 异步取消"
        let initialResult = ConstellationStarMapModule.searchCorpus(corpus300, query: query)
        #expect(initialResult.hits.count == 100)
        #expect(initialResult.hits.first?.id == "doc-012")
        #expect(initialResult.hits.first?.snippet?.contains("星图拓扑") == true)
        #expect(initialResult.hits.allSatisfy { !($0.snippet ?? "").contains("\n") })
        
        // Warmup 1 pass
        _ = ConstellationStarMapModule.searchCorpus(corpus300, query: query)
        
        // 5-run median across 10 x 300-doc multi-keyword searches (3,000 full-text evaluations per sample)
        let clock = ContinuousClock()
        var samplesMs: [Double] = []
        for _ in 0..<5 {
            let start = clock.now
            for _ in 0..<10 {
                let res = ConstellationStarMapModule.searchCorpus(corpus300, query: query)
                #expect(res.hits.count == 100)
                #expect(res.hits.first?.id == "doc-012")
            }
            let elapsed = start.duration(to: clock.now)
            let ms = Double(elapsed.components.seconds) * 1_000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
            samplesMs.append(ms)
        }
        let sorted = samplesMs.sorted()
        let medianMs = sorted[sorted.count / 2]
        let baselineMedianMs = 2_842.435
        print("[T3-05-BENCH] search_300docs_10x samples_ms=\(samplesMs) median_ms=\(String(format: "%.3f", medianMs)) baseline_ms=\(baselineMedianMs) topHit=\(initialResult.hits.first?.id ?? "") topScore=\(initialResult.hits.first?.score ?? 0)")
        
        // Exact ranking, score, diacritic-fallback parity, and >= 10% 5-run median improvement over 2,842.435ms baseline
        #expect(initialResult.hits.first?.score == 426)
        #expect(medianMs <= baselineMedianMs * 0.90)
        
        let accentedEval = StarMapSearchEngine.evaluate(
            queryTerms: StarMapSearchEngine.parseTerms("cafe naive"),
            title: "Café Architecture",
            category: "Notes",
            secondaryMeta: "",
            content: "Handling naïve diacritics seamlessly."
        )
        #expect(accentedEval.isMatch == true)
        #expect(accentedEval.totalHits == 2)
        
        // Verify DocumentCenterState rapid multi-keystroke search cancels stale queries cooperatively
        let docState = DocumentCenterState()
        let staleSearch1 = docState.scheduleSearch("stale_keystroke_1", debounce: .milliseconds(220))
        await Task.yield()
        #expect(docState.hasActiveSearchTask == true)
        let staleSearch2 = docState.scheduleSearch("stale_keystroke_2", debounce: .milliseconds(220))
        let freshSearch = docState.scheduleSearch("final_committed_query", debounce: .milliseconds(15))
        
        #expect(await staleSearch1.value == false)
        #expect(await staleSearch2.value == false)
        #expect(await freshSearch.value == true)
        #expect(docState.searchText == "final_committed_query")
        #expect(docState.hasActiveSearchTask == false)
        
        let cancelledBeforeCommit = docState.scheduleSearch("never_commits", debounce: .milliseconds(220))
        docState.cancelPendingSearch()
        #expect(await cancelledBeforeCommit.value == false)
        #expect(docState.searchText == "final_committed_query")
        #expect(docState.hasActiveSearchTask == false)
    }
    
    
    // MARK: - 10. T3-06: Butler Session-Switch & Proactive Refresh Cooperative Cancellation
    
    @Test func butlerSessionSwitchingAndProactiveRefreshCancelSupersededTasksDeterministically() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-butler-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appendingPathComponent("butler_cancel.sqlite3"))
        db.createStructuredAssetTablesIfNeeded(skipStarterSeeds: true)
        let mem = CotMemoryStore(database: db)
        let butler = CotButlerManager(database: db, memoryStore: mem)
        
        let sessionA = butler.activeSessionID
        let sessionB = butler.openDirectChat(botID: AIBotID.translate.rawValue).id
        let sessionC = butler.openDirectChat(botID: AIBotID.weeklyReport.rawValue).id
        #expect(sessionA != sessionB && sessionB != sessionC)
        
        butler.selectSession(sessionA)
        #expect(butler.activeSessionID == sessionA)
        
        var committedSessions: [String] = []
        var staleSessionACancelled = false
        var sessionAStarted = false
        
        // Start async work scoped to session A
        let taskA = butler.replaceSessionSwitchTask { sid in
            sessionAStarted = true
            do {
                try await Task.sleep(for: .milliseconds(240))
                try Task.checkCancellation()
                committedSessions.append(sid)
            } catch is CancellationError {
                staleSessionACancelled = true
                throw CancellationError()
            }
        }
        await Task.yield()
        #expect(sessionAStarted == true)
        #expect(butler.hasActiveSessionSwitchTask == true)
        
        // Rapidly switch A -> B -> C; taskA and taskB must cancel cooperatively, only taskC commits!
        butler.selectSession(sessionB)
        #expect(butler.hasActiveSessionSwitchTask == false)
        let taskB = butler.replaceSessionSwitchTask { sid in
            try await Task.sleep(for: .milliseconds(240))
            try Task.checkCancellation()
            committedSessions.append(sid)
        }
        butler.selectSession(sessionC)
        let taskC = butler.replaceSessionSwitchTask { sid in
            try await Task.sleep(for: .milliseconds(15))
            try Task.checkCancellation()
            committedSessions.append(sid)
        }
        
        await taskA.value
        await taskB.value
        await taskC.value
        
        #expect(staleSessionACancelled == true)
        #expect(committedSessions == [sessionC])
        #expect(butler.hasActiveSessionSwitchTask == false)
        
        // Verify proactive refresh task cancels when superseded or when openDirectChat switches session
        var proactiveOutputs: [String] = []
        var staleProactiveCancelled = false
        let proactive1 = butler.replaceProactiveRefreshTask {
            do {
                try await Task.sleep(for: .milliseconds(240))
                try Task.checkCancellation()
                proactiveOutputs.append("stale-proactive-1")
            } catch is CancellationError {
                staleProactiveCancelled = true
                throw CancellationError()
            }
        }
        await Task.yield()
        #expect(butler.hasActiveProactiveRefreshTask == true)
        
        // Switching to a different DM bot cancels in-flight proactive refresh task cleanly
        _ = butler.openDirectChat(botID: AIBotID.butler.rawValue)
        await proactive1.value
        #expect(staleProactiveCancelled == true)
        #expect(proactiveOutputs.isEmpty)
        #expect(butler.hasActiveProactiveRefreshTask == false)
    }
}
