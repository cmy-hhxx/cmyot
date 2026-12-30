//
//  DocumentMarkdownPreviewRenderer.swift
//
//  CotEditor
//  https://coteditor.com
//
//  ---------------------------------------------------------------------------
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import SwiftUI

/// Fast, deterministic AppKit Markdown + Transclusion + Preformatted Monospace renderer for Document Center.
enum DocumentMarkdownPreviewRenderer {
    
    nonisolated static let transclusionURLScheme = "cotdoc"
    private static let maxRenderedChars = 120_000
    
    private nonisolated static let codeSyntaxNames: Set<String> = [
        "swift", "python", "javascript", "typescript", "json", "yaml", "toml", "xml",
        "html", "css", "sql", "shell script", "bash", "c", "c++", "rust", "go", "java", "ruby",
    ]
    
    private nonisolated static let treeAndBoxGlyphs: [String] = [
        "├──", "└──", "│", "┌", "┐", "└", "┘", "┬", "┴", "┼", "──", "══",
    ]
    
    
    nonisolated static func isCodeSyntax(_ syntax: String) -> Bool {
        Self.codeSyntaxNames.contains(syntax.lowercased())
    }
    
    
    /// Detects unfenced ASCII directory trees, column-aligned architecture sketches (`dashboard/   === 看板层`),
    /// and tab/space-indented code blocks so proportional fonts never destroy column alignment.
    nonisolated static func isPreformattedAlignedLine(_ rawLine: String) -> Bool {
        guard !rawLine.isEmpty else { return false }
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("#") || trimmed.hasPrefix(">") || trimmed.hasPrefix("![[") {
            return false
        }
        
        // 1. Box-drawing / ASCII tree glyphs
        for glyph in Self.treeAndBoxGlyphs where rawLine.contains(glyph) {
            return true
        }
        
        // 2. Explicit column-annotation separators (`dashboard/   === 看板层`, `a --> b`)
        if trimmed.contains("===") || trimmed.contains("<--") || trimmed.contains("-->") || trimmed.contains("==>") {
            let ruleChars = CharacterSet(charactersIn: "=-*_ ")
            let isPureHorizontalRule = trimmed.unicodeScalars.allSatisfy { ruleChars.contains($0) }
            if !isPureHorizontalRule {
                return true
            }
        }
        
        // 3. Three or more consecutive internal spaces or an internal tab used for column alignment
        let nonLeading = rawLine.drop(while: { $0 == " " || $0 == "\t" })
        if nonLeading.contains("   ") || nonLeading.contains("\t") {
            return true
        }
        
        // 4. Bare directory path lines (`eval_harness/`, `src/core/`)
        if trimmed.hasSuffix("/"),
           !trimmed.contains(" "),
           !trimmed.hasPrefix("http://"),
           !trimmed.hasPrefix("https://"),
           trimmed.count <= 64
        {
            return true
        }
        
        // 5. Four-space or tab-indented code lines (excluding Markdown lists)
        if (rawLine.hasPrefix("    ") || rawLine.hasPrefix("\t")),
           Self.parseListItem(rawLine) == nil
        {
            return true
        }
        
        return false
    }
    
    
    private nonisolated static func isCompanionFilenameLine(_ trimmed: String) -> Bool {
        guard !trimmed.isEmpty, !trimmed.contains(" "), trimmed.count <= 48 else { return false }
        let lower = trimmed.lowercased()
        for ext in [".md", ".swift", ".py", ".ts", ".tsx", ".js", ".json", ".yaml", ".yml", ".toml", ".sh", ".sql"] {
            if lower.hasSuffix(ext) { return true }
        }
        return false
    }
    
    
    @MainActor
    static func render(
        text: String,
        syntax: String,
        isDark: Bool,
        accentColor: NSColor? = nil,
        highlightTerms: [String]
    ) -> (attributed: NSAttributedString, firstHighlightRange: NSRange?) {
        let capped = text.count > Self.maxRenderedChars
            ? String(text.prefix(Self.maxRenderedChars)) + "\n\n…"
            : text
        let resolvedAccent: NSColor
        if let accentColor {
            resolvedAccent = accentColor
        } else {
            resolvedAccent = StudioPaletteManager.shared.activeNSAccentColor
        }
        
        let attributed: NSMutableAttributedString
        if Self.isCodeSyntax(syntax) {
            attributed = Self.renderMonospaceDocument(capped)
        } else {
            attributed = Self.renderStructuredMarkdown(capped, isDark: isDark, accentColor: resolvedAccent)
        }
        
        let firstMatch = Self.applyKeywordHighlights(to: attributed, terms: highlightTerms)
        return (attributed, firstMatch)
    }
    
    
    // MARK: Monospace Code Document
    
