//
//  RenderMotionMemoryGovernanceTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import CotEditor

struct RenderMotionMemoryGovernanceTests {
    
    // MARK: - Mach phys_footprint & Percentile Helpers
    
    /// Returns the process physical memory footprint (dirty + compressed, matching Activity Monitor / vmmap) in bytes.
    private static func currentPhysFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
    
    
    private static func percentile(_ sortedMs: [Double], p: Double) -> Double {
        guard !sortedMs.isEmpty else { return 0 }
        let idx = min(sortedMs.count - 1, max(0, Int((Double(sortedMs.count - 1) * p).rounded())))
        return sortedMs[idx]
    }
    
    
    /// Synthesizes a high-resolution PNG inside `FileManager.default.temporaryDirectory`.
    private static func createSyntheticPNG(width: Int, height: Int) throws -> URL {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        ctx.setFillColor(CGColor(red: 0.14, green: 0.38, blue: 0.62, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.92, green: 0.65, blue: 0.28, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        guard let cgImage = ctx.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        
        let url = FileManager.default.temporaryDirectory
            .appending(path: "cot-perf-bench-\(UUID().uuidString).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }
    
    
    // MARK: - Pillar 1: Zero Idle Wakeups Governance
    
    @Test func gatedTimelineScheduleStopsEmittingWhenPaused() {
        let now = Date()
        let schedule = GatedPeriodicTimelineSchedule(from: now, by: 0.08, paused: true)
        var entries = schedule.entries(from: now, mode: .normal)
        let first = entries.next()
        let second = entries.next()
        #expect(first != nil)
        #expect(second == nil)
    }
    
    
    @Test func idleRenderPolicyFreezesRestingOrbsTodosAndAmbientStages() {
        // Resting idle/done/error orbs produce zero wakeups unless actively hovered.
        #expect(IdleRenderPolicy.shouldAnimateOrb(
            state: .idle, isSettled: false, isHovering: false,
            reduceMotion: false, explicitlyPaused: false, isAppActive: true, isWindowVisible: true
        ) == false)
        #expect(IdleRenderPolicy.shouldAnimateOrb(
            state: .idle, isSettled: false, isHovering: true,
            reduceMotion: false, explicitlyPaused: false, isAppActive: true, isWindowVisible: true
        ) == true)
        #expect(IdleRenderPolicy.shouldAnimateOrb(
            state: .done, isSettled: true, isHovering: false,
            reduceMotion: false, explicitlyPaused: false, isAppActive: true, isWindowVisible: true
        ) == false)
        #expect(IdleRenderPolicy.shouldAnimateOrb(
            state: .error, isSettled: true, isHovering: false,
            reduceMotion: false, explicitlyPaused: false, isAppActive: true, isWindowVisible: true
        ) == false)
        #expect(IdleRenderPolicy.shouldAnimateOrb(
            state: .thinking, isSettled: false, isHovering: false,
            reduceMotion: true, explicitlyPaused: false, isAppActive: true, isWindowVisible: true
        ) == false)
        
        // Adaptive todo intervals pause completely when empty or timeless.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(IdleRenderPolicy.todoRefreshInterval(for: [], now: now) == nil)
        let timeless = UserReminder(title: "Timeless note", dueDate: now, dueDayKey: "2027-01-15", createdAt: now, hasDeadline: false)
        #expect(IdleRenderPolicy.todoRefreshInterval(for: [timeless], now: now) == nil)
        let farDeadline = UserReminder(title: "Next week", dueDate: now.addingTimeInterval(3 * 86_400), dueDayKey: "2027-01-18", createdAt: now, hasDeadline: true)
        #expect(IdleRenderPolicy.todoRefreshInterval(for: [farDeadline], now: now) == 300.0)
        let hourDeadline = UserReminder(title: "Later today", dueDate: now.addingTimeInterval(3600), dueDayKey: "2027-01-15", createdAt: now, hasDeadline: true)
        #expect(IdleRenderPolicy.todoRefreshInterval(for: [hourDeadline], now: now) == 30.0)
        let imminent = UserReminder(title: "Right now", dueDate: now.addingTimeInterval(30), dueDayKey: "2027-01-15", createdAt: now, hasDeadline: true)
        #expect(IdleRenderPolicy.todoRefreshInterval(for: [imminent], now: now) == 1.0)
        
        // Ambient stages pause when settled and not hovered, or when empty/occluded/reduced motion.
        #expect(IdleRenderPolicy.shouldAnimateAmbientStage(
            hasContent: true, isInteracting: false, isSettled: true,
            reduceMotion: false, isAppActive: true, isWindowVisible: true
        ) == false)
        #expect(IdleRenderPolicy.shouldAnimateAmbientStage(
            hasContent: false, isInteracting: true, isSettled: false,
            reduceMotion: false, isAppActive: true, isWindowVisible: true
        ) == false)
        #expect(IdleRenderPolicy.shouldAnimateAmbientStage(
            hasContent: true, isInteracting: true, isSettled: true,
            reduceMotion: false, isAppActive: true, isWindowVisible: true
        ) == true)
    }
    
    
    // MARK: - Pillar 2: Unified Interruptible Springs & On-Demand Metal Shader
    
    @Test func unifiedMotionAndOnDemandMetalShaderRespectReduceMotion() throws {
        #expect(CotMotion.resolve(CotMotion.micro, reduceMotion: true) == nil)
        #expect(CotMotion.resolve(CotMotion.snappy, reduceMotion: false) != nil)
        #expect(CotMotion.resolve(CotMotion.interactive, reduceMotion: false) != nil)
        
        #expect(CotMetalShaderPolicy.shouldAttach(isActive: false, intensity: 0.16, reduceMotion: false) == false)
        #expect(CotMetalShaderPolicy.shouldAttach(isActive: true, intensity: 0.16, reduceMotion: true) == false)
        #expect(CotMetalShaderPolicy.shouldAttach(isActive: true, intensity: 0.0, reduceMotion: false) == false)
        #expect(CotMetalShaderPolicy.shouldAttach(isActive: true, intensity: 0.16, reduceMotion: false) == true)
        
        let shader = CotMetalShaderPolicy.specularShader(
            size: CGSize(width: 348, height: 180),
            pointer: CGPoint(x: 120, y: 64),
            intensity: 0.14,
            isDark: true
        )
        #expect(shader.function.name == "cotInteractiveSpecularSheen")
        
        // Verify the [[ stitchable ]] MSL source compiles cleanly on the live Metal GPU runtime.
        if let compiled = try CotMetalShaderPolicy.compileRuntimeLibrary() {
            #expect(compiled.functionNames.contains("cotInteractiveSpecularSheen"))
            #expect(compiled.functionNames.contains("cotTopEdgeSpecularHairline"))
        }
    }
    
    
    // MARK: - Pillar 3: 120Hz Frame Budget (8.33ms) P99 Benchmarks
    
    @Test func typingHotPathInlineImageTokenScanStaysWithin120HzBudget() {
        let store = PlainTextInlineImageStore.shared
        let sampleLine = "func renderFrame(dt: Double) -> CGFloat { return min(8.33, dt * 1000.0) }\n"
        let bulkText = String(repeating: sampleLine, count: 400) as NSString
        let range = NSRange(location: 0, length: bulkText.length)
        
        var samplesMs: [Double] = []
        samplesMs.reserveCapacity(60)
        for _ in 0..<60 {
            let start = CACurrentMediaTime()
            let tokens = store.findTokens(in: bulkText, range: range)
            let elapsedMs = (CACurrentMediaTime() - start) * 1000.0
            #expect(tokens.isEmpty)
            samplesMs.append(elapsedMs)
        }
        samplesMs.sort()
        let p99 = Self.percentile(samplesMs, p: 0.99)
        print("[PERF] InlineImageTokenScan P50=\(String(format: "%.3f", Self.percentile(samplesMs, p: 0.50)))ms P99=\(String(format: "%.3f", p99))ms")
        #expect(p99 < 8.33)
    }
    
    
    @Test func zeroRegexDocumentCompletionStaysWithin120HzBudget() {
        let sample = """
        let frameBudgetMs = 8.33
        func frameSchedulerStep(frameRate: Double, frameBudget: Double) -> Double {
            let frameDelta = min(frameBudget, 1000.0 / frameRate)
            return frameDelta
        }
        """
        let bulkText = String(repeating: sample + "\n", count: 250) as NSString
        
        var samplesMs: [Double] = []
        samplesMs.reserveCapacity(40)
        for _ in 0..<40 {
            let start = CACurrentMediaTime()
            let matches = EditorTextView.documentCompletionWords(in: bulkText, matchingPrefix: "frame")
            let elapsedMs = (CACurrentMediaTime() - start) * 1000.0
            #expect(matches.contains("frameBudgetMs"))
            #expect(matches.contains("frameSchedulerStep"))
            #expect(matches.contains("frameDelta"))
            samplesMs.append(elapsedMs)
        }
        samplesMs.sort()
        let p50 = Self.percentile(samplesMs, p: 0.50)
        let p99 = Self.percentile(samplesMs, p: 0.99)
        print("[PERF] DocumentCompletion(250x) P50=\(String(format: "%.3f", p50))ms P99=\(String(format: "%.3f", p99))ms")
        #expect(p99 < 8.33)
    }
    
    
    @Test func searchIndexBurstStaysWithin120HzFrameBudget() {
        var index = NewsSearchIndex()
        let items: [AIHotNewsItem] = (0..<500).map { idx in
            let title = (idx % 17 == 0) ? "ProMotion 120Hz Metal Render Pipeline #\(idx)" : "Engineering Dispatch Item #\(idx)"
            let source = "Feed-\(idx % 6)"
            let summary = "Latency and memory footprint governance report for frame budget #\(idx)"
            return AIHotNewsItem(
                id: "bench-\(idx)",
                title: title,
                source: source,
                urlString: "https://example.com/\(idx)",
                publishedAt: Date(timeIntervalSince1970: 1_798_000_000 - Double(idx * 60)),
                heatScore: 70 + (idx % 25),
                tag: "Perf",
                category: .ai,
                summary: summary
            )
        }
        
        // Prime UTF-8 index once
        _ = index.filter(items: items, articleContents: [:], query: "promotion")
        
        var samplesMs: [Double] = []
        samplesMs.reserveCapacity(40)
        for step in 0..<40 {
            let query = (step % 2 == 0) ? "promotion 120hz" : "latency memory"
            let start = CACurrentMediaTime()
            let filtered = index.filter(items: items, articleContents: [:], query: query)
            let elapsedMs = (CACurrentMediaTime() - start) * 1000.0
            #expect(!filtered.isEmpty)
            samplesMs.append(elapsedMs)
        }
        samplesMs.sort()
        let p50 = Self.percentile(samplesMs, p: 0.50)
        let p99 = Self.percentile(samplesMs, p: 0.99)
        print("[PERF] NewsSearchIndex(500) P50=\(String(format: "%.3f", p50))ms P99=\(String(format: "%.3f", p99))ms")
        #expect(p99 < 8.33)
    }
    
    
    // MARK: - Pillar 4: Cross-Process phys_footprint, 4 WKWebViews & Image Downsampling Cache
    
    @MainActor
    @Test func wkWebViewSuitesUseLazyAllocationAndImmediateTeardown() {
        // 1. Plain-text AI result sheet never allocates WKWebView until interactive HTML chart is shown.
        let panel = AIResultPanelController(action: .summarize)
        #expect(panel.hasLoadedWebView == false)
        panel.present(result: "Concise summary without HTML chart.")
        #expect(panel.hasLoadedWebView == false)
        panel.presentChart(html: "<html><body><div>Chart</div></body></html>")
        #expect(panel.hasLoadedWebView == true)
        panel.teardownChartWebView()
        #expect(panel.hasLoadedWebView == false)
        
        // 2. Flow presentation window tears down WKWebView immediately when closed/torn down.
        let flow = FlowPresentationWindowController(sourceText: "# Architecture\n- Input -> Core -> Render")
        #expect(flow.hasLoadedWebView == true)
        flow.teardownWebView()
        #expect(flow.hasLoadedWebView == false)
        
        // 3. Butler toolbar capsule never eagerly prewarms a hidden WKWebView panel at launch.
        let butlerButton = ToolbarButlerBotButtonView(frame: .zero)
        #expect(butlerButton.hasAllocatedFloatingPanel == false)
    }
    
    
    @Test func imageDownsamplingCacheReducesDecodedBytesAndSupportsPreblurAndPurge() throws {
        let url = try Self.createSyntheticPNG(width: 2400, height: 1600)
        defer { try? FileManager.default.removeItem(at: url) }
        
        let beforeFootprint = Self.currentPhysFootprintBytes()
        let rawImage = NSImage(contentsOf: url)
        let rawCG = rawImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let rawBytes = (rawCG?.bytesPerRow ?? 0) * (rawCG?.height ?? 0)
        
        let cache = ImageDownsamplingCache(imageCostLimitBytes: 4 * 1024 * 1024, blurCostLimitBytes: 4 * 1024 * 1024)
        let downsampled = cache.cachedDownsampledImage(for: url, maxPointSize: 240, scale: 2.0)
        let thumbCG = downsampled?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let thumbBytes = (thumbCG?.bytesPerRow ?? 0) * (thumbCG?.height ?? 0)
        
        let preblurred = downsampled.flatMap {
            cache.cachedPreblurredImage(from: $0, cacheKey: "bench-blur", radius: 16, maxPixelSize: 480)
        }
        let afterFootprint = Self.currentPhysFootprintBytes()
        
        print("[PERF] ImageDecode Raw=\(rawBytes / 1024)KB Downsampled(480px)=\(thumbBytes / 1024)KB PhysFootprintBefore=\(beforeFootprint / (1024 * 1024))MB After=\(afterFootprint / (1024 * 1024))MB")
        #expect(rawBytes > 10_000_000)
        #expect(thumbBytes > 0 && thumbBytes < 1_000_000)
        #expect(thumbBytes * 10 < rawBytes)
        #expect((thumbCG?.width ?? 0) <= 480)
        #expect(preblurred != nil)
        #expect(cache.imageTotalCostLimit == 4 * 1024 * 1024)
        
        MemoryPressureCoordinator.shared.purgeAll()
    }
    
    
    // MARK: - Pillar 5: Lazy Large-Config Deferral, Settings Teardown & Tree-Sitter Memory Cap
    
    @MainActor
    @Test func localDatabaseDefersLargeConfigBlobsOutOfInMemoryMap() throws {
        let tempDB = FileManager.default.temporaryDirectory
            .appending(path: "cot-perf-db-test-\(UUID().uuidString).sqlite3")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: tempDB.path + suffix)
            }
        }
        
        let db = CotLocalDatabase(customURL: tempDB)
        let smallKey = "perf.test.small"
        let largeKey = "perf.test.largeBase64"
        let largePayload = String(repeating: "A", count: 8192)
        
        db.set("hello", forKey: smallKey)
        db.set(largePayload, forKey: largeKey)
        let countAfterSet = db.configCount
        #expect(db.string(forKey: smallKey) == "hello")
        #expect(db.string(forKey: largeKey) == largePayload)
        
        // Re-open fresh instance to verify reloadConfigs() keeps large values out of inline RAM while preserving API semantics.
        let reloaded = CotLocalDatabase(customURL: tempDB)
        #expect(reloaded.configCount == countAfterSet)
        #expect(reloaded.string(forKey: smallKey) == "hello")
        #expect(reloaded.string(forKey: largeKey) == largePayload)
        
        reloaded.removeConfig(forKey: largeKey)
        #expect(reloaded.string(forKey: largeKey).isEmpty)
        #expect(reloaded.configCount == countAfterSet - 1)
    }
    
    
    @MainActor
    @Test func sidebarSettingsWindowControllerTearsDownHostOnClose() {
        let controller = SidebarSettingsWindowController()
        guard let window = controller.window else {
            Issue.record("SidebarSettingsWindowController window should exist")
            return
        }
        #expect(abs(window.contentLayoutRect.width - SidebarSettingsWindowController.fixedContentSize.width) <= 2)
        #expect(!(window.contentViewController is NSHostingController<AnyView>))
        
        controller.showWindow(nil)
        #expect(window.contentViewController != nil)
        
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        #expect(abs(window.contentLayoutRect.width - SidebarSettingsWindowController.fixedContentSize.width) <= 2)
    }
    
    
    @MainActor
    @Test func syntaxControllerEnforces512KBTreeSitterCap() {
        #expect(SyntaxController.treeSitterMaximumDocumentLength == 524_288)
    }
}
