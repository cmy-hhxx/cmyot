//
//  NewsMarkdownRenderer.swift
//
//  CotEditor
//  https://coteditor.com
//

import AppKit
import SwiftUI

// MARK: - Rich Markdown Parser & Renderer for AI Chat Replies

nonisolated enum NewsMarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bulletList([String])
    case orderedList([(number: String, text: String)])
    case blockquote(String)
    case codeBlock(language: String, code: String)
    case table(headers: [String], rows: [[String]])
    case divider
    
    static func == (lhs: NewsMarkdownBlock, rhs: NewsMarkdownBlock) -> Bool {
        switch (lhs, rhs) {
            case (.heading(let l1, let t1), .heading(let l2, let t2)): l1 == l2 && t1 == t2
            case (.paragraph(let a), .paragraph(let b)): a == b
            case (.bulletList(let a), .bulletList(let b)): a == b
            case (.orderedList(let a), .orderedList(let b)):
                a.count == b.count && zip(a, b).allSatisfy { $0.number == $1.number && $0.text == $1.text }
            case (.blockquote(let a), .blockquote(let b)): a == b
            case (.codeBlock(let l1, let c1), .codeBlock(let l2, let c2)): l1 == l2 && c1 == c2
            case (.table(let h1, let r1), .table(let h2, let r2)): h1 == h2 && r1 == r2
            case (.divider, .divider): true
            default: false
        }
    }
}


