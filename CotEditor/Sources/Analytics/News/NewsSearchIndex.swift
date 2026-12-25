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
        let utf8Bytes: [UInt8]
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
        let termBytes = terms.map { Array($0.utf8) }
        
        var matched: [AIHotNewsItem] = []
        matched.reserveCapacity(min(items.count, 32))
        for item in items {
            let haystack = self.resolvedHaystackBytes(for: item, articleContent: articleContents[item.id])
            if Self.matches(haystack: haystack, termBytes: termBytes) {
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
        let termBytes = terms.map { Array($0.utf8) }
        var total = 0
        for item in items {
            let haystack = self.resolvedHaystackBytes(for: item, articleContent: articleContents[item.id])
            if Self.matches(haystack: haystack, termBytes: termBytes) {
                total += 1
            }
        }
        return total
    }
    
    
    private mutating func resolvedHaystackBytes(
        for item: AIHotNewsItem,
        articleContent: NewsArticleContent?
    ) -> [UInt8] {
        let titleHash = item.title.hashValue ^ (item.summary?.hashValue ?? 0)
        let bodyLength = articleContent?.plainTextLength ?? 0
        if let cached = self.entriesByID[item.id],
           cached.titleHash == titleHash,
           cached.bodyLength == bodyLength
        {
            return cached.utf8Bytes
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
        let bytes = Array(parts.joined(separator: "\n").lowercased().utf8)
        self.entriesByID[item.id] = Entry(titleHash: titleHash, bodyLength: bodyLength, utf8Bytes: bytes)
        return bytes
    }
    
    
    /// Zero-allocation, Unicode-safe UTF-8 byte substring matcher (avoids Swift grapheme decoding & NSString bridging).
    private static func matches(haystack: [UInt8], termBytes: [[UInt8]]) -> Bool {
        let hCount = haystack.count
        return haystack.withUnsafeBufferPointer { hBuf in
            guard let hBase = hBuf.baseAddress else { return false }
            for needle in termBytes {
                let nCount = needle.count
                if nCount == 0 { continue }
                if nCount > hCount { return false }
                let found = needle.withUnsafeBufferPointer { nBuf -> Bool in
                    guard let nBase = nBuf.baseAddress else { return false }
                    let first = nBase[0]
                    let limit = hCount - nCount
                    var idx = 0
                    while idx <= limit {
                        if hBase[idx] == first {
                            if nCount == 1 || memcmp(hBase + idx + 1, nBase + 1, nCount - 1) == 0 {
                                return true
                            }
                        }
                        idx += 1
                    }
                    return false
                }
                if !found { return false }
            }
            return true
        }
    }
}
