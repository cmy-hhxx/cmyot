//
//  OvernightAIWiringContractTests.swift
//
//  Tests
//  https://coteditor.com
//

import Foundation
import Testing
@testable import CotEditor

struct OvernightAIWiringContractTests {
    
    @Test func contextBusEnforcesPriorityAndTokenBudgetDeterministically() {
        let item = AIHotNewsItem(
            id: "bus-1",
            title: "Apple Silicon M5 本地推理架构深析",
            source: "TechCrunch",
            urlString: "https://techcrunch.com/m5",
            publishedAt: Date(timeIntervalSince1970: 1_798_120_000),
            heatScore: 98,
            tag: "AI",
            category: .ai,
            summary: "统一内存带宽显著降低首字延迟。"
        )
        let blocks: [NewsArticleBlock] = [
            .paragraph(String(repeating: "正文内容分析与性能实测数据。", count: 40)),
        ]
        let envelope = CotAIContextBus.buildNewsEnvelope(
            item: item,
            articleBlocks: blocks,
            quotedExcerpt: "端侧模型真正的瓶颈是内存带宽。",
            relatedItems: [
                AIHotNewsItem(
                    id: "bus-2",
                    title: "SwiftUI 掉帧治理实践",
                    source: "Swift Forums",
                    urlString: "https://forums.swift.org/1",
                    category: .ai
                ),
            ],
            memorySummary: "关注端侧推理与 macOS 原生性能。",
            activeEditorTitle: "architecture.md",
            activeEditorExcerpt: "# 系统架构\n本地模型调度与主线程隔离。"
        )
        
        #expect(envelope.resources.count == 5)
        
        let tightPrompt = CotAIContextBus.assemblePromptContext(from: envelope, maxChars: 420)
        #expect(tightPrompt.count <= 430)
        // Highest-priority quoted excerpt must always survive tight budgets
        #expect(tightPrompt.contains("cot://news/bus-1/excerpt"))
        #expect(tightPrompt.contains("端侧模型真正的瓶颈是内存带宽。"))
    }
    
    
    @Test func contextBusGeneratesCategorySpecificSuggestionsAndContextSourcesWithoutEmojis() {
        let finItem = AIHotNewsItem(
            id: "fin-1",
            title: "美联储纪要释放审慎信号",
            source: "Bloomberg",
            urlString: "https://bloomberg.com/fed",
            category: .finance,
            summary: "现金流权重再度抬升。"
        )
        
        let sources = CotAIContextBus.buildWebContextSources(
            item: finItem,
            quotedExcerpt: "维持耐心",
            activeEditorTitle: "Q4策略.md",
            hasMemory: true,
            isChinese: true
        )
        #expect(sources.count == 4)
        #expect(sources.map(\.key) == ["article", "excerpt", "editor", "memory"])
        
        let suggestions = CotAIContextBus.buildNewsSuggestions(
            item: finItem,
            hasActiveEditorDoc: true,
            isChinese: true
        )
        #expect(suggestions.count == 3)
        #expect(suggestions.contains(where: { $0.id.hasPrefix("fin-impact-") }))
        #expect(suggestions.contains(where: { $0.id.hasPrefix("cross-editor-") }))
        for s in suggestions {
            for emoji in ["✨", "🚀", "🔥", "💡", "🤖"] {
                #expect(!s.label.contains(emoji))
                #expect(!s.prompt.contains(emoji))
            }
        }
        
        let weekly = CotAIContextBus.formatWeeklyReportFragment(item: finItem, aiBrief: "关注自由现金流软件龙头。")
        #expect(weekly.contains("[Bloomberg]"))
        #expect(weekly.contains("关注自由现金流软件龙头"))
    }
    
    
    @MainActor
    @Test func newsServiceAssemblesUnifiedTurnContextFromFeedAndBlocks() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-ai-bus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        
        let db = CotLocalDatabase(customURL: tempRoot.appendingPathComponent("bus.sqlite3"))
        let service = AIHotNewsService(database: db, cacheRootDirectory: tempRoot.appendingPathComponent("cache", isDirectory: true))
        let primary = AIHotNewsItem(
            id: "ai-primary",
            title: "M5 端侧推理延迟实测",
            source: "TechCrunch",
            urlString: "https://techcrunch.com/m5",
            category: .ai,
            summary: "首字延迟显著下降。",
            contentBlocks: [.paragraph("端侧长上下文推理进入亚百毫秒时代。")]
        )
        let related = AIHotNewsItem(
            id: "ai-related",
            title: "Metal 4 内存调度优化",
            source: "Apple Dev",
            urlString: "https://developer.apple.com/metal",
            category: .ai
        )
        service.replaceItemsForTesting([primary, related])
        
