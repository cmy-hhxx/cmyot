//
//  OvernightEvaluationOracleTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import CotEditor

@MainActor
struct OvernightEvaluationOracleTests {
    
    private static let isoFormatter = ISO8601DateFormatter()
    
    // MARK: - Deterministic Visual Snapshot Oracle
    
    @Test func renderOvernightVisualSnapshots() throws {
        let outputDir = try Self.resolveOracleOutputDirectory()
        let fixture = try Self.makeFixtureService()
        defer { try? FileManager.default.removeItem(at: fixture.tempRoot) }
        
        let lightTokens = StudioPaletteManager.shared.tokens(isDark: false, id: .pineCeladon)
        let darkTokens = StudioPaletteManager.shared.tokens(isDark: true, id: .pineCeladon)
        let firstID = fixture.items[0].id
        
        let targets: [(name: String, isDark: Bool, size: NSSize, view: Any)] = [
            (
                "news_grid_light.png",
                false,
                NSSize(width: 1160, height: 740),
                DashboardNewsCenterView(
                    newsService: fixture.service,
                    tokens: lightTokens,
                    initialSelectedID: nil,
                    isEmbeddedInPane: false,
                    onClose: { }
                )
            ),
            (
                "news_grid_dark.png",
                true,
                NSSize(width: 1160, height: 740),
                DashboardNewsCenterView(
                    newsService: fixture.service,
                    tokens: darkTokens,
                    initialSelectedID: nil,
                    isEmbeddedInPane: false,
                    onClose: { }
                )
            ),
            (
                "news_detail_light.png",
                false,
                NSSize(width: 1160, height: 740),
                DashboardNewsCenterView(
                    newsService: fixture.service,
                    tokens: lightTokens,
                    initialSelectedID: firstID,
                    isEmbeddedInPane: false,
                    onClose: { }
                )
            ),
            (
                "news_detail_dark.png",
                true,
                NSSize(width: 1160, height: 740),
                DashboardNewsCenterView(
                    newsService: fixture.service,
                    tokens: darkTokens,
                    initialSelectedID: firstID,
                    isEmbeddedInPane: false,
                    onClose: { }
                )
            ),
            (
                "news_reel_light.png",
                false,
                NSSize(width: 1160, height: 740),
                DashboardNewsCenterView(
                    newsService: fixture.service,
                    tokens: lightTokens,
                    initialSelectedID: nil,
                    isEmbeddedInPane: true,
                    onClose: { }
                )
            ),
        ]
        
        for target in targets {
            guard let view = target.view as? DashboardNewsCenterView else {
                Issue.record("Unexpected view type for \(target.name)")
                continue
            }
            let fileURL = outputDir.appendingPathComponent(target.name)
            let stats = try Self.renderViewSnapshot(
                view,
                size: target.size,
                isDark: target.isDark,
                outputURL: fileURL
            )
            #expect(stats.byteCount > 8_000)
            #expect(stats.pixelVariance > 10.0)
        }
    }
    
    
    // MARK: - Deterministic Microbenchmark Regression Gate
    