    private static func renderMonospaceDocument(_ text: String) -> NSMutableAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4.5
        return NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ])
    }
    
    
    // MARK: Lightweight Structured Markdown + Preformatted Tree + Transclusion Blocks
    
    private static func renderStructuredMarkdown(
        _ raw: String,
        isDark: Bool,
        accentColor: NSColor
    ) -> NSMutableAttributedString {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let output = NSMutableAttributedString()
        let codeBg = isDark
            ? NSColor.white.withAlphaComponent(0.05)
            : NSColor.black.withAlphaComponent(0.036)
        
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            
            if trimmed.isEmpty {
                idx += 1
                continue
            }
            
            // 1. Fenced code block
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count, !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                if idx < lines.count { idx += 1 }
                output.append(Self.codeBlock(codeLines.joined(separator: "\n"), background: codeBg))
                continue
            }
            
            // 2. Transclusion reference `![[doc:<id>|<title>]]`
            if let transclusion = Self.parseTransclusionLine(trimmed) {
                output.append(Self.transclusionBlock(
                    docID: transclusion.docID,
                    title: transclusion.title,
                    accentColor: accentColor,
                    isDark: isDark
                ))
                idx += 1
                continue
            }
            
            // 3. ATX Heading `#` .. `####`
            if let heading = Self.parseHeading(trimmed) {
                output.append(Self.headingBlock(heading.text, level: heading.level, isFirst: output.length == 0))
                idx += 1
                continue
            }
            
            // 4. Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                output.append(Self.horizontalRuleBlock())
                idx += 1
                continue
            }
            
            // 5. Markdown Table (2+ adjacent pipe rows)
            if trimmed.contains("|"), idx + 1 < lines.count, lines[idx + 1].contains("|") {
                var tableLines: [String] = []
                while idx < lines.count, lines[idx].trimmingCharacters(in: .whitespaces).contains("|") {
                    tableLines.append(lines[idx])
                    idx += 1
                }
                let formatted = MarkdownTableFormatter.formatTables(in: tableLines.joined(separator: "\n"))
                output.append(Self.codeBlock(formatted, background: codeBg))
                continue
            }
            
            // 6. Unfenced Preformatted / Column-Aligned / Directory-Tree Block
            if Self.isPreformattedAlignedLine(line) {
                let (alignedLines, nextIdx) = Self.collectPreformattedRun(in: lines, startingAt: idx)
                output.append(Self.preformattedTreeBlock(alignedLines.joined(separator: "\n"), background: codeBg))
                idx = nextIdx
                continue
            }
            
            // 7. Blockquote
            if trimmed.hasPrefix(">") {
                var quoteBody = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                while quoteBody.hasPrefix(">") {
                    quoteBody = String(quoteBody.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                output.append(Self.quoteBlock(quoteBody, codeBg: codeBg))
                idx += 1
                continue
            }
            
            // 8. Checklist / Bullet / Ordered List
            if let list = Self.parseListItem(line) {
                output.append(Self.listItemBlock(
                    marker: list.marker,
                    text: list.text,
                    depth: list.depth,
                    isDone: list.isDone,
                    accentColor: accentColor,
                    codeBg: codeBg
                ))
                idx += 1
                continue
            }
            
            // 9. Standard Paragraph
            output.append(Self.paragraphBlock(trimmed, codeBg: codeBg))
            idx += 1
        }
        
        return output
    }
    
    
    /// Collects contiguous preformatted/directory-tree lines (bridging single blank lines and trailing filename leaves like `Readme.md`).
    private static func collectPreformattedRun(
        in lines: [String],
        startingAt startIdx: Int
    ) -> (collected: [String], nextIndex: Int) {
        var collected: [String] = []
        var idx = startIdx
        while idx < lines.count {
            let current = lines[idx]
            let trimmed = current.trimmingCharacters(in: .whitespaces)
            
            if Self.isPreformattedAlignedLine(current) || (!collected.isEmpty && Self.isCompanionFilenameLine(trimmed)) {
                collected.append(current)
                idx += 1
                continue
            }
            
            // Bridge a single blank line inside an author's spaced directory tree (`eval_harness/\n\ndashboard/ === ...`)
            if trimmed.isEmpty,
               idx + 1 < lines.count,
               (Self.isPreformattedAlignedLine(lines[idx + 1])
                || Self.isCompanionFilenameLine(lines[idx + 1].trimmingCharacters(in: .whitespaces)))
            {
                idx += 1
                continue
            }
            
            break
        }
        return (collected, idx)
    }
    
    
    // MARK: Block Parsers & Builders
    
    nonisolated static func parseTransclusionLine(_ trimmed: String) -> (docID: String, title: String)? {
        guard trimmed.hasPrefix("![["), trimmed.hasSuffix("]]") else { return nil }
        let inner = String(trimmed.dropFirst(3).dropLast(2)).trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty else { return nil }
        let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let target = String(parts[0]).trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return nil }
        let label = parts.count > 1
            ? String(parts[1]).trimmingCharacters(in: .whitespaces)
            : target
        return (target, label.isEmpty ? target : label)
    }
    
    
    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...4).contains(hashes) else { return nil }
        let rest = String(trimmed.dropFirst(hashes))
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let clean = rest.trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : (hashes, clean)
    }
    
    
    private nonisolated static func parseListItem(_ rawLine: String) -> (marker: String, text: String, depth: Int, isDone: Bool)? {
        var leadingSpaces = 0
        for ch in rawLine {
            if ch == " " { leadingSpaces += 1 }
            else if ch == "\t" { leadingSpaces += 4 }
            else { break }
        }
        let depth = min(4, leadingSpaces / 2)
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        
        for (prefix, marker, done) in [
            ("- [x] ", "✓", true),
            ("- [X] ", "✓", true),
            ("- [ ] ", "○", false),
            ("* [x] ", "✓", true),
            ("* [ ] ", "○", false),
            ("- ", "•", false),
            ("* ", "•", false),
            ("+ ", "•", false),
        ] {
            if trimmed.hasPrefix(prefix) {
                return (marker, String(trimmed.dropFirst(prefix.count)), depth, done)
            }
        }
        
        if let nonDigit = trimmed.firstIndex(where: { !$0.isNumber }),
           nonDigit > trimmed.startIndex,
           trimmed.distance(from: trimmed.startIndex, to: nonDigit) <= 3,
           trimmed[nonDigit] == "." || trimmed[nonDigit] == ")"
        {
            let next = trimmed.index(after: nonDigit)
            if next < trimmed.endIndex, trimmed[next] == " " {
                let numMarker = String(trimmed[...nonDigit])
                let body = String(trimmed[trimmed.index(after: next)...]).trimmingCharacters(in: .whitespaces)
                return (numMarker, body, depth, false)
            }
        }
        return nil
    }
    
    
    private static func headingBlock(_ text: String, level: Int, isFirst: Bool) -> NSAttributedString {
        let size: CGFloat = switch level {
            case 1: 18.5
            case 2: 15.5
            case 3: 14.0
            default: 13.5
        }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4.0
        style.paragraphSpacingBefore = isFirst ? 0 : (level <= 2 ? 15 : 10)
        style.paragraphSpacing = level == 1 ? 9 : 6
        return NSAttributedString(string: Self.stripInlineDelimiters(text) + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ])
    }
    
    
    private static func paragraphBlock(_ text: String, codeBg: NSColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5.5
        style.paragraphSpacing = 8.0
        let attr = Self.inlineFormatted(
            text,
            baseFont: .systemFont(ofSize: 13.5, weight: .regular),
            baseColor: .labelColor,
            codeBg: codeBg,
            paragraphStyle: style
        )
        attr.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
        return attr
    }
    
    
    private static func quoteBlock(_ text: String, codeBg: NSColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4.5
        style.paragraphSpacing = 6.5
        style.firstLineHeadIndent = 14
        style.headIndent = 14
        let out = NSMutableAttributedString(string: "▎ ", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.tertiaryLabelColor,
            .paragraphStyle: style,
        ])
        out.append(Self.inlineFormatted(
            text,
            baseFont: .systemFont(ofSize: 13, weight: .regular),
            baseColor: .secondaryLabelColor,
            codeBg: codeBg,
            paragraphStyle: style
        ))
        out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
        return out
    }
    
    
    private static func listItemBlock(
        marker: String,
        text: String,
        depth: Int,
        isDone: Bool,
        accentColor: NSColor,
        codeBg: NSColor
    ) -> NSAttributedString {
        let baseIndent = CGFloat(depth) * 16
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4.5
        style.paragraphSpacing = 4.5
        style.firstLineHeadIndent = baseIndent
        style.headIndent = baseIndent + 18
        
        let markerColor: NSColor = isDone ? accentColor : .secondaryLabelColor
        let out = NSMutableAttributedString(string: "\(marker)\t", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: markerColor,
            .paragraphStyle: style,
        ])
        style.tabStops = [NSTextTab(textAlignment: .left, location: baseIndent + 18)]
        
        let textColor: NSColor = isDone ? .secondaryLabelColor : .labelColor
        out.append(Self.inlineFormatted(
            text,
            baseFont: .systemFont(ofSize: 13.5, weight: .regular),
            baseColor: textColor,
            codeBg: codeBg,
            paragraphStyle: style
        ))
        out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
        return out
    }
    
    
    private static func codeBlock(_ code: String, background: NSColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.5
        style.paragraphSpacingBefore = 5
        style.paragraphSpacing = 9
        style.firstLineHeadIndent = 12
        style.headIndent = 12
        return NSAttributedString(string: code + "\n", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .backgroundColor: background,
            .paragraphStyle: style,
        ])
    }
    
    
    private static func preformattedTreeBlock(_ rawBlock: String, background: NSColor) -> NSAttributedString {
        let expandedTabs = rawBlock.replacingOccurrences(of: "\t", with: "    ")
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3.5
        style.paragraphSpacing = 0
        style.firstLineHeadIndent = 10
        style.headIndent = 10
        
        let out = NSMutableAttributedString(string: expandedTabs, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .backgroundColor: background,
            .paragraphStyle: style,
        ])
        let spacerStyle = NSMutableParagraphStyle()
        spacerStyle.paragraphSpacing = 9
        out.append(NSAttributedString(string: "\n", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular),
            .paragraphStyle: spacerStyle,
        ]))
        return out
    }
    
    
    private static func transclusionBlock(
        docID: String,
        title: String,
        accentColor: NSColor,
        isDark: Bool
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 4
        style.paragraphSpacing = 6
        style.firstLineHeadIndent = 10
        style.headIndent = 10
        
        let encoded = docID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? docID
        let url = URL(string: "\(Self.transclusionURLScheme)://open/\(encoded)")
        let bg = accentColor.withAlphaComponent(isDark ? 0.16 : 0.10)
        
        var attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: accentColor,
            .backgroundColor: bg,
            .paragraphStyle: style,
        ]
        if let url {
            attrs[.link] = url
        }
        return NSAttributedString(string: "↗ 引用原稿：\(title)\n", attributes: attrs)
    }
    
    
    private static func horizontalRuleBlock() -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 6
        style.paragraphSpacing = 8
        return NSAttributedString(string: "────────────────────────\n", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .light),
            .foregroundColor: NSColor.quaternaryLabelColor,
            .paragraphStyle: style,
        ])
    }
    
    
    // MARK: Fast Inline Markdown Formatting (`**bold**` and `` `code` ``)
    
    private static func inlineFormatted(
        _ raw: String,
        baseFont: NSFont,
        baseColor: NSColor,
        codeBg: NSColor,
        paragraphStyle: NSParagraphStyle
    ) -> NSMutableAttributedString {
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle,
        ]
        guard raw.contains("`") || raw.contains("**") else {
            return NSMutableAttributedString(string: raw, attributes: baseAttrs)
        }
        
        let out = NSMutableAttributedString()
        let boldFont = NSFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold)
        let codeFont = NSFont.monospacedSystemFont(ofSize: max(11.5, baseFont.pointSize - 1.0), weight: .regular)
        
        var cursor = raw.startIndex
        while cursor < raw.endIndex {
            if raw[cursor] == "`",
               let closeTick = raw[raw.index(after: cursor)...].firstIndex(of: "`")
            {
                let codeSpan = String(raw[raw.index(after: cursor)..<closeTick])
                var codeAttrs = baseAttrs
                codeAttrs[.font] = codeFont
                codeAttrs[.backgroundColor] = codeBg
                out.append(NSAttributedString(string: codeSpan, attributes: codeAttrs))
                cursor = raw.index(after: closeTick)
                continue
            }
            
            if raw[cursor...].hasPrefix("**"),
               let afterOpen = raw.index(cursor, offsetBy: 2, limitedBy: raw.endIndex),
               let closeRange = raw.range(of: "**", range: afterOpen..<raw.endIndex)
            {
                let boldSpan = String(raw[afterOpen..<closeRange.lowerBound])
                var boldAttrs = baseAttrs
                boldAttrs[.font] = boldFont
                out.append(NSAttributedString(string: boldSpan, attributes: boldAttrs))
                cursor = closeRange.upperBound
                continue
            }
            
            let nextSpecial = raw[raw.index(after: cursor)...].firstIndex(where: { $0 == "`" || $0 == "*" }) ?? raw.endIndex
            out.append(NSAttributedString(string: String(raw[cursor..<nextSpecial]), attributes: baseAttrs))
            cursor = nextSpecial
        }
        return out
    }
    
    
    private static func stripInlineDelimiters(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
    }
    
    
    // MARK: Keyword Highlight Pass
    
    private static func applyKeywordHighlights(
        to attributed: NSMutableAttributedString,
        terms: [String]
    ) -> NSRange? {
        let cleanTerms = terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanTerms.isEmpty, attributed.length > 0 else { return nil }
        
        let nsString = attributed.string as NSString
        let fullLength = nsString.length
        let matchBg = NSColor.systemYellow.withAlphaComponent(0.36)
        var firstMatch: NSRange?
        var budget = 320
        
        for term in cleanTerms {
            var cursor = 0
            while cursor < fullLength && budget > 0 {
                let searchRange = NSRange(location: cursor, length: fullLength - cursor)
                let hit = nsString.range(
                    of: term,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchRange
                )
                guard hit.location != NSNotFound, hit.length > 0 else { break }
                attributed.addAttribute(.backgroundColor, value: matchBg, range: hit)
                if let existing = firstMatch {
                    if hit.location < existing.location { firstMatch = hit }
                } else {
                    firstMatch = hit
                }
                budget -= 1
                cursor = hit.location + hit.length
            }
        }
        return firstMatch
    }
}


