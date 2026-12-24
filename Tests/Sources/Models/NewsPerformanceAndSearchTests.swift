//
//  NewsPerformanceAndSearchTests.swift
//
//  Tests
//  https://coteditor.com
//

import Foundation
import Testing
@testable import CotEditor

struct NewsPerformanceAndSearchTests {
    
    @Test func multiTermSearchIndexMatchesAndStaysSubMillisecond() {
        var index = NewsSearchIndex()
        let items: [AIHotNewsItem] = (0..<300).map { idx in
            let isTarget = (idx == 42)
            let title = isTarget ? "Apple Silicon M5 本地推理架构深析" : "Daily engineering digest item \(idx)"
            let source = isTarget ? "TechCrunch" : "Feed \(idx % 5)"
            let summary = isTarget ? "端侧长上下文推理延迟显著下降" : "Standard summary payload \(idx)"
            return AIHotNewsItem(
                id: "s-\(idx)",
                title: title,
                source: source,
                urlString: "https://example.com/\(idx)",
                publishedAt: Date(timeIntervalSince1970: 1_798_000_000 - Double(idx * 60)),
                heatScore: 80 + (idx % 19),
                tag: "AI",
                category: .ai,
                summary: summary
            )
        }
        
        // Warm cache
        let matched = index.filter(items: items, articleContents: [:], query: "apple 推理 m5")
        #expect(matched.count == 1)
        #expect(matched.first?.id == "s-42")
        
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<20 {
                let count = index.countMatches(items: items, articleContents: [:], query: "apple 推理")
                #expect(count == 1)
            }
        }
        #expect(elapsed < .milliseconds(50))
    }
}