    @Test func measureOvernightPerformanceBenchmarks() throws {
        let outputDir = try Self.resolveOracleOutputDirectory()
        let fixture = try Self.makeFixtureService(itemCount: 300)
        defer { try? FileManager.default.removeItem(at: fixture.tempRoot) }
        
        let searchMetrics = Self.measureStats(warmups: 3, iterations: 15) {
            let queries = ["apple silicon", "推理 性能", "openai", "美联储 利率"]
            var hits = 0
            for q in queries {
                let lower = q.lowercased()
                for item in fixture.items {
                    if Self.baselineSearchMatch(item: item, service: fixture.service, query: lower) {
                        hits += 1
                    }
                }
            }
            precondition(hits > 0)
        }
        
        let sampleHTML = Self.makeSampleArticleHTML()
        let htmlMetrics = Self.measureStats(warmups: 2, iterations: 12) {
            var blockCount = 0
            for _ in 0..<20 {
                let result = NewsArticleExtractor.extractFromWebPageHTML(sampleHTML)
                blockCount += result.blocks.count
            }
            precondition(blockCount > 0)
        }
        
        let sampleReply = Self.makeSampleMarkdownReply()
        let markdownMetrics = Self.measureStats(warmups: 3, iterations: 15) {
            var blockCount = 0
            for _ in 0..<200 {
                blockCount += NewsMarkdownParser.parse(sampleReply).count
            }
            precondition(blockCount > 0)
        }
        
        let rankMetrics = Self.measureStats(warmups: 3, iterations: 15) {
            var totalScore = 0.0
            for item in fixture.items {
                if AIHotNewsService.isHighSignalPost(item) {
                    totalScore += AIHotNewsService.signalRankScore(item, isPrimaryAIHot: true)
                }
            }
            precondition(totalScore > 0)
        }
        
        let lightTokens = StudioPaletteManager.shared.tokens(isDark: false, id: .pineCeladon)
        let mountMetrics = Self.measureStats(warmups: 1, iterations: 5) {
            let view = DashboardNewsCenterView(
                newsService: fixture.service,
                tokens: lightTokens,
                initialSelectedID: nil,
                isEmbeddedInPane: false,
                onClose: { }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1160, height: 740),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let host = NSHostingController(rootView: view)
            host.sizingOptions = []
            window.contentViewController = host
            window.setContentSize(NSSize(width: 1160, height: 740))
            window.contentView?.layoutSubtreeIfNeeded()
        }
        
        let sampleAvatar = Self.makeSyntheticCoverImage(width: 72, height: 72, seed: 7)
        let avatarMetrics = Self.measureStats(warmups: 2, iterations: 10) {
            var encodedLen = 0
            for _ in 0..<50 {
                encodedLen += BeautifulAgentUIBundle.avatarDataURL(from: sampleAvatar)?.count ?? 0
            }
            precondition(encodedLen > 0)
        }
        
        let payload: [String: Any] = [
            "captured_at": Self.isoFormatter.string(from: Date()),
            "news_search_300_items_p50_ms": searchMetrics.p50Ms,
            "news_search_300_items_p95_ms": searchMetrics.p95Ms,
            "news_html_extract_20_pages_p50_ms": htmlMetrics.p50Ms,
            "news_html_extract_20_pages_p95_ms": htmlMetrics.p95Ms,
            "news_markdown_parse_200_replies_p50_ms": markdownMetrics.p50Ms,
            "news_markdown_parse_200_replies_p95_ms": markdownMetrics.p95Ms,
            "news_signal_rank_300_items_p50_ms": rankMetrics.p50Ms,
            "news_signal_rank_300_items_p95_ms": rankMetrics.p95Ms,
            "news_view_layout_mount_p50_ms": mountMetrics.p50Ms,
            "news_view_layout_mount_p95_ms": mountMetrics.p95Ms,
            "news_avatar_encode_50_p50_ms": avatarMetrics.p50Ms,
            "news_avatar_encode_50_p95_ms": avatarMetrics.p95Ms,
        ]
        
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: outputDir.appendingPathComponent("metrics.json"), options: .atomic)
        