nonisolated enum NewsMarkdownParser {
    
    static func parse(_ source: String) -> [NewsMarkdownBlock] {
        let lines = Self.splitLinesUTF8(source)
        var blocks: [NewsMarkdownBlock] = []
        blocks.reserveCapacity(min(32, max(4, lines.count / 3)))
        var idx = 0
        
        while idx < lines.count {
            let trimmed = Self.trimLine(lines[idx])
            if trimmed.isEmpty {
                idx += 1
                continue
            }
            
            if trimmed.hasPrefix("```") {
                blocks.append(Self.consumeCodeBlock(lines: lines, idx: &idx, opening: trimmed))
                continue
            }
            
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider)
                idx += 1
                continue
            }
            
            if let heading = Self.parseHeading(trimmed) {
                blocks.append(heading)
                idx += 1
                continue
            }
            
            if trimmed.contains("|"), idx + 1 < lines.count,
               Self.isTableSeparator(Self.trimLine(lines[idx + 1]))
            {
                if let table = Self.consumeTable(lines: lines, idx: &idx, headerLine: trimmed) {
                    blocks.append(table)
                    continue
                }
            }
            
            if trimmed.first == ">" {
                if let quote = Self.consumeBlockquote(lines: lines, idx: &idx) {
                    blocks.append(quote)
                }
                continue
            }
            
            if Self.bulletItemText(from: trimmed) != nil {
                blocks.append(Self.consumeBulletList(lines: lines, idx: &idx))
                continue
            }
            
            if Self.orderedItem(from: trimmed) != nil {
                blocks.append(Self.consumeOrderedList(lines: lines, idx: &idx))
                continue
            }
            
            blocks.append(Self.consumeParagraph(lines: lines, idx: &idx, firstLine: trimmed))
        }
        
        return blocks
    }
    
    
    private static func splitLinesUTF8(_ source: String) -> [Substring] {
        let utf8 = source.utf8
        var result: [Substring] = []
        result.reserveCapacity(16)
        var lineStart = utf8.startIndex
        var cursor = lineStart
        while cursor < utf8.endIndex {
            if utf8[cursor] == 0x0A { // '\n'
                let lineEnd = (cursor > lineStart && utf8[utf8.index(before: cursor)] == 0x0D)
                    ? utf8.index(before: cursor)
                    : cursor
                result.append(source[lineStart..<lineEnd])
                cursor = utf8.index(after: cursor)
                lineStart = cursor
            } else {
                cursor = utf8.index(after: cursor)
            }
        }
        let tailEnd = (utf8.endIndex > lineStart && utf8[utf8.index(before: utf8.endIndex)] == 0x0D)
            ? utf8.index(before: utf8.endIndex)
            : utf8.endIndex
        result.append(source[lineStart..<tailEnd])
        return result
    }
    
    
    private static func trimLine(_ raw: Substring) -> Substring {
        let utf8 = raw.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        while start < end {
            let b = utf8[start]
            if b == 0x20 || b == 0x09 {
                start = utf8.index(after: start)
            } else {
                break
            }
        }
        while end > start {
            let prev = utf8.index(before: end)
            let b = utf8[prev]
            if b == 0x20 || b == 0x09 {
                end = prev
            } else {
                break
            }
        }
        return raw[start..<end]
    }
    
    
    private static func stripCR(_ raw: Substring) -> Substring {
        raw
    }
    
    
    private static func parseHeading(_ trimmed: Substring) -> NewsMarkdownBlock? {
        guard trimmed.first == "#" else { return nil }
        var count = 0
        var cursor = trimmed.startIndex
        while cursor < trimmed.endIndex, trimmed[cursor] == "#", count < 5 {
            count += 1
            cursor = trimmed.index(after: cursor)
        }
        guard count >= 1, count <= 4 else { return nil }
        if cursor < trimmed.endIndex, trimmed[cursor] != " " { return nil }
        let title = Self.trimLine(trimmed[cursor...])
        guard !title.isEmpty else { return nil }
        return .heading(level: count, text: String(title))
    }
    
    
    private static func consumeCodeBlock(lines: [Substring], idx: inout Int, opening: Substring) -> NewsMarkdownBlock {
        let lang = String(Self.trimLine(opening.dropFirst(3)))
        idx += 1
        var codeLines: [Substring] = []
        while idx < lines.count {
            if Self.trimLine(lines[idx]).hasPrefix("```") {
                idx += 1
                break
            }
            codeLines.append(Self.stripCR(lines[idx]))
            idx += 1
        }
        return .codeBlock(language: lang, code: codeLines.joined(separator: "\n"))
    }
    
    
    private static func consumeTable(lines: [Substring], idx: inout Int, headerLine: Substring) -> NewsMarkdownBlock? {
        let headers = Self.splitTableRow(headerLine)
        guard !headers.isEmpty else { return nil }
        idx += 2
        var rows: [[String]] = []
        while idx < lines.count {
            let rTrim = Self.trimLine(lines[idx])
            guard !rTrim.isEmpty, rTrim.contains("|") else { break }
            rows.append(Self.splitTableRow(rTrim))
            idx += 1
        }
        return .table(headers: headers, rows: rows)
    }
    
    
    private static func consumeBlockquote(lines: [Substring], idx: inout Int) -> NewsMarkdownBlock? {
        var quoteLines: [Substring] = []
        while idx < lines.count {
            let qTrim = Self.trimLine(lines[idx])
            guard qTrim.first == ">" else { break }
            let body = Self.trimLine(qTrim.dropFirst())
            if !body.isEmpty { quoteLines.append(body) }
            idx += 1
        }
        guard !quoteLines.isEmpty else { return nil }
        return .blockquote(quoteLines.joined(separator: "\n"))
    }
    
    
    private static func consumeBulletList(lines: [Substring], idx: inout Int) -> NewsMarkdownBlock {
        var items: [String] = []
        while idx < lines.count {
            if let text = Self.bulletItemText(from: Self.trimLine(lines[idx])) {
                items.append(text)
                idx += 1
            } else {
                break
            }
        }
        return .bulletList(items)
    }
    
    
    private static func consumeOrderedList(lines: [Substring], idx: inout Int) -> NewsMarkdownBlock {
        var items: [(number: String, text: String)] = []
        while idx < lines.count {
            if let item = Self.orderedItem(from: Self.trimLine(lines[idx])) {
                items.append(item)
                idx += 1
            } else {
                break
            }
        }
        return .orderedList(items)
    }
    
    
    private static func consumeParagraph(lines: [Substring], idx: inout Int, firstLine: Substring) -> NewsMarkdownBlock {
        var paraLines: [Substring] = [firstLine]
        idx += 1
        while idx < lines.count {
            let nextTrim = Self.trimLine(lines[idx])
            if nextTrim.isEmpty
                || nextTrim.first == "#"
                || nextTrim.hasPrefix("```")
                || nextTrim.first == ">"
                || nextTrim == "---"
                || nextTrim == "***"
                || Self.bulletItemText(from: nextTrim) != nil
                || Self.orderedItem(from: nextTrim) != nil
                || (nextTrim.contains("|") && idx + 1 < lines.count && Self.isTableSeparator(Self.trimLine(lines[idx + 1])))
            {
                break
            }
            paraLines.append(nextTrim)
            idx += 1
        }
        return .paragraph(paraLines.joined(separator: "\n"))
    }
    
    
    private static func bulletItemText(from trimmed: Substring) -> String? {
        guard let first = trimmed.first else { return nil }
        if first == "-" || first == "*" || first == "•" {
            let rest = trimmed.dropFirst()
            if rest.first == " " {
                return String(Self.trimLine(rest.dropFirst()))
            }
        }
        return nil
    }
    
    
    private static func orderedItem(from trimmed: Substring) -> (number: String, text: String)? {
        guard let first = trimmed.first, first.isASCII, first.isNumber else { return nil }
        guard let dotIdx = trimmed.firstIndex(of: ".") else { return nil }
        let numSlice = trimmed[..<dotIdx]
        guard !numSlice.isEmpty, numSlice.count <= 3, numSlice.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let afterDot = trimmed.index(after: dotIdx)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        let text = Self.trimLine(trimmed[trimmed.index(after: afterDot)...])
        return (String(numSlice), String(text))
    }
    
    
    private static func isTableSeparator(_ trimmed: Substring) -> Bool {
        var hasPipe = false
        var hasDash = false
        for byte in trimmed.utf8 {
            switch byte {
                case 0x7C: hasPipe = true   // |
                case 0x2D: hasDash = true   // -
                case 0x3A, 0x20, 0x09: break // :, space, tab
                default: return false
            }
        }
        return hasPipe && hasDash
    }
    
    
    private static func splitTableRow(_ trimmed: Substring) -> [String] {
        var row = trimmed
        if row.first == "|" { row = row.dropFirst() }
        if row.last == "|" { row = row.dropLast() }
        return row.split(separator: "|", omittingEmptySubsequences: false)
            .map { String(Self.trimLine($0)) }
    }
}


