//
//  NewsArticleExtractor.swift
//
//  CotEditor
//  https://coteditor.com
//

import Foundation

/// Deterministic, pure Readability-style HTML & Markdown article extractor for the NEWS reader.
nonisolated enum NewsArticleExtractor {
    
    private static let noisePatterns: [String] = [
        "all rights reserved", "privacy policy", "terms of service", "cookie policy",
        "accept cookies", "sign up for our newsletter", "subscribe to our", "already a subscriber",
        "share this article", "follow us on", "advertisement", "版权所有", "未经允许不得转载",
        "javascript is not available", "enable javascript", "please enable javascript",
        "please enable cookies", "verify you are human", "checking your browser",
        "just a moment", "access denied", "403 forbidden", "sign in to continue",
        "subscribe to continue", "subscribe to read",
    ]
    
    private nonisolated(unsafe) static let numericEntityRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]{1,6});"#)
    private nonisolated(unsafe) static let blockRegex = try? NSRegularExpression(
        pattern: #"<(h[1-4]|pre|blockquote|ul|ol|p)\b[^>]*>([\s\S]*?)</\1>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let leafDivSectionRegex = try? NSRegularExpression(
        pattern: #"<(div|section)\b[^>]*>((?:(?!</?(?:div|section)\b)[\s\S]){35,3200})</\1>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let listItemRegex = try? NSRegularExpression(
        pattern: #"<li\b[^>]*>([\s\S]*?)</li>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let ldJSONRegex = try? NSRegularExpression(
        pattern: #"<script[^>]+type\s*=\s*["']application/ld\+json["'][^>]*>([\s\S]*?)</script>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let nextDataRegex = try? NSRegularExpression(
        pattern: #"<script[^>]+id\s*=\s*["']__NEXT_DATA__["'][^>]*>([\s\S]*?)</script>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let articleContainerRegex = try? NSRegularExpression(
        pattern: #"<article\b[^>]*>([\s\S]*?)</article>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let mainContainerRegex = try? NSRegularExpression(
        pattern: #"<main\b[^>]*>([\s\S]*?)</main>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let bodyContainerRegex = try? NSRegularExpression(
        pattern: #"<body\b[^>]*>([\s\S]*?)</body>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let htmlCommentRegex = try? NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->"#
    )
    private nonisolated(unsafe) static let noiseContainerRegex = try? NSRegularExpression(
        pattern: #"<(script|style|svg|noscript|nav|header|footer|aside|form|iframe|button)\b[^>]*>[\s\S]*?</\1>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let blockTagPresenceRegex = try? NSRegularExpression(
        pattern: #"<(p|h[1-4]|blockquote|pre|ul|ol|article|div)\b"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let brTagRegex = try? NSRegularExpression(
        pattern: #"<br\s*/?>"#,
        options: [.caseInsensitive]
    )
    private nonisolated(unsafe) static let codeTagRegex = try? NSRegularExpression(
        pattern: #"<code\b[^>]*>([\s\S]*?)</code>"#,
        options: [.caseInsensitive]
    )
    private static let namedHTMLEntities: [(String, String)] = [
        ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
        ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
        ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"),
        ("&ldquo;", "“"), ("&rdquo;", "”"), ("&lsquo;", "‘"), ("&rsquo;", "’"),
        ("&bull;", "•"), ("&middot;", "·"), ("&copy;", "©"), ("&rarr;", "→"),
    ]
    
    
    static func decodeHTMLEntities(_ raw: String) -> String {
        guard raw.contains("&") else { return raw }
        var text = raw
        for (entity, value) in Self.namedHTMLEntities where text.contains(entity) {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        if text.contains("&#"),
           let numRegex = Self.numericEntityRegex
        {
            let ns = text as NSString
            let matches = numRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches where m.numberOfRanges >= 2 {
                let token = ns.substring(with: m.range(at: 1))
                let code: UInt32? = if token.lowercased().hasPrefix("x") {
                    UInt32(token.dropFirst(), radix: 16)
                } else {
                    UInt32(token, radix: 10)
                }
                if let code, let scalar = UnicodeScalar(code) {
                    text = (text as NSString).replacingCharacters(in: m.range, with: String(scalar))
                }
            }
        }
        return text
    }
    
    
    private static func isBoilerplate(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard lower.count >= 4 else { return true }
        return Self.noisePatterns.contains { lower.contains($0) }
    }
    
    
    private static func stripHTMLTagsFast(_ raw: String) -> String {
        guard raw.contains("<") else { return raw }
        var out = ""
        out.reserveCapacity(raw.utf8.count)
        var inTag = false
        for ch in raw {
            if ch == "<" {
                inTag = true
            } else if ch == ">" {
                inTag = false
            } else if !inTag {
                out.append(ch)
            }
        }
        return out
    }
    
    
    private static func collapseWhitespaceFast(_ raw: String, preserveNewlines: Bool) -> String {
        var out = ""
        out.reserveCapacity(raw.utf8.count)
        var pendingSpace = false
        var hasContent = false
        for ch in raw {
            if preserveNewlines && (ch == "\n" || ch == "\r") {
                if ch == "\n", hasContent {
                    out.append("\n")
                    pendingSpace = false
                }
            } else if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                if hasContent {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    out.append(" ")
                    pendingSpace = false
                }
                out.append(ch)
                hasContent = true
            }
        }
        return out
    }
    
    
    private static func cleanInlineHTML(_ raw: String, preserveNewlines: Bool = false) -> String {
        var text = raw
        if text.contains("<") {
            if (text.contains("<br") || text.contains("<BR")), let brRegex = Self.brTagRegex {
                let ns = text as NSString
                text = brRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "\n")
            }
            if (text.contains("<code") || text.contains("<CODE")), let codeRegex = Self.codeTagRegex {
                let ns = text as NSString
                text = codeRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "`$1`")
            }
            text = Self.stripHTMLTagsFast(text)
        }
        text = Self.decodeHTMLEntities(text)
        return Self.collapseWhitespaceFast(text, preserveNewlines: preserveNewlines)
    }
    
    
    static func extractBlocks(fromHTMLFragment raw: String, maxBlocks: Int = 40) -> [NewsArticleBlock] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 40 else { return [] }
        
        var cleaned = trimmed
        if cleaned.contains("<!--"), let commentRegex = Self.htmlCommentRegex {
            let ns = cleaned as NSString
            cleaned = commentRegex.stringByReplacingMatches(in: cleaned, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        }
        if cleaned.contains("<"), let noiseRegex = Self.noiseContainerRegex {
            let ns = cleaned as NSString
            cleaned = noiseRegex.stringByReplacingMatches(in: cleaned, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        }
        
        let ns = cleaned as NSString
        let hasBlockTags = Self.blockTagPresenceRegex?.firstMatch(in: cleaned, range: NSRange(location: 0, length: ns.length)) != nil
        
        if !hasBlockTags {
            return Self.extractBlocksFromPlainText(Self.decodeHTMLEntities(cleaned), maxBlocks: maxBlocks)
        }
        
        var blocks: [NewsArticleBlock] = []
        var seenNorm = Set<String>()
        
        guard let blockRegex = Self.blockRegex else {
            return []
        }
        
        let matches = blockRegex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            guard blocks.count < maxBlocks, match.numberOfRanges >= 3 else { break }
            let tag = ns.substring(with: match.range(at: 1)).lowercased()
            let inner = ns.substring(with: match.range(at: 2))
            
            if tag.hasPrefix("h"), let lvl = Int(tag.dropFirst()) {
                let title = Self.cleanInlineHTML(inner)
                guard (3...130).contains(title.count), !Self.isBoilerplate(title) else { continue }
                let key = "h:\(title.lowercased())"
                if seenNorm.insert(key).inserted {
                    blocks.append(.heading(level: max(2, lvl), text: title))
                }
            } else if tag == "pre" {
                var code = Self.stripHTMLTagsFast(inner)
                code = Self.decodeHTMLEntities(code).trimmingCharacters(in: .newlines)
                guard code.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8 else { continue }
                blocks.append(.code(String(code.prefix(2400))))
            } else if tag == "blockquote" {
                let quote = Self.cleanInlineHTML(inner, preserveNewlines: true)
                guard quote.count >= 14, !Self.isBoilerplate(quote) else { continue }
                let key = quote.lowercased()
                if seenNorm.insert(key).inserted {
                    blocks.append(.quote(String(quote.prefix(900))))
                }
            } else if tag == "ul" || tag == "ol" {
                if let liRegex = Self.listItemRegex {
                    let nsInner = inner as NSString
                    let liMatches = liRegex.matches(in: inner, range: NSRange(location: 0, length: nsInner.length))
                    var items: [String] = []
                    for li in liMatches.prefix(10) where li.numberOfRanges >= 2 {
                        let txt = Self.cleanInlineHTML(nsInner.substring(with: li.range(at: 1)))
                        if (4...260).contains(txt.count), !Self.isBoilerplate(txt) {
                            items.append(txt)
                        }
                    }
                    if items.count >= 2 {
                        blocks.append(.list(items))
                    }
                }
            } else if tag == "p" {
                let para = Self.cleanInlineHTML(inner)
                guard para.count >= 14, !Self.isBoilerplate(para) else { continue }
                let key = para.lowercased()
                if seenNorm.insert(key).inserted {
                    blocks.append(.paragraph(para))
                }
            }
        }
        
        // Secondary pass for blogs/CMS that wrap paragraphs in `<div>` or `<section>` instead of `<p>`
        let currentLength = blocks.reduce(0) { acc, b in
            switch b {
                case .heading(_, let t), .paragraph(let t), .quote(let t), .code(let t): acc + t.count
                case .list(let items): acc + items.reduce(0) { $0 + $1.count }
            }
        }
        if currentLength < 160, blocks.count < maxBlocks, let leafRegex = Self.leafDivSectionRegex {
            let leafMatches = leafRegex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
            for match in leafMatches {
                guard blocks.count < maxBlocks, match.numberOfRanges >= 3 else { break }
                let inner = ns.substring(with: match.range(at: 2))
                let text = Self.cleanInlineHTML(inner)
                guard text.count >= 28, !Self.isBoilerplate(text) else { continue }
                let key = text.lowercased()
                if seenNorm.insert(key).inserted {
                    blocks.append(.paragraph(text))
                }
            }
        }
        
        return blocks
    }
    
    
    static func extractBlocksFromPlainText(_ raw: String, maxBlocks: Int = 50) -> [NewsArticleBlock] {
        var blocks: [NewsArticleBlock] = []
        var seen = Set<String>()
        let chunks = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
        
        for rawChunk in chunks {
            guard blocks.count < maxBlocks else { break }
            let chunk = rawChunk.trimmingCharacters(in: .whitespacesAndNewlines)
            guard chunk.count >= 12, !Self.isBoilerplate(chunk) else { continue }
            
            if chunk.hasPrefix("#") {
                let hashes = chunk.prefix(while: { $0 == "#" }).count
                let heading = chunk.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty {
                    blocks.append(.heading(level: max(2, min(4, hashes)), text: heading))
                }
            } else if chunk.hasPrefix(">") {
                let q = chunk.replacingOccurrences(of: #"(?m)^>\s*"#, with: "", options: .regularExpression)
                if q.count >= 12 {
                    blocks.append(.quote(q))
                }
            } else {
                let lines = chunk.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
                if lines.count >= 2, lines.allSatisfy({ $0.hasPrefix("- ") || $0.hasPrefix("* ") }) {
                    let listItems = lines.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    if !listItems.isEmpty {
                        blocks.append(.list(listItems))
                        continue
                    }
                }
                let normalized = chunk.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                guard normalized.count >= 14, seen.insert(normalized.lowercased()).inserted else { continue }
                blocks.append(.paragraph(normalized))
            }
        }
        return blocks
    }
    
    
    static func extractBlocksFromMarkdown(_ raw: String, maxBlocks: Int = 60) -> [NewsArticleBlock] {
        let normalizedRaw = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var filteredLines: [String] = []
        var inCodeFence = false
        
        for line in normalizedRaw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                filteredLines.append(line)
                continue
            }
            if inCodeFence {
                filteredLines.append(line)
                continue
            }
            // Strip Jina Reader header preamble lines
            let lower = trimmed.lowercased()
            if lower.hasPrefix("title:") || lower.hasPrefix("url source:")
                || lower.hasPrefix("published time:") || lower.hasPrefix("markdown content:")
                || lower.hasPrefix("warning:")
            {
                continue
            }
            // Strip standalone markdown images or nav-only bullet links
            if trimmed.hasPrefix("![") && trimmed.contains("](") && trimmed.hasSuffix(")") {
                continue
            }
            if trimmed.hasPrefix("[![") && trimmed.hasSuffix(")") {
                continue
            }
            if (trimmed.hasPrefix("* [") || trimmed.hasPrefix("- [")) && trimmed.hasSuffix(")") && trimmed.count < 110 {
                let stripped = trimmed.replacingOccurrences(of: #"^[-*]\s+\[([^\]]+)\]\([^\)]+\)$"#, with: "$1", options: .regularExpression)
                if stripped.count < 32 {
                    continue
                }
            }
            // Convert inline markdown links `[label](url)` into readable text
            let readable = line
                .replacingOccurrences(of: #"!\[[^\]]*\]\([^\)]+\)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[([^\]\n]+)\]\((?:https?://|/)[^\)\n]+\)"#, with: "$1", options: .regularExpression)
            filteredLines.append(readable)
        }
        
        // Parse fenced code blocks + paragraph/heading/quote/list chunks
        var blocks: [NewsArticleBlock] = []
        var seen = Set<String>()
        var buffer: [String] = []
        var codeBuffer: [String] = []
        var collectingCode = false
        
        func flushProseBuffer() {
            guard !buffer.isEmpty, blocks.count < maxBlocks else {
                buffer.removeAll()
                return
            }
            let chunk = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeAll()
            guard !chunk.isEmpty, !Self.isBoilerplate(chunk) else { return }
            
            if chunk.hasPrefix("#") {
                let hashes = chunk.prefix(while: { $0 == "#" }).count
                let heading = chunk.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                if heading.count >= 2 && seen.insert("h:\(heading.lowercased())").inserted {
                    blocks.append(.heading(level: max(2, min(4, hashes)), text: heading))
                }
                return
            }
            if chunk.hasPrefix(">") {
                let q = chunk.replacingOccurrences(of: #"(?m)^>\s*"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if q.count >= 12 && seen.insert(q.lowercased()).inserted {
                    blocks.append(.quote(String(q.prefix(1200))))
                }
                return
            }
            let lines = chunk.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            if lines.count >= 2, lines.allSatisfy({ $0.hasPrefix("- ") || $0.hasPrefix("* ") }) {
                let items = lines
                    .map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                    .filter { $0.count >= 4 && !Self.isBoilerplate($0) }
                if items.count >= 2 {
                    blocks.append(.list(Array(items.prefix(12))))
                    return
                }
            }
            let para = chunk.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            guard para.count >= 18, !Self.isBoilerplate(para), seen.insert(para.lowercased()).inserted else { return }
            blocks.append(.paragraph(para))
        }
        
        for line in filteredLines {
            guard blocks.count < maxBlocks else { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if collectingCode {
                    let codeText = codeBuffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
                    codeBuffer.removeAll()
                    collectingCode = false
                    if codeText.count >= 8 {
                        blocks.append(.code(String(codeText.prefix(2400))))
                    }
                } else {
                    flushProseBuffer()
                    collectingCode = true
                    codeBuffer.removeAll()
                }
                continue
            }
            if collectingCode {
                codeBuffer.append(line)
                continue
            }
            if trimmed.isEmpty || trimmed == "---" || trimmed == "===" {
                flushProseBuffer()
                continue
            }
            if trimmed.hasPrefix("#") && !buffer.isEmpty {
                flushProseBuffer()
            }
            buffer.append(line)
        }
        flushProseBuffer()
        return blocks
    }
    
    
    static func extractFromWebPageHTML(_ html: String) -> (blocks: [NewsArticleBlock], author: String?) {
        var bestBlocks: [NewsArticleBlock] = []
        var bestLength = 0
        var resolvedAuthor: String?
        
        func considerCandidate(_ blocks: [NewsArticleBlock]) {
            let len = NewsArticleContent(blocks: blocks, leadExcerpt: nil, author: nil, extractedAt: .now).plainTextLength
            if len > bestLength {
                bestLength = len
                bestBlocks = blocks
            }
        }
        
        let nsHTML = html as NSString
        
        // 1. Inspect JSON-LD `articleBody` / `text` / `description` & `author`
        if html.contains("ld+json"), let ldRegex = Self.ldJSONRegex {
            for match in ldRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) where match.numberOfRanges >= 2 {
                let jsonStr = nsHTML.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let data = jsonStr.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data)
                else { continue }
                let candidates: [[String: Any]] = if let dict = obj as? [String: Any] {
                    if let graph = dict["@graph"] as? [[String: Any]] { [dict] + graph } else { [dict] }
                } else if let arr = obj as? [[String: Any]] {
                    arr
                } else {
                    []
                }
                for item in candidates {
                    if resolvedAuthor == nil {
                        if let authStr = item["author"] as? String {
                            resolvedAuthor = authStr
                        } else if let authDict = item["author"] as? [String: Any], let name = authDict["name"] as? String {
                            resolvedAuthor = name
                        } else if let authArr = item["author"] as? [[String: Any]], let name = authArr.first?["name"] as? String {
                            resolvedAuthor = name
                        }
                    }
                    if let bodyStr = (item["articleBody"] as? String) ?? (item["text"] as? String), bodyStr.count > 120 {
                        considerCandidate(Self.extractBlocks(fromHTMLFragment: bodyStr))
                    }
                }
            }
        }
        
        // 2. Inspect Next.js / SSR `__NEXT_DATA__` payloads when pages hydrate body in script JSON
        if html.contains("__NEXT_DATA__"), let nextRegex = Self.nextDataRegex {
            if let match = nextRegex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)),
               match.numberOfRanges >= 2
            {
                let jsonStr = nsHTML.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if let data = jsonStr.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data)
                {
                    let extractedSSRStrings = Self.collectSSRArticleStrings(from: obj, depth: 0)
                    for candidateStr in extractedSSRStrings {
                        let candidateBlocks = candidateStr.contains("<") && candidateStr.contains(">")
                            ? Self.extractBlocks(fromHTMLFragment: candidateStr)
                            : Self.extractBlocksFromMarkdown(candidateStr)
                        considerCandidate(candidateBlocks)
                    }
                }
            }
        }
        
        // 3. Semantic `<article>` / `<main>` containers (test longest + concatenated)
        let containerCandidates: [(marker: String, regex: NSRegularExpression?)] = [
            ("<article", Self.articleContainerRegex),
            ("<main", Self.mainContainerRegex),
        ]
        for candidate in containerCandidates {
            guard html.range(of: candidate.marker, options: .caseInsensitive) != nil,
                  let regex = candidate.regex
            else { continue }
            let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
            if let longest = matches.max(by: { $0.range(at: 1).length < $1.range(at: 1).length }),
               longest.range(at: 1).length > 200
            {
                let longestFrag = nsHTML.substring(with: longest.range(at: 1))
                considerCandidate(Self.extractBlocks(fromHTMLFragment: longestFrag))
            }
            if matches.count > 1 && matches.count <= 8 {
                let joined = matches
                    .map { nsHTML.substring(with: $0.range(at: 1)) }
                    .joined(separator: "\n")
                if joined.count > 200 {
                    considerCandidate(Self.extractBlocks(fromHTMLFragment: joined))
                }
            }
        }
        
        // 4. Full `<body>` / full-HTML fallback when semantic tags missed content or gave < 180 chars
        if bestLength < 180 {
            let bodyFragment: String = {
                if let bodyRegex = Self.bodyContainerRegex,
                   let m = bodyRegex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)),
                   m.numberOfRanges >= 2
                {
                    return nsHTML.substring(with: m.range(at: 1))
                }
                return html
            }()
            considerCandidate(Self.extractBlocks(fromHTMLFragment: bodyFragment))
        }
        
        return (bestBlocks, resolvedAuthor)
    }
    
    
    private static func collectSSRArticleStrings(from node: Any, depth: Int) -> [String] {
        guard depth <= 8 else { return [] }
        let targetKeys: Set<String> = [
            "articlebody", "body", "bodyhtml", "content", "contenthtml", "markdown", "fulltext", "text",
        ]
        var collected: [String] = []
        if let dict = node as? [String: Any] {
            for (k, v) in dict {
                if targetKeys.contains(k.lowercased()), let s = v as? String, s.count >= 180 {
                    collected.append(s)
                } else if v is [String: Any] || v is [Any] {
                    collected.append(contentsOf: Self.collectSSRArticleStrings(from: v, depth: depth + 1))
                }
            }
        } else if let arr = node as? [Any] {
            for element in arr.prefix(24) {
                collected.append(contentsOf: Self.collectSSRArticleStrings(from: element, depth: depth + 1))
            }
        }
        return collected
    }
}


