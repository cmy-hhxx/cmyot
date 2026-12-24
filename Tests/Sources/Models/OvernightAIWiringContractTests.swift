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
}