struct NewsMarkdownContentView: View {
    
    let markdown: String
    let isStreaming: Bool
    let tokens: StudioColorTokens
    let secondaryInk: Color
    let mutedInk: Color
    
    @State private var copiedCodeKey: String?
    
    
    var body: some View {
        let blocks = MarkdownRenderCache.blocks(for: self.markdown)
        
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                let key = "md-\(idx)"
                NewsMarkdownBlockRow(
                    block: block,
                    tokens: self.tokens,
                    secondaryInk: self.secondaryInk,
                    mutedInk: self.mutedInk,
                    isCopied: self.copiedCodeKey == key,
                    onCopyCode: { code in
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        self.copiedCodeKey = key
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            if self.copiedCodeKey == key { self.copiedCodeKey = nil }
                        }
                    }
                )
                .equatable()
            }
            
            if self.isStreaming {
                TypewriterStreamingCursor(accent: self.tokens.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


private struct NewsMarkdownBlockRow: View, Equatable {
    
    let block: NewsMarkdownBlock
    let tokens: StudioColorTokens
    let secondaryInk: Color
    let mutedInk: Color
    let isCopied: Bool
    let onCopyCode: (String) -> Void
    
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.block == rhs.block && lhs.tokens == rhs.tokens && lhs.isCopied == rhs.isCopied
    }
    
    
    var body: some View {
        switch self.block {
            case .heading(let level, let text):
                self.inlineMarkdownText(text)
                    .font(.system(size: level == 1 ? 16 : (level == 2 ? 14.5 : 13.5), weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk)
                    .padding(.top, level <= 2 ? 4 : 2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
            case .paragraph(let text):
                self.inlineMarkdownText(text)
                    .font(.system(size: 13.2, weight: .regular))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.92))
                    .lineSpacing(5.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
            case .bulletList(let items):
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(self.tokens.accent.opacity(0.80))
                                .frame(width: 4.5, height: 4.5)
                                .padding(.top, 6.5)
                            
                            self.inlineMarkdownText(item)
                                .font(.system(size: 13.2, weight: .regular))
                                .foregroundStyle(self.tokens.primaryInk.opacity(0.92))
                                .lineSpacing(5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.leading, 2)
                
            case .orderedList(let items):
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 7) {
                            Text("\(item.number).")
                                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(self.tokens.accentText)
                                .frame(minWidth: 18, alignment: .trailing)
                                .padding(.top, 1)
                            
                            self.inlineMarkdownText(item.text)
                                .font(.system(size: 13.2, weight: .regular))
                                .foregroundStyle(self.tokens.primaryInk.opacity(0.92))
                                .lineSpacing(5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                
            case .blockquote(let text):
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(self.tokens.accent)
                        .frame(width: 3)
                    
                    self.inlineMarkdownText(text)
                        .font(.system(size: 12.8, weight: .regular))
                        .foregroundStyle(self.secondaryInk)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                
            case .codeBlock(let language, let code):
                self.codeBlockView(language: language, code: code)
                
            case .table(let headers, let rows):
                self.tableBlockView(headers: headers, rows: rows)
                
            case .divider:
                Rectangle()
                    .fill(self.tokens.hairline)
                    .frame(height: 0.8)
                    .padding(.vertical, 2)
        }
    }
    
    
    private func codeBlockView(language: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(self.mutedInk)
                
                Spacer()
                
                Button {
                    self.onCopyCode(code)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: self.isCopied ? "checkmark" : "doc.on.doc")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(self.isCopied ? AppLanguage.text("已复制", en: "Copied") : AppLanguage.text("复制代码", en: "Copy"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(self.isCopied ? self.tokens.accentText : self.mutedInk)
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(self.tokens.insetHover)
            
            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(self.tokens.primaryInk)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(self.tokens.hairline, lineWidth: 0.75)
        )
    }
    
    
    private func tableBlockView(headers: [String], rows: [[String]]) -> some View {
        let colCount = max(1, headers.count)
        return ScrollView(.horizontal, showsIndicators: true) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { col in
                        self.inlineMarkdownText(headers[col])
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(self.tokens.primaryInk)
                            .textSelection(.enabled)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .frame(minWidth: 84, maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background(self.tokens.insetHover)
                
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Rectangle().fill(self.tokens.hairline).frame(height: 0.5)
                    HStack(spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { col in
                            let cell = col < row.count ? row[col] : ""
                            self.inlineMarkdownText(cell)
                                .font(.system(size: 11.8))
                                .foregroundStyle(self.secondaryInk)
                                .textSelection(.enabled)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .frame(minWidth: 84, maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(self.tokens.hairline, lineWidth: 0.75)
        )
    }
    
    
    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attr = MarkdownRenderCache.attributedInline(for: raw) {
            return Text(attr)
        }
        return Text(raw)
    }
}


/// Crisp pulsing streaming typewriter caret shown while AI is actively streaming characters.
private struct TypewriterStreamingCursor: View {
    
    let accent: Color
    @State private var pulse = false
    
    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(self.accent)
                .frame(width: 6, height: 13)
                .opacity(self.pulse ? 0.25 : 0.95)
                .animation(.easeInOut(duration: 0.52).repeatForever(autoreverses: true), value: self.pulse)
        }
        .onAppear {
            self.pulse = true
        }
    }
}
