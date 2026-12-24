//
//  NewsSearchIndex.swift
//
//  CotEditor
//  https://coteditor.com
//

import Foundation

/// Pure, pre-normalized in-memory search index for `AIHotNewsItem` feeds and cached article bodies.
/// Eliminates repeated `.lowercased()` allocations inside SwiftUI `var body` evaluations and supports
/// multi-term whitespace-separated queries.
nonisolated struct NewsSearchIndex: Sendable {
    
    private struct Entry: Sendable {
        let titleHash: Int
        let bodyLength: Int
        let haystack: String
    }
    
    private var entriesByID: [String: Entry] = [:]
    
    
    mutating func invalidateAll() {
        self.entriesByID.removeAll(keepingCapacity: true)
    }
    
    
    mutating func invalidate(itemID: String) {
        self.entriesByID.removeValue(forKey: itemID)
    }
    
    
    static func tokenize(_ rawQuery: String) -> [String] {
        let normalized = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return [] }
        return normalized.split(whereSeparator: \.isWhitespace).map(String.init)
    }
    
    
    mutating func filter(
        items: [AIHotNewsItem],
        articleContents: [String: NewsArticleContent],
        query: String
    ) -> [AIHotNewsItem] {
        let terms = Self.tokenize(query)
        guard !terms.isEmpty else { return items }
        
        var matched: [AIHotNewsItem] = []
        matched.reserveCapacity(min(items.count, 32))
        for item in items {
            let haystack = self.resolvedHaystack(for: item, articleContent: articleContents[item.id])
            if Self.matches(haystack: haystack, terms: terms) {
                matched.append(item)
            }
        }
        return matched
    }
    
    
    mutating func countMatches(
        items: [AIHotNewsItem],
        articleContents: [String: NewsArticleContent],
        query: String
    ) -> Int {
        let terms = Self.tokenize(query)
        guard !terms.isEmpty else { return items.count }
        var total = 0
        for item in items {
            let haystack = self.resolvedHaystack(for: item, articleContent: articleContents[item.id])
            if Self.matches(haystack: haystack, terms: terms) {
                total += 1
            }
        }
        return total
    }
    
    
    private mutating func resolvedHaystack(
        for item: AIHotNewsItem,
        articleContent: NewsArticleContent?
    ) -> String {
        let titleHash = item.title.hashValue ^ (item.summary?.hashValue ?? 0)
        let bodyLength = articleContent?.plainTextLength ?? 0
        if let cached = self.entriesByID[item.id],
           cached.titleHash == titleHash,
           cached.bodyLength == bodyLength
        {
            return cached.haystack
        }
        var parts: [String] = []
        parts.reserveCapacity(6)
        parts.append(item.title)
        let publisher = item.displayPublisherLabel
        if !publisher.isEmpty { parts.append(publisher) }
        if !item.source.isEmpty && item.source != publisher { parts.append(item.source) }
        if let tag = item.tag, !tag.isEmpty { parts.append(tag) }
        if let summary = item.summary, !summary.isEmpty { parts.append(summary) }
        if let body = articleContent?.markdownBody, !body.isEmpty { parts.append(body) }
        let haystack = parts.joined(separator: "\n").lowercased()
        self.entriesByID[item.id] = Entry(titleHash: titleHash, bodyLength: bodyLength, haystack: haystack)
        return haystack
    }
    
    
    private static func matches(haystack: String, terms: [String]) -> Bool {
        for term in terms where !haystack.contains(term) {
            return false
        }
        return true
    }
}