        let context = service.assembleTurnContext(
            for: primary,
            blocks: service.resolvedArticleBlocks(for: primary),
            quote: "亚百毫秒时代",
            maxChars: 3200
        )
        #expect(context.contains("cot://news/ai-primary/excerpt"))
        #expect(context.contains("cot://news/ai-primary"))
        #expect(context.contains("cot://news/ai-primary/related"))
        #expect(context.contains("Metal 4 内存调度优化"))
        
        service.setAIBrief("M5 首字延迟降低 42%。", for: primary.id)
        let savedBullet = service.appendToWeeklyReport(primary)
        #expect(savedBullet.contains("[TechCrunch]"))
        #expect(savedBullet.contains("M5 首字延迟降低 42%"))
        let storedFragments = db.string(forKey: CotLocalDatabase.ConfigKey.weeklyReportFragments)
        #expect(storedFragments.contains(savedBullet))
    }
    
    
    @Test func butlerNewsDigestPrioritizesBookmarkedBriefsAndRecentlyRead() {
        let saved = AIHotNewsItem(
            id: "saved-1",
            title: "核心半导体资本开支拐点",
            source: "FT",
            urlString: "https://ft.com/semi",
            category: .finance
        )
        let recent = AIHotNewsItem(
            id: "recent-1",
            title: "SwiftUI 掉帧治理清单",
            source: "Swift Forums",
            urlString: "https://forums.swift.org/hitch",
            category: .ai
        )
        let general = AIHotNewsItem(
            id: "gen-1",
            title: "日常行业动态汇总",
            source: "Feed",
            urlString: "https://example.com/1",
            category: .ai
        )
        let history = [NewsBrowsingHistoryItem(id: "recent-1", item: recent, visitedAt: .now, visitCount: 2)]
        let digest = CotAIContextBus.buildButlerNewsDigestResource(
            items: [general],
            bookmarked: [saved],
            browsingHistory: history,
            aiBriefs: ["saved-1": "CoWoS 产能指引上调 12%。"],
            maxChars: 1800
        )
        #expect(digest.contains("cot://news/bookmarked"))
        #expect(digest.contains("CoWoS 产能指引上调 12%"))
        #expect(digest.contains("cot://news/recently-read"))
        #expect(digest.contains("SwiftUI 掉帧治理清单"))
        #expect(digest.contains("cot://news/top-feed"))
    }
    
    
    @MainActor
    @Test func outputSanitizerAndStudyNoteNeverLeakInternalPromptTags() throws {
        let dirty = "<resource uri=\"cot://news/1\" kind=\"newsArticle\" title=\"T\">核心结论：内存带宽提升 42%。</resource>"
        let clean = CotAIContextBus.sanitizeModelOutput(dirty)
        #expect(clean == "核心结论：内存带宽提升 42%。")
        #expect(!clean.contains("<resource"))
        
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("cot-study-note-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        
        let db = CotLocalDatabase(customURL: tempRoot.appendingPathComponent("note.sqlite3"))
        let service = AIHotNewsService(database: db, cacheRootDirectory: tempRoot.appendingPathComponent("cache", isDirectory: true))
        let item = AIHotNewsItem(
            id: "note-1",
            title: "M5 架构实测",
            source: "TechCrunch",
            urlString: "https://techcrunch.com/m5",
            category: .ai,
            contentBlocks: [.paragraph("端侧模型延迟下降。")]
        )
        service.replaceItemsForTesting([item])
        service.setAIBrief(dirty, for: item.id)
        
        let note = service.buildMarkdownStudyNote(for: item)
        #expect(note.contains("## AI 解读与思考") || note.contains("## AI 核心摘要"))
        #expect(note.contains("核心结论：内存带宽提升 42%。"))
        #expect(!note.contains("<resource"))
        #expect(note.contains("端侧模型延迟下降。"))
    }
}