// MARK: - Reusable AppKit Structured Preview View

struct StructuredDocumentPreviewView: NSViewRepresentable {
    
    let text: String
    var syntax: String = "Markdown"
    var highlightTerms: [String] = []
    var horizontalInset: CGFloat = 38
    var verticalInset: CGFloat = 28
    var onActivateTransclusionDocID: ((String) -> Void)?
    
    @Environment(\.colorScheme) private var colorScheme
    
    final class Coordinator: NSObject, NSTextViewDelegate {
        var lastText: String?
        var lastSyntax: String?
        var lastIsDark: Bool?
        var lastHighlightKey: String?
        var lastAccentRevision: Int?
        var onActivateTransclusionDocID: ((String) -> Void)?
        
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url: URL? = if let u = link as? URL {
                u
            } else if let s = link as? String {
                URL(string: s)
            } else {
                nil
            }
            guard let url else { return false }
            if url.scheme == DocumentMarkdownPreviewRenderer.transclusionURLScheme {
                let rawDocID = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let decoded = rawDocID.removingPercentEncoding ?? rawDocID
                if !decoded.isEmpty {
                    self.onActivateTransclusionDocID?(decoded)
                    return true
                }
            }
            NSWorkspace.shared.open(url)
            return true
        }
    }
    
    
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    
    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        
        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isRichText = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.textContainerInset = NSSize(width: self.horizontalInset, height: self.verticalInset)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.linkTextAttributes = [
            .foregroundColor: StudioPaletteManager.shared.activeNSAccentColor,
            .cursor: NSCursor.pointingHand,
        ]
        textView.delegate = context.coordinator
        
        scrollView.documentView = textView
        return scrollView
    }
    
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.onActivateTransclusionDocID = self.onActivateTransclusionDocID
        
        let targetInset = NSSize(width: self.horizontalInset, height: self.verticalInset)
        if textView.textContainerInset != targetInset {
            textView.textContainerInset = targetInset
        }
        
        let palette = StudioPaletteManager.shared
        let accentRev = palette.revision
        let isDark = (self.colorScheme == .dark)
        let highlightKey = self.highlightTerms.joined(separator: "\u{1F}")
        guard coordinator.lastText != self.text
            || coordinator.lastSyntax != self.syntax
            || coordinator.lastIsDark != isDark
            || coordinator.lastHighlightKey != highlightKey
            || coordinator.lastAccentRevision != accentRev
        else { return }
        
        coordinator.lastText = self.text
        coordinator.lastSyntax = self.syntax
        coordinator.lastIsDark = isDark
        coordinator.lastHighlightKey = highlightKey
        coordinator.lastAccentRevision = accentRev
        
        let accentNS = palette.activeNSAccentColor
        textView.linkTextAttributes = [
            .foregroundColor: accentNS,
            .cursor: NSCursor.pointingHand,
        ]
        let rendered = DocumentMarkdownPreviewRenderer.render(
            text: self.text,
            syntax: self.syntax,
            isDark: isDark,
            accentColor: accentNS,
            highlightTerms: self.highlightTerms
        )
        textView.textStorage?.setAttributedString(rendered.attributed)
        
        if let matchRange = rendered.firstHighlightRange, let container = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: container)
            textView.scrollRangeToVisible(matchRange)
            textView.showFindIndicator(for: matchRange)
        } else {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }
}