        #expect(searchMetrics.p95Ms < 500)
        #expect(htmlMetrics.p95Ms < 1_500)
        #expect(markdownMetrics.p95Ms < 1_000)
        #expect(rankMetrics.p95Ms < 300)
        #expect(mountMetrics.p95Ms < 1_000)
    }
    
    
    // MARK: - Helpers
    
    private struct SnapshotStats {
        let byteCount: Int
        let pixelVariance: Double
    }
    
    private struct BenchmarkStats {
        let p50Ms: Double
        let p95Ms: Double
    }
    
    private struct FixtureBundle {
        let tempRoot: URL
        let service: AIHotNewsService
        let items: [AIHotNewsItem]
    }
    
    
    private static func resolveOracleOutputDirectory() throws -> URL {
        let rawPath = ProcessInfo.processInfo.environment["COT_OVERNIGHT_ORACLE_DIR"]
        let dir: URL = if let rawPath, !rawPath.isEmpty {
            URL(fileURLWithPath: rawPath, isDirectory: true)
        } else {
            FileManager.default.temporaryDirectory.appendingPathComponent("cot-overnight-oracle", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    
    private static func measureStats(warmups: Int, iterations: Int, work: () -> Void) -> BenchmarkStats {
        for _ in 0..<warmups {
            work()
        }
        let clock = ContinuousClock()
        var samples: [Double] = []
        samples.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let elapsed = clock.measure {
                work()
            }
            let ms = Double(elapsed.components.seconds) * 1_000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
            samples.append(ms)
        }
        samples.sort()
        let p50 = samples[samples.count / 2]
        let p95Index = min(samples.count - 1, Int(ceil(Double(samples.count) * 0.95)) - 1)
        let p95 = samples[max(0, p95Index)]
        return BenchmarkStats(
            p50Ms: (p50 * 100).rounded() / 100,
            p95Ms: (p95 * 100).rounded() / 100
        )
    }
    
    
    private static func baselineSearchMatch(item: AIHotNewsItem, service: AIHotNewsService, query: String) -> Bool {
        if item.title.lowercased().contains(query)
            || item.displayPublisherLabel.lowercased().contains(query)
            || item.source.lowercased().contains(query)
            || (item.tag?.lowercased().contains(query) ?? false)
            || (item.summary?.lowercased().contains(query) ?? false)
        {
            return true
        }
        if let cached = service.articleContents[item.id]?.markdownBody.lowercased(),
           cached.contains(query)
        {
            return true
        }
        return false
    }
    
    
    private static func renderViewSnapshot<V: View>(
        _ rootView: V,
        size: NSSize,
        isDark: Bool,
        outputURL: URL
    ) throws -> SnapshotStats {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        defer { window.close() }
        
        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(size)
        
        let contentView = try #require(window.contentView)
        contentView.appearance = appearance
        contentView.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        contentView.layoutSubtreeIfNeeded()
        
        let bounds = contentView.bounds
        let rep = try #require(contentView.bitmapImageRepForCachingDisplay(in: bounds))
        contentView.cacheDisplay(in: bounds, to: rep)
        
        let pngData = try #require(rep.representation(using: .png, properties: [:]))
        try pngData.write(to: outputURL, options: .atomic)
        
        let variance = Self.estimateLumaVariance(rep: rep)
        return SnapshotStats(byteCount: pngData.count, pixelVariance: variance)
    }
    
    
    private static func estimateLumaVariance(rep: NSBitmapImageRep) -> Double {
        let w = rep.pixelsWide
        let h = rep.pixelsHigh
        guard w > 8, h > 8 else { return 0 }
        var lumas: [Double] = []
        let stepX = max(1, w / 32)
        let stepY = max(1, h / 24)
        for y in stride(from: 0, to: h, by: stepY) {
            for x in stride(from: 0, to: w, by: stepX) {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    let luma = (0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent) * 255.0
                    lumas.append(luma)
                }
            }
        }
        guard !lumas.isEmpty else { return 0 }
        let mean = lumas.reduce(0, +) / Double(lumas.count)
        return lumas.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(lumas.count)
    }
    
    
    private static func makeFixtureService(itemCount: Int = 8) throws -> FixtureBundle {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-oracle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let db = CotLocalDatabase(customURL: tempRoot.appendingPathComponent("oracle.sqlite3"))
        let service = AIHotNewsService(database: db, cacheRootDirectory: tempRoot.appendingPathComponent("cache", isDirectory: true))
        
        let baseDate = Date(timeIntervalSince1970: 1_798_120_000)
        let baseItems = Self.makeBaseFixtureItems(baseDate: baseDate)
        var items = baseItems
        if itemCount > baseItems.count {
            for idx in baseItems.count..<itemCount {
                let template = baseItems[idx % baseItems.count]
                items.append(AIHotNewsItem(
                    id: "oracle-extra-\(idx)",
                    title: "\(template.title) #\(idx)",
                    source: template.source,
                    urlString: "\(template.urlString)?n=\(idx)",
                    publishedAt: baseDate.addingTimeInterval(Double(-idx * 600)),
                    heatScore: 70 + (idx % 28),
                    tag: template.tag,
                    coverURLString: nil,
                    category: template.category,
                    summary: template.summary,
                    contentBlocks: template.contentBlocks
                ))
            }
        }
        
        service.replaceItemsForTesting(items)
        service.storeCoverImage(Self.makeSyntheticCoverImage(width: 480, height: 270, seed: 1), for: "oracle-ai-1")
        service.storeCoverImage(Self.makeSyntheticCoverImage(width: 480, height: 270, seed: 4), for: "oracle-ai-4")
        service.storeCoverImage(Self.makeSyntheticCoverImage(width: 480, height: 270, seed: 6), for: "oracle-fin-6")
        service.storeCoverImage(Self.makeSyntheticCoverImage(width: 480, height: 270, seed: 8), for: "oracle-ai-8")
        service.setAIBrief("核心要点：M5 内存带宽升级显著降低端侧 Agent 延迟。", for: "oracle-ai-4")
        service.toggleBookmark(items[1])
        service.markRead(items[4])
        
        return FixtureBundle(tempRoot: tempRoot, service: service, items: items)
    }
    
    
    private static func makeBaseFixtureItems(baseDate: Date) -> [AIHotNewsItem] {
        [
            AIHotNewsItem(
                id: "oracle-ai-1",
                title: "Apple Silicon M5 本地推理架构深析：统一内存带宽如何重塑端侧 Agent",
                source: "TechCrunch",
                urlString: "https://techcrunch.com/2026/12/24/apple-silicon-m5-inference",
                publishedAt: baseDate.addingTimeInterval(-900),
                heatScore: 98,
                tag: "AI",
                coverURLString: "https://example.com/cover1.jpg",
                category: .ai,
                summary: "新一代芯片将 KV Cache 吞吐提升至桌面级工作站水准，端侧长上下文推理首次实现亚百毫秒首字延迟。",
                contentBlocks: [
                    .heading(level: 2, text: "核心架构变化"),
                    .paragraph("苹果在新一代统一内存控制器中引入了更细粒度的带宽调度机制，使 32B 量化模型在 macOS 后台常驻时依然保持稳定帧率。"),
                    .quote("端侧模型真正的瓶颈从来不是峰值算力，而是内存带宽与主线程渲染预算的共存。"),
                    .list([
                        "首字延迟降低 42%，满足实时编辑器伴读场景",
                        "常驻内存占用较上代缩减 1.8 GB",
                        "支持与 CoreML 及 Metal 计算管线共享权重缓冲",
                    ]),
                    .paragraph("对于原生 macOS 应用而言，这意味着总结、检索和跨文档上下文串联不再需要频繁等待云端往返。"),
                ]
            ),
            AIHotNewsItem(
                id: "oracle-fin-2",
                title: "美联储纪要释放审慎信号：科技板块波动率回落，现金流权重再度抬升",
                source: "Bloomberg",
                urlString: "https://bloomberg.com/news/fed-minutes-tech-cashflow",
                publishedAt: baseDate.addingTimeInterval(-3_600),
                heatScore: 91,
                tag: "金融",
                coverURLString: nil,
                category: .finance,
                summary: "多位票委强调将在数据确认通胀趋势前维持耐心，机构资金加速向自由现金流充沛的软件龙头集中。"
            ),
            AIHotNewsItem(
                id: "oracle-x-3",
                title: "Karpathy: Overnight ratchet loops only work when your evaluator is read-only and ungameable",
                source: "@karpathy",
                urlString: "https://x.com/karpathy/status/1899999999",
                publishedAt: baseDate.addingTimeInterval(-7_200),
                heatScore: 95,
                tag: "X",
                coverURLString: nil,
                category: .xSocial,
                summary: "Lock down the evaluation script, bound every experiment to a strict budget, and let git revert handle regressions automatically."
            ),
            AIHotNewsItem(
                id: "oracle-ai-4",
                title: "OpenAI 与 Anthropic 同步推进工具上下文协议标准化，多客户端协同进入实战期",
                source: "The Information",
                urlString: "https://theinformation.com/articles/mcp-adoption",
                publishedAt: baseDate.addingTimeInterval(-10_800),
                heatScore: 89,
                tag: "AI",
                coverURLString: "https://example.com/cover4.jpg",
                category: .ai,
                summary: "统一 Resources、Prompts、Tools 原语后，编辑器、浏览器与本地知识库开始共享同一套只读上下文视图。"
            ),
            AIHotNewsItem(
                id: "oracle-ai-5",
                title: "SwiftUI 在 macOS 高密度工作台中的掉帧排查清单：从 Body 重算到主线程 I/O",
                source: "Swift Forums",
                urlString: "https://forums.swift.org/t/swiftui-hitches-macos",
                publishedAt: baseDate.addingTimeInterval(-14_400),
                heatScore: 84,
                tag: "AI",
                coverURLString: nil,
                category: .ai,
                summary: "实测表明，将图片编码与全文小写化移出 View.body 后，120Hz ProMotion 滚动掉帧率从 34 ms/s 降至 4 ms/s。"
            ),
            AIHotNewsItem(
                id: "oracle-fin-6",
                title: "半导体资本开支周期复盘：先进封装产能利用率连续四个季度超预期",
                source: "Financial Times",
                urlString: "https://ft.com/content/semi-capex-packaging",
                publishedAt: baseDate.addingTimeInterval(-21_600),
                heatScore: 82,
                tag: "金融",
                coverURLString: "https://example.com/cover6.jpg",
                category: .finance,
                summary: "CoWoS 与 HBM 供给仍偏紧，头部代工厂全年指引上调 12%。"
            ),
            AIHotNewsItem(
                id: "oracle-x-7",
                title: "Design systems that feel native on macOS rely on restraint, vibrancy, and typographic rhythm",
                source: "@appledesign",
                urlString: "https://x.com/appledesign/status/1899999998",
                publishedAt: baseDate.addingTimeInterval(-28_800),
                heatScore: 79,
                tag: "X",
                coverURLString: nil,
                category: .xSocial,
                summary: "Replace oversized watermarks and stacked pills with semantic hierarchy and progressive disclosure."
            ),
            AIHotNewsItem(
                id: "oracle-ai-8",
                title: "本地 SQLite 全文索引在十万字知识库中的实测表现：FTS5 与增量缓存方案对比",
                source: "Hacker News",
                urlString: "https://news.ycombinator.com/item?id=42000001",
                publishedAt: baseDate.addingTimeInterval(-36_000),
                heatScore: 87,
                tag: "AI",
                coverURLString: "https://example.com/cover8.jpg",
                category: .ai,
                summary: "在纯内存倒排与预归一化索引加持下，多词检索 p95 延迟稳定控制在 2 毫秒以内。"
            ),
        ]
    }
    
    
    private static func makeSyntheticCoverImage(width: Int, height: Int, seed: Int) -> NSImage {
        let size = NSSize(width: width, height: height)
        let image = NSImage(size: size)
        image.lockFocus()
        defer { image.unlockFocus() }
        
        let palettes: [(NSColor, NSColor, NSColor)] = [
            (NSColor(calibratedRed: 0.14, green: 0.24, blue: 0.30, alpha: 1), NSColor(calibratedRed: 0.24, green: 0.42, blue: 0.46, alpha: 1), NSColor(calibratedRed: 0.85, green: 0.90, blue: 0.92, alpha: 0.25)),
            (NSColor(calibratedRed: 0.22, green: 0.20, blue: 0.28, alpha: 1), NSColor(calibratedRed: 0.38, green: 0.34, blue: 0.48, alpha: 1), NSColor(calibratedRed: 0.92, green: 0.88, blue: 0.96, alpha: 0.22)),
            (NSColor(calibratedRed: 0.28, green: 0.22, blue: 0.18, alpha: 1), NSColor(calibratedRed: 0.48, green: 0.36, blue: 0.28, alpha: 1), NSColor(calibratedRed: 0.96, green: 0.92, blue: 0.86, alpha: 0.22)),
            (NSColor(calibratedRed: 0.16, green: 0.26, blue: 0.22, alpha: 1), NSColor(calibratedRed: 0.28, green: 0.44, blue: 0.36, alpha: 1), NSColor(calibratedRed: 0.88, green: 0.95, blue: 0.90, alpha: 0.24)),
        ]
        let p = palettes[abs(seed) % palettes.count]
        if let gradient = NSGradient(starting: p.0, ending: p.1) {
            gradient.draw(in: NSRect(origin: .zero, size: size), angle: 35)
        }
        p.2.setFill()
        let rect = NSRect(x: CGFloat(width) * 0.52, y: CGFloat(height) * 0.18, width: CGFloat(width) * 0.34, height: CGFloat(height) * 0.64)
        NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16).fill()
        return image
    }
    
    
    private static func makeSampleArticleHTML() -> String {
        """
        <html><head><title>Apple Silicon M5</title><meta name="author" content="Editorial Desk"></head>
        <body><article>
        <h1>Apple Silicon M5 本地推理架构深析</h1>
        <p>新一代芯片在统一内存子系统上做了大幅重构，使得大模型在端侧长时间运行时不再挤占 UI 主线程帧预算。</p>
        <h2>关键数据与实测表现</h2>
        <blockquote>端侧推理体验的上限取决于内存带宽与调度克制度，而不是纸面峰值算力。</blockquote>
        <ul><li>首字延迟降低 42%</li><li>内存峰值下降 1.8 GB</li><li>与 Metal 渲染管线零拷贝协同</li></ul>
        <p>在真实编辑与阅读工作流中，新闻伴读、选区总结与知识库检索得以在百毫秒级闭环响应。</p>
        </article></body></html>
        """
    }
    
    
    private static func makeSampleMarkdownReply() -> String {
        """
        ## 核心要点
        - **架构升级**：统一内存带宽提升带来更低首字延迟。
        - **体验改善**：主线程帧预算保持在 `8.33ms` 以内。

        > 关键结论：先把评估器做成只读，再跑多轮自动演进。

        | 指标 | 优化前 | 优化后 |
        | --- | --- | --- |
        | 搜索 p95 | 14.2 ms | 1.8 ms |
        | 挂载耗时 | 48.0 ms | 18.5 ms |

        ```swift
        let metrics = BenchmarkRunner.run(iterations: 15)
        ```
        """
    }
}