// MARK: - Bounded Physical Paper Sheet Reading Stage (`maxWidth: 760pt`)

/// Centers a document inside an elevated, bounded physical Paper Sheet (`maxWidth: 760pt`)
/// floating over a recessed desk backdrop so ultrawide windows never smear prose across 1600pt voids.
struct DocumentPaperSheetStageView: View {
    
    let text: String
    let syntax: String
    var highlightTerms: [String] = []
    let tokens: StudioColorTokens
    var onActivateTransclusionDocID: ((String) -> Void)?
    
    @Environment(\.colorScheme) private var colorScheme
    
    var body: some View {
        let isDark = (self.colorScheme == .dark)
        let deskBackdrop = isDark
            ? Color(red: 0.082, green: 0.088, blue: 0.098)
            : Color(red: 0.941, green: 0.945, blue: 0.953)
        let paperSurface = isDark
            ? Color(red: 0.129, green: 0.137, blue: 0.153)
            : Color.white
        
        GeometryReader { geo in
            let horizontalDeskMargin: CGFloat = geo.size.width > 860 ? 28 : (geo.size.width > 620 ? 18 : 10)
            let verticalDeskMargin: CGFloat = geo.size.height > 520 ? 18 : 10
            let innerHorizontalInset: CGFloat = geo.size.width > 680 ? 40 : 26
            
            ZStack {
                deskBackdrop
                
                StructuredDocumentPreviewView(
                    text: self.text,
                    syntax: self.syntax,
                    highlightTerms: self.highlightTerms,
                    horizontalInset: innerHorizontalInset,
                    verticalInset: 30,
                    onActivateTransclusionDocID: self.onActivateTransclusionDocID
                )
                .frame(maxWidth: 760, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(paperSurface)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                            lineWidth: 0.65
                        )
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: Color.black.opacity(isDark ? 0.34 : 0.055),
                    radius: 12,
                    y: 4
                )
                .shadow(
                    color: Color.black.opacity(isDark ? 0.20 : 0.03),
                    radius: 2,
                    y: 1
                )
                .padding(.horizontal, horizontalDeskMargin)
                .padding(.vertical, verticalDeskMargin)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
