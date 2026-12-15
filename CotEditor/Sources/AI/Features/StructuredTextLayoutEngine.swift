//
//  StructuredTextLayoutEngine.swift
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

import Foundation

/// Deterministic two-pass plain-text layout engine for `清洗规整` and `语义规整`.
///
/// Pass 1 analyzes document-wide structure (relative ATX heading levels, dominant space indentation
/// unit, and flush-left numbered section style) so sibling headings at the same semantic level
/// always land on identical Tab stops.
///
/// Pass 2 emits normalized plain text with strict `\t` hierarchical indentation, keeping fenced
/// code blocks verbatim and aligning multi-column tables via `AIDocumentTextCleaner`.
nonisolated enum StructuredTextLayoutEngine {
    
    /// Cleans and structures Markdown or mixed plain text into Tab-indented plain text.
    static func clean(
        _ text: String,
        tableMetrics: AIDocumentTextCleaner.TableLayoutMetrics = .defaultMonospace
    ) -> String {
        
        let lines = Self.sanitizeLines(text)
        let profile = DocumentProfile.analyze(lines: lines)
        var emitter = LayoutEmitter(lines: lines, profile: profile, tableMetrics: tableMetrics)
        return emitter.emit()
    }
    
    
    /// Computes visual indentation width (`\t` = 4, ASCII/NBSP space = 1, full-width space = 2).
    static func visualIndentWidth(of line: String) -> Int {
        
        var width = 0
        for scalar in line.unicodeScalars {
            switch scalar.value {
                case 0x0009: width += 4
                case 0x0020, 0x00A0: width += 1
                case 0x3000: width += 2
                default: return width
            }
        }
        return width
    }
    
    
    /// Normalizes line endings and strips zero-width format characters outside fenced code blocks.
    private static func sanitizeLines(_ text: String) -> [String] {
        
        let rawLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        
        var insideFence = false
        return rawLines.map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                insideFence.toggle()
                return line
            }
            guard !insideFence else { return line }
            return Self.strippingZeroWidthScalars(line)
        }
    }
    
    
    private static func strippingZeroWidthScalars(_ text: String) -> String {
        
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
                case 0x200B, 0x200C, 0x200D, 0xFEFF:
                    continue
                default:
                    scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}


// MARK: - Line Classification & Parsing

private nonisolated enum LineClassifier {
    
    struct NumberedItem: Equatable, Sendable {
        let number: Int
        let text: String
        let wasBoldTitle: Bool
    }
    
    struct DecimalHeading: Equatable, Sendable {
        let prefix: String
        let depth: Int
        let text: String
        let wasBoldTitle: Bool
    }
    
    struct ChineseSection: Equatable, Sendable {
        let level: Int
        let text: String
        let wasBold: Bool
    }
    
    private static let decimalHeadingRegex = try! NSRegularExpression(
        pattern: #"^(\d+(?:\.\d+)+)(?:\s+|、)(.+)$"#
    )
    private static let chineseLevel0Regex = try! NSRegularExpression(
        pattern: #"^(?:[一二三四五六七八九十]+、|第[一二三四五六七八九十0-9]+[部分章节])\s*(.+)$"#
    )
    private static let chineseLevel1Regex = try! NSRegularExpression(
        pattern: #"^(?:（[一二三四五六七八九十]+）|\([一二三四五六七八九十]+\))[ \t]*(.+)$"#
    )
    private static let chineseLevel2Regex = try! NSRegularExpression(
        pattern: #"^(?:（[0-9]+）|\([0-9]+\))[ \t]*(.+)$"#
    )
    private static let bulletSpacesRegex = try! NSRegularExpression(
        pattern: #"^([\-*+•◦▪])[ \t]+(.*)$"#
    )
    
    private static let sentenceEndingScalars: Set<Unicode.Scalar> = ["。", "！", "？", "!", "?", "；"]
    private static let colonDisallowedStemScalars: Set<Unicode.Scalar> = [
        "。", "！", "？", "，", ",", "；", ";", "：", ":", "!", "?",
    ]
    
    
    /// Unwraps standalone outer `**...**` (or broken `**...*` / `**...**：`) only when closing at line end.
    static func unwrapEmphasisWrapper(_ trimmed: String) -> (inner: String, wasBoldStandalone: Bool) {
        
        guard trimmed.hasPrefix("**") else { return (trimmed, false) }
        let rest = String(trimmed.dropFirst(2))
        
        if rest.hasSuffix("**") {
            let inner = String(rest.dropLast(2)).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty, !inner.contains("**") {
                return (inner, true)
            }
        } else if rest.hasSuffix("**：") || rest.hasSuffix("**:") {
            let colon = String(rest.suffix(1))
            let innerBody = String(rest.dropLast(3)).trimmingCharacters(in: .whitespaces)
            if !innerBody.isEmpty, !innerBody.contains("**") {
                return (innerBody + colon, true)
            }
        } else if rest.hasSuffix("*：") || rest.hasSuffix("*:") {
            let colon = String(rest.suffix(1))
            let innerBody = String(rest.dropLast(2)).trimmingCharacters(in: .whitespaces)
            if !innerBody.isEmpty, !innerBody.contains("**"), !innerBody.contains("*") {
                return (innerBody + colon, true)
            }
        } else if rest.hasSuffix("*") {
            let inner = String(rest.dropLast(1)).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty, !inner.contains("**"), !inner.contains("*") {
                return (inner, true)
            }
        }
        
        return (trimmed, false)
    }
    
    
    /// Parses a bullet item (`- `, `* `, `+ `, `• `, `◦ `, `▪ `), collapsing extra spaces after the marker.
    static func parseBulletItem(in line: String) -> String? {
        
        let nsLine = line as NSString
        let range = NSRange(location: 0, length: nsLine.length)
        guard let match = Self.bulletSpacesRegex.firstMatch(in: line, range: range),
              match.numberOfRanges == 3
        else { return nil }
        
        var text = nsLine.substring(with: match.range(at: 2))
        if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
            text = "✅ " + String(text.dropFirst(4))
        } else if text.hasPrefix("[ ] ") {
            text = String(text.dropFirst(4))
        }
        let cleaned = AIDocumentTextCleaner.inline(text)
        return cleaned.isEmpty ? nil : cleaned
    }
    
    
    /// Parses `1. ...`, `1) ...`, `1、...`, `1.中文`, or bold-wrapped `**1. 标题**`.
    static func parseNumberedItem(in line: String) -> NumberedItem? {
        
        let (unwrapped, wasOuterBold) = Self.unwrapEmphasisWrapper(line)
        let digits = unwrapped.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        
        let rest = unwrapped.dropFirst(digits.count)
        let rawBody: Substring
        if rest.hasPrefix(". ") || rest.hasPrefix(".\t") || rest.hasPrefix(") ") || rest.hasPrefix(")\t") {
            rawBody = rest.dropFirst(2).drop(while: { $0 == " " || $0 == "\t" })
        } else if rest.hasPrefix("、") {
            rawBody = rest.dropFirst(1).drop(while: { $0 == " " || $0 == "\t" })
        } else if rest.hasPrefix("."), let afterDot = rest.dropFirst().unicodeScalars.first,
                  CharacterSet.hanCharacters.contains(afterDot)
        {
            rawBody = rest.dropFirst(1)
        } else {
            return nil
        }
        
        let bodyString = String(rawBody).trimmingCharacters(in: .whitespaces)
        let (_, wasBodyBold) = Self.unwrapEmphasisWrapper(bodyString)
        let cleaned = AIDocumentTextCleaner.inline(bodyString)
        guard !cleaned.isEmpty else { return nil }
        
        return NumberedItem(
            number: number,
            text: cleaned,
            wasBoldTitle: wasOuterBold || wasBodyBold
        )
    }
    
    
    /// Parses decimal headings such as `1.1 背景` or `1.1.1 方案` while ignoring decimal prose (`3.14 倍`).
    static func parseDecimalHeading(in line: String) -> DecimalHeading? {
        
        let (unwrapped, wasOuterBold) = Self.unwrapEmphasisWrapper(line)
        let nsLine = unwrapped as NSString
        let range = NSRange(location: 0, length: nsLine.length)
        guard let match = Self.decimalHeadingRegex.firstMatch(in: unwrapped, range: range),
              match.numberOfRanges == 3
        else { return nil }
        
        let prefix = nsLine.substring(with: match.range(at: 1))
        guard !prefix.hasPrefix("0.") else { return nil }
        
        let rawBody = nsLine.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
        let (_, wasBodyBold) = Self.unwrapEmphasisWrapper(rawBody)
        let cleaned = AIDocumentTextCleaner.inline(rawBody)
        let isBold = wasOuterBold || wasBodyBold
        guard Self.isShortSubheadingText(cleaned, wasBoldTitle: isBold) else { return nil }
        
        let dotCount = prefix.count { $0 == "." }
        return DecimalHeading(
            prefix: prefix,
            depth: min(3, max(1, dotCount)),
            text: cleaned,
            wasBoldTitle: isBold
        )
    }
    
    
    /// Parses tiered Chinese headings: level 0 (`一、`/`第一章`), level 1 (`（一）`), level 2 (`（1）`).
    static func parseChineseSection(in line: String) -> ChineseSection? {
        
        let (unwrapped, wasBold) = Self.unwrapEmphasisWrapper(line)
        let nsLine = unwrapped as NSString
        let range = NSRange(location: 0, length: nsLine.length)
        
        let level: Int?
        if Self.chineseLevel0Regex.firstMatch(in: unwrapped, range: range) != nil {
            level = 0
        } else if Self.chineseLevel1Regex.firstMatch(in: unwrapped, range: range) != nil {
            level = 1
        } else if Self.chineseLevel2Regex.firstMatch(in: unwrapped, range: range) != nil {
            level = 2
        } else {
            level = nil
        }
        guard let resolvedLevel = level else { return nil }
        
        let cleaned = AIDocumentTextCleaner.inline(unwrapped)
        guard !cleaned.isEmpty else { return nil }
        return ChineseSection(level: resolvedLevel, text: cleaned, wasBold: wasBold)
    }
    
    
    /// Returns true when a numbered item text reads like a concise subheading rather than a full sentence.
    static func isShortSubheadingText(_ cleanedText: String, wasBoldTitle: Bool) -> Bool {
        
        guard !cleanedText.isEmpty else { return false }
        let maxLen = wasBoldTitle ? 56 : 42
        guard cleanedText.count <= maxLen else { return false }
        return !cleanedText.unicodeScalars.contains { Self.sentenceEndingScalars.contains($0) }
    }
    
    
    /// Returns true when a short line ends with `：` or `:` and contains no sentence/clause punctuation.
    static func isShortColonLabel(_ cleanedText: String, wasBoldStandalone: Bool) -> Bool {
        
        guard cleanedText.hasSuffix("：") || cleanedText.hasSuffix(":") else { return false }
        let stem = String(cleanedText.dropLast()).trimmingCharacters(in: .whitespaces)
        let maxStemLength = wasBoldStandalone ? 36 : 24
        guard !stem.isEmpty, stem.count <= maxStemLength else { return false }
        return !stem.unicodeScalars.contains { Self.colonDisallowedStemScalars.contains($0) }
    }
}


private extension CharacterSet {
    static let hanCharacters = CharacterSet(charactersIn: Unicode.Scalar(0x4E00)!...Unicode.Scalar(0x9FFF)!)
}


// MARK: - Pass 1: Document Profile Analysis

private nonisolated struct DocumentProfile: Sendable {
    
    let atxDepthMap: [Int: Int]
    let hasATXHeadings: Bool
    let spaceIndentUnit: Int
    let hasFlushNumberedSections: Bool
    
    
    static func analyze(lines: [String]) -> DocumentProfile {
        
        var levelSet: Set<Int> = []
        var level1Count = 0
        var minSpaceIndent: Int?
        var insideFence = false
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                insideFence.toggle()
                continue
            }
            guard !insideFence, !trimmed.isEmpty else { continue }
            
            if let heading = AIDocumentTextCleaner.heading(in: trimmed) {
                levelSet.insert(heading.level)
                if heading.level == 1 {
                    level1Count += 1
                }
            }
            
            if !line.hasPrefix("\t") {
                let width = StructuredTextLayoutEngine.visualIndentWidth(of: line)
                if width >= 2 {
                    minSpaceIndent = min(minSpaceIndent ?? width, width)
                }
            }
        }
        
        let sortedLevels = levelSet.sorted()
        var depthMap: [Int: Int] = [:]
        if sortedLevels.count >= 2, sortedLevels[0] == 1, level1Count == 1 {
            depthMap[1] = 0
            for (idx, level) in sortedLevels.dropFirst().enumerated() {
                depthMap[level] = min(3, idx)
            }
        } else {
            for (idx, level) in sortedLevels.enumerated() {
                depthMap[level] = min(3, idx)
            }
        }
        
        let spaceIndentUnit: Int
        if let minSpaceIndent {
            if minSpaceIndent >= 4 {
                spaceIndentUnit = 4
            } else if minSpaceIndent == 3 {
                spaceIndentUnit = 3
            } else {
                spaceIndentUnit = 2
            }
        } else {
            spaceIndentUnit = 4
        }
        
        let hasATX = !sortedLevels.isEmpty
        let hasFlushNumbered = !hasATX && Self.detectFlushNumberedSections(in: lines)
        
        return DocumentProfile(
            atxDepthMap: depthMap,
            hasATXHeadings: hasATX,
            spaceIndentUnit: spaceIndentUnit,
            hasFlushNumberedSections: hasFlushNumbered
        )
    }
    
    
    /// Converts mixed leading `\t` and space runs into discrete Tab levels using `spaceIndentUnit`.
    func rawIndentLevels(of line: String) -> Int {
        
        var tabs = 0
        var spaceUnits = 0
        for scalar in line.unicodeScalars {
            switch scalar.value {
                case 0x0009:
                    tabs += 1
                case 0x0020, 0x00A0:
                    spaceUnits += 1
                case 0x3000:
                    spaceUnits += 2
                default:
                    return Self.combineIndent(tabs: tabs, spaceUnits: spaceUnits, unit: self.spaceIndentUnit)
            }
        }
        return Self.combineIndent(tabs: tabs, spaceUnits: spaceUnits, unit: self.spaceIndentUnit)
    }
    
    
    private static func combineIndent(tabs: Int, spaceUnits: Int, unit: Int) -> Int {
        
        let extra = spaceUnits < 2 ? 0 : max(1, (spaceUnits + unit / 2) / unit)
        return min(4, tabs + extra)
    }
    
    
    private static func detectFlushNumberedSections(in lines: [String]) -> Bool {
        
        var insideFence = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                insideFence.toggle()
                continue
            }
            guard !insideFence,
                  !trimmed.isEmpty,
                  StructuredTextLayoutEngine.visualIndentWidth(of: line) == 0,
                  let numbered = LineClassifier.parseNumberedItem(in: trimmed)
            else { continue }
            
            if Self.hasSectionFollower(in: lines, after: idx, numbered: numbered) {
                return true
            }
        }
        return false
    }
    
    
    private static func hasSectionFollower(
        in lines: [String],
        after index: Int,
        numbered: LineClassifier.NumberedItem
    ) -> Bool {
        
        var nextIndex = index + 1
        while nextIndex < lines.count, lines[nextIndex].trimmingCharacters(in: .whitespaces).isEmpty {
            nextIndex += 1
        }
        guard nextIndex < lines.count else { return false }
        
        let nextLine = lines[nextIndex]
        if StructuredTextLayoutEngine.visualIndentWidth(of: nextLine) > 0 {
            return true
        }
        let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
        if LineClassifier.parseBulletItem(in: nextTrimmed) != nil {
            return true
        }
        return LineClassifier.isShortSubheadingText(numbered.text, wasBoldTitle: numbered.wasBoldTitle)
            && !AIDocumentTextCleaner.isHorizontalRule(nextTrimmed)
            && !AIDocumentTextCleaner.isTableRow(nextLine)
            && LineClassifier.parseNumberedItem(in: nextTrimmed) == nil
            && !nextTrimmed.hasPrefix("```")
    }
}


// MARK: - Pass 2: Deterministic Hierarchical Layout Emitter

private nonisolated struct LayoutEmitter {
    
    private enum SubParentKind {
        case numberedItem
        case colonLabel
        case decimalHeading
    }
    
    private struct SubParent {
        let kind: SubParentKind
        let tabs: Int
        let sourceIndent: Int
        let isHeadingLike: Bool
        var hasEmittedChild: Bool = false
    }
    
    private struct NextNonEmptyInfo {
        let index: Int
        let hasBlankBetween: Bool
        let rawLine: String
        let trimmed: String
        let visualIndent: Int
    }
    
    private let lines: [String]
    private let profile: DocumentProfile
    private let tableMetrics: AIDocumentTextCleaner.TableLayoutMetrics
    
    private var output: [String] = []
    private var index = 0
    private var insideSection = false
    private var insideATXSection = false
    private var sectionHeadingTabs = 0
    private var sectionBodyBaseTabs = 0
    private var parentSectionBodyBaseTabs = 0
    private var justEmittedHeading = false
    private var lastRawTopSectionNumber: Int?
    private var lastResolvedTopSectionNumber: Int?
    private var indentStack: [Int] = []
    private var activeSubParent: SubParent?
    
    
    init(
        lines: [String],
        profile: DocumentProfile,
        tableMetrics: AIDocumentTextCleaner.TableLayoutMetrics
    ) {
        self.lines = lines
        self.profile = profile
        self.tableMetrics = tableMetrics
    }
    
    
    mutating func emit() -> String {
        
        while self.index < self.lines.count {
            let rawLine = self.lines[self.index]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            
            if trimmed.hasPrefix("```") {
                self.handleFencedCodeBlock()
            } else if trimmed.isEmpty {
                self.handleBlankLine()
            } else if AIDocumentTextCleaner.isHorizontalRule(trimmed) {
                self.handleHorizontalRule()
            } else if let heading = AIDocumentTextCleaner.heading(in: trimmed) {
                self.handleATXHeading(heading)
            } else if AIDocumentTextCleaner.isTableStart(lines: self.lines, at: self.index) {
                self.handleTableBlock()
            } else if AIDocumentTextCleaner.isTableRow(rawLine) {
                self.handleSingleTableRow(rawLine)
            } else {
                self.handleContentLine(rawLine: rawLine, trimmed: trimmed)
            }
        }
        
        var cleaned = self.output.map { AIDocumentTextCleaner.stripTrailingWhitespace($0) }
        while cleaned.first?.isEmpty == true { cleaned.removeFirst() }
        while cleaned.last?.isEmpty == true { cleaned.removeLast() }
        return cleaned.joined(separator: "\n")
    }
    
    
    private mutating func handleFencedCodeBlock() {
        
        self.justEmittedHeading = false
        self.index += 1
        let tabCount: Int
        if self.activeSubParent != nil {
            tabCount = min(4, self.activeSubParent!.tabs + 1)
            self.activeSubParent?.hasEmittedChild = true
        } else {
            tabCount = self.insideSection ? max(1, self.sectionBodyBaseTabs) : 0
        }
        let codePrefix = String(repeating: "\t", count: tabCount)
        while self.index < self.lines.count,
              !self.lines[self.index].trimmingCharacters(in: .whitespaces).hasPrefix("```")
        {
            let codeLine = self.lines[self.index]
            self.output.append(codeLine.isEmpty ? "" : codePrefix + codeLine)
            self.index += 1
        }
        self.index += 1
        self.indentStack.removeAll()
    }
    
    
    private mutating func handleBlankLine() {
        
        if !self.justEmittedHeading {
            self.appendBlankSeparatorIfNeeded()
        }
        self.indentStack.removeAll()
        if let parent = self.activeSubParent, parent.hasEmittedChild || !parent.isHeadingLike {
            self.activeSubParent = nil
        }
        self.index += 1
    }
    
    
    private mutating func handleHorizontalRule() {
        
        self.justEmittedHeading = false
        self.appendBlankSeparatorIfNeeded()
        self.indentStack.removeAll()
        self.activeSubParent = nil
        self.index += 1
    }
    
    
    private mutating func handleATXHeading(_ heading: (level: Int, text: String)) {
        
        let depth = self.profile.atxDepthMap[heading.level] ?? 0
        if depth == 0 {
            self.appendBlankSeparatorIfNeeded()
            self.output.append(heading.text)
            self.sectionHeadingTabs = 0
            self.sectionBodyBaseTabs = 1
            self.parentSectionBodyBaseTabs = 1
        } else {
            if !self.justEmittedHeading {
                self.appendBlankSeparatorIfNeeded()
            }
            self.output.append(String(repeating: "\t", count: depth) + heading.text)
            self.sectionHeadingTabs = depth
            self.sectionBodyBaseTabs = min(4, depth + 1)
        }
        self.insideSection = true
        self.insideATXSection = true
        self.justEmittedHeading = true
        self.activeSubParent = nil
        self.lastRawTopSectionNumber = nil
        self.lastResolvedTopSectionNumber = nil
        self.indentStack.removeAll()
        self.index += 1
    }
    
    
    private mutating func handleTableBlock() {
        
        self.justEmittedHeading = false
        var tableRows: [[String]] = [AIDocumentTextCleaner.tableCells(self.lines[self.index]).map { AIDocumentTextCleaner.inline($0) }]
        self.index += 2
        while self.index < self.lines.count, AIDocumentTextCleaner.isTableRow(self.lines[self.index]) {
            tableRows.append(AIDocumentTextCleaner.tableCells(self.lines[self.index]).map { AIDocumentTextCleaner.inline($0) })
            self.index += 1
        }
        let prefix = self.currentTablePrefix()
        for formatted in AIDocumentTextCleaner.formatStructuredTableRows(
            tableRows,
            leadingPrefix: prefix,
            metrics: self.tableMetrics
        ) {
            self.output.append(formatted)
        }
        self.indentStack.removeAll()
    }
    
    
    private mutating func handleSingleTableRow(_ rawLine: String) {
        
        self.justEmittedHeading = false
        let prefix = self.currentTablePrefix()
        let cells = AIDocumentTextCleaner.tableCells(rawLine).map { AIDocumentTextCleaner.inline($0) }
        if let formatted = AIDocumentTextCleaner.formatStructuredTableRows(
            [cells],
            leadingPrefix: prefix,
            metrics: self.tableMetrics
        ).first {
            self.output.append(formatted)
        }
        self.indentStack.removeAll()
        self.index += 1
    }
    
    
    private mutating func currentTablePrefix() -> String {
        
        let tabs: Int
        if self.activeSubParent != nil {
            tabs = min(4, self.activeSubParent!.tabs + 1)
            self.activeSubParent?.hasEmittedChild = true
        } else {
            tabs = self.insideSection ? max(1, self.sectionBodyBaseTabs) : 0
        }
        return String(repeating: "\t", count: tabs)
    }
    
    
    private mutating func handleContentLine(rawLine: String, trimmed: String) {
        
        let visualIndent = StructuredTextLayoutEngine.visualIndentWidth(of: rawLine)
        var content = trimmed
        var isBlockquote = false
        if content.hasPrefix(">") {
            isBlockquote = true
            content = String(content.dropFirst()).trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                self.index += 1
                return
            }
        }
        
        let (unwrapped, wasBoldStandalone) = LineClassifier.unwrapEmphasisWrapper(content)
        let cleanedStandalone = AIDocumentTextCleaner.inline(unwrapped)
        
        if !isBlockquote,
           let chinese = LineClassifier.parseChineseSection(in: content),
           self.canEmitChineseSection(chinese, visualIndent: visualIndent)
        {
            self.handleChineseSection(chinese)
            return
        }
        
        if !isBlockquote,
           let decimal = LineClassifier.parseDecimalHeading(in: content)
        {
            self.handleDecimalHeading(decimal, visualIndent: visualIndent)
            return
        }
        
        if !isBlockquote,
           !self.insideATXSection,
           visualIndent == 0,
           let numbered = LineClassifier.parseNumberedItem(in: content),
           self.shouldTreatAsTopLevelNumberedSection(numbered, at: self.index)
        {
            self.handleTopNumberedSection(numbered)
            return
        }
        
        if !isBlockquote,
           !self.insideATXSection,
           visualIndent == 0,
           LineClassifier.parseBulletItem(in: content) == nil,
           LineClassifier.parseNumberedItem(in: content) == nil,
           !LineClassifier.isShortColonLabel(cleanedStandalone, wasBoldStandalone: wasBoldStandalone),
           self.isTopLevelPlainOrBoldHeading(rawTrimmed: content, wasBoldStandalone: wasBoldStandalone)
        {
            self.handleTopPlainHeading(cleanedText: cleanedStandalone)
            return
        }
        
        if !isBlockquote,
           LineClassifier.parseBulletItem(in: content) == nil,
           LineClassifier.parseNumberedItem(in: content) == nil,
           LineClassifier.isShortColonLabel(cleanedStandalone, wasBoldStandalone: wasBoldStandalone),
           self.hasColonLabelFollower(after: self.index)
        {
            self.handleColonSubLabel(
                cleanedText: cleanedStandalone,
                rawLine: rawLine,
                visualIndent: visualIndent
            )
            return
        }
        
        if let bulletText = LineClassifier.parseBulletItem(in: content) {
            self.handleBulletItem(bulletText, visualIndent: visualIndent)
            return
        }
        
        if let numbered = LineClassifier.parseNumberedItem(in: content) {
            self.handleInSectionNumberedItem(numbered, visualIndent: visualIndent)
            return
        }
        
        self.handleRegularLine(cleanedText: AIDocumentTextCleaner.inline(content), rawLine: rawLine, visualIndent: visualIndent)
    }
    
    
    private func canEmitChineseSection(_ chinese: LineClassifier.ChineseSection, visualIndent: Int) -> Bool {
        
        if chinese.level == 0 {
            return !self.insideATXSection && visualIndent == 0
        }
        return self.insideSection
    }
    
    
    private mutating func handleChineseSection(_ chinese: LineClassifier.ChineseSection) {
        
        if chinese.level == 0 {
            self.appendBlankSeparatorIfNeeded()
            self.output.append(chinese.text)
            self.insideSection = true
            self.sectionHeadingTabs = 0
            self.sectionBodyBaseTabs = 1
            self.parentSectionBodyBaseTabs = 1
            self.lastRawTopSectionNumber = nil
            self.lastResolvedTopSectionNumber = nil
        } else {
            if !self.justEmittedHeading {
                self.appendBlankSeparatorIfNeeded()
            }
            let base = max(1, self.parentSectionBodyBaseTabs)
            let tabs = chinese.level == 1 ? base : min(3, base + 1)
            self.output.append(String(repeating: "\t", count: tabs) + chinese.text)
            self.sectionBodyBaseTabs = min(4, tabs + 1)
        }
        self.justEmittedHeading = true
        self.activeSubParent = nil
        self.indentStack.removeAll()
        self.index += 1
    }
    
    
    private mutating func handleDecimalHeading(_ decimal: LineClassifier.DecimalHeading, visualIndent: Int) {
        
        if !self.justEmittedHeading {
            self.appendBlankSeparatorIfNeeded()
        }
        let base = self.insideSection ? max(1, self.parentSectionBodyBaseTabs) : 0
        let tabs = min(4, base + (decimal.depth - 1))
        self.output.append(String(repeating: "\t", count: tabs) + "\(decimal.prefix) \(decimal.text)")
        self.activeSubParent = SubParent(
            kind: .decimalHeading,
            tabs: tabs,
            sourceIndent: visualIndent,
            isHeadingLike: true
        )
        self.justEmittedHeading = true
        self.indentStack.removeAll()
        self.index += 1
    }
    
    
    private func shouldTreatAsTopLevelNumberedSection(_ numbered: LineClassifier.NumberedItem, at lineIndex: Int) -> Bool {
        
        if self.profile.hasFlushNumberedSections {
            return true
        }
        guard let next = self.nextNonEmptyLine(after: lineIndex) else { return false }
        if next.visualIndent > 0 || LineClassifier.parseBulletItem(in: next.trimmed) != nil {
            return true
        }
        return LineClassifier.isShortSubheadingText(numbered.text, wasBoldTitle: numbered.wasBoldTitle)
            && self.isRegularParagraphLine(next)
    }
    
    
    private mutating func handleTopNumberedSection(_ numbered: LineClassifier.NumberedItem) {
        
        let resolvedNumber: Int
        if let prevResolved = self.lastResolvedTopSectionNumber,
           let prevRaw = self.lastRawTopSectionNumber,
           numbered.number == prevResolved || numbered.number == prevRaw
        {
            resolvedNumber = prevResolved + 1
        } else {
            resolvedNumber = numbered.number
        }
        self.lastRawTopSectionNumber = numbered.number
        self.lastResolvedTopSectionNumber = resolvedNumber
        
        self.appendBlankSeparatorIfNeeded()
        self.output.append("\(resolvedNumber). \(numbered.text)")
        self.insideSection = true
        self.sectionHeadingTabs = 0
        self.sectionBodyBaseTabs = 1
        self.parentSectionBodyBaseTabs = 1
        self.justEmittedHeading = true
        self.activeSubParent = nil
        self.indentStack.removeAll()
        self.index += 1
    }
    
    
    private func isTopLevelPlainOrBoldHeading(rawTrimmed: String, wasBoldStandalone: Bool) -> Bool {
        
        if AIDocumentTextCleaner.isPlainHeading(rawTrimmed, lines: self.lines, at: self.index) {
            return true
        }
        guard wasBoldStandalone, let next = self.nextNonEmptyLine(after: self.index) else { return false }
        let cleaned = AIDocumentTextCleaner.inline(rawTrimmed)
        return cleaned.count <= 48
            && !AIDocumentTextCleaner.isHorizontalRule(next.trimmed)
            && !next.trimmed.isEmpty
    }
    
    
    private mutating func handleTopPlainHeading(cleanedText: String) {
        
        self.appendBlankSeparatorIfNeeded()
        self.output.append(cleanedText)
        self.insideSection = true
        self.sectionHeadingTabs = 0
        self.sectionBodyBaseTabs = 1
        self.parentSectionBodyBaseTabs = 1
        self.justEmittedHeading = true
        self.activeSubParent = nil
        self.indentStack.removeAll()
        self.index += 1
    }
    
    
    private func hasColonLabelFollower(after lineIndex: Int) -> Bool {
        
        guard let next = self.nextNonEmptyLine(after: lineIndex) else { return false }
        if AIDocumentTextCleaner.isHorizontalRule(next.trimmed) { return false }
        if AIDocumentTextCleaner.heading(in: next.trimmed) != nil { return false }
        return true
    }
    
    
    private mutating func handleColonSubLabel(
        cleanedText: String,
        rawLine: String,
        visualIndent: Int
    ) {
        
        if !self.justEmittedHeading {
            self.appendBlankSeparatorIfNeeded()
        }
        let tabs: Int
        if self.insideSection {
            if visualIndent == 0 {
                tabs = self.parentSectionBodyBaseTabs
            } else {
                tabs = min(3, max(self.parentSectionBodyBaseTabs, self.profile.rawIndentLevels(of: rawLine)))
            }
        } else {
            tabs = visualIndent == 0 ? 0 : min(3, self.profile.rawIndentLevels(of: rawLine))
        }
        self.output.append(String(repeating: "\t", count: tabs) + cleanedText)
        self.activeSubParent = SubParent(
            kind: .colonLabel,
            tabs: tabs,
            sourceIndent: visualIndent,
            isHeadingLike: true
        )
        self.justEmittedHeading = true
        self.indentStack.removeAll()
        self.index += 1
    }
    
    
    private mutating func handleBulletItem(_ bulletText: String, visualIndent: Int) {
        
        self.justEmittedHeading = false
        let tabs: Int
        if let parent = self.activeSubParent,
           parent.kind == .colonLabel
            || parent.kind == .decimalHeading
            || (parent.kind == .numberedItem && visualIndent >= parent.sourceIndent)
        {
            let depth = self.relativeIndentLevel(for: visualIndent)
            tabs = min(4, parent.tabs + 1 + depth)
            self.activeSubParent?.hasEmittedChild = true
        } else {
            if let parent = self.activeSubParent, visualIndent < parent.sourceIndent {
                self.activeSubParent = nil
            }
            let depth = self.relativeIndentLevel(for: visualIndent)
            let baseTabs = self.insideSection ? self.sectionBodyBaseTabs : (visualIndent > 0 ? 1 : 0)
            tabs = min(4, baseTabs + depth)
        }
        self.output.append(String(repeating: "\t", count: tabs) + "- " + bulletText)
        self.index += 1
    }
    
    
    private mutating func handleInSectionNumberedItem(_ numbered: LineClassifier.NumberedItem, visualIndent: Int) {
        
        var siblingTabsOverride: Int?
        if let parent = self.activeSubParent {
            if parent.kind == .numberedItem, visualIndent <= parent.sourceIndent {
                if parent.hasEmittedChild {
                    self.appendBlankSeparatorIfNeeded()
                }
                if visualIndent == parent.sourceIndent {
                    siblingTabsOverride = parent.tabs
                }
                self.activeSubParent = nil
            } else if parent.kind == .colonLabel, visualIndent < parent.sourceIndent {
                self.activeSubParent = nil
            }
        }
        
        let tabs: Int
        if let siblingTabsOverride {
            tabs = siblingTabsOverride
        } else if let parent = self.activeSubParent,
                  parent.kind == .colonLabel || parent.kind == .decimalHeading || visualIndent > parent.sourceIndent
        {
            tabs = min(4, parent.tabs + 1)
            self.activeSubParent?.hasEmittedChild = true
        } else {
            let depth = self.relativeIndentLevel(for: visualIndent)
            let baseTabs = self.insideSection ? self.sectionBodyBaseTabs : (visualIndent > 0 ? 1 : 0)
            tabs = min(4, baseTabs + depth)
        }
        
        self.output.append(String(repeating: "\t", count: tabs) + "\(numbered.number). " + numbered.text)
        
        let isShortSub = LineClassifier.isShortSubheadingText(numbered.text, wasBoldTitle: numbered.wasBoldTitle)
        if let next = self.nextNonEmptyLine(after: self.index),
           self.shouldOpenNumberedSubParent(
               next: next,
               currentIndent: visualIndent,
               currentNumber: numbered.number,
               isShortSubheading: isShortSub,
               wasBoldTitle: numbered.wasBoldTitle
           )
        {
            self.activeSubParent = SubParent(
                kind: .numberedItem,
                tabs: tabs,
                sourceIndent: visualIndent,
                isHeadingLike: isShortSub
            )
            self.justEmittedHeading = isShortSub
            self.indentStack.removeAll()
        } else {
            self.justEmittedHeading = false
        }
        
        self.index += 1
    }
    
    
    private func shouldOpenNumberedSubParent(
        next: NextNonEmptyInfo,
        currentIndent: Int,
        currentNumber: Int,
        isShortSubheading: Bool,
        wasBoldTitle: Bool
    ) -> Bool {
        
        if next.visualIndent > currentIndent {
            return true
        }
        if LineClassifier.parseBulletItem(in: next.trimmed) != nil, next.visualIndent >= currentIndent {
            return true
        }
        guard isShortSubheading,
              next.visualIndent >= currentIndent,
              self.isRegularParagraphLine(next)
        else { return false }
        
        if !next.hasBlankBetween || wasBoldTitle {
            return true
        }
        if let afterParagraph = self.nextNonEmptyLine(after: next.index),
           let sibling = LineClassifier.parseNumberedItem(in: afterParagraph.trimmed),
           sibling.number == currentNumber + 1
        {
            return true
        }
        return false
    }
    
    
    private mutating func handleRegularLine(cleanedText: String, rawLine: String, visualIndent: Int) {
        
        self.justEmittedHeading = false
        guard !cleanedText.isEmpty else {
            self.index += 1
            return
        }
        
        let tabs: Int
        if let parent = self.activeSubParent,
           parent.kind == .colonLabel
            || parent.kind == .decimalHeading
            || (parent.kind == .numberedItem && (parent.isHeadingLike || visualIndent > parent.sourceIndent))
        {
            tabs = min(4, parent.tabs + 1)
            self.activeSubParent?.hasEmittedChild = true
        } else if self.insideSection {
            if visualIndent == 0 {
                tabs = self.sectionBodyBaseTabs
            } else {
                tabs = min(4, max(self.sectionBodyBaseTabs, self.profile.rawIndentLevels(of: rawLine)))
            }
        } else {
            tabs = min(3, self.profile.rawIndentLevels(of: rawLine))
        }
        self.output.append(String(repeating: "\t", count: tabs) + cleanedText)
        self.index += 1
    }
    
    
    private mutating func appendBlankSeparatorIfNeeded() {
        
        if let last = self.output.last, !last.isEmpty {
            self.output.append("")
        }
    }
    
    
    private mutating func relativeIndentLevel(for visualIndent: Int) -> Int {
        
        while let top = self.indentStack.last, top > visualIndent {
            self.indentStack.removeLast()
        }
        if self.indentStack.last != visualIndent {
            self.indentStack.append(visualIndent)
        }
        return max(0, self.indentStack.count - 1)
    }
    
    
    private func nextNonEmptyLine(after lineIndex: Int) -> NextNonEmptyInfo? {
        
        var cursor = lineIndex + 1
        var sawBlank = false
        while cursor < self.lines.count {
            let candidate = self.lines[cursor]
            let trimmed = candidate.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                sawBlank = true
                cursor += 1
                continue
            }
            return NextNonEmptyInfo(
                index: cursor,
                hasBlankBetween: sawBlank,
                rawLine: candidate,
                trimmed: trimmed,
                visualIndent: StructuredTextLayoutEngine.visualIndentWidth(of: candidate)
            )
        }
        return nil
    }
    
    
    private func isRegularParagraphLine(_ info: NextNonEmptyInfo) -> Bool {
        
        guard !info.trimmed.hasPrefix("```"),
              !AIDocumentTextCleaner.isHorizontalRule(info.trimmed),
              !AIDocumentTextCleaner.isTableRow(info.rawLine),
              AIDocumentTextCleaner.heading(in: info.trimmed) == nil,
              LineClassifier.parseBulletItem(in: info.trimmed) == nil,
              LineClassifier.parseNumberedItem(in: info.trimmed) == nil,
              LineClassifier.parseDecimalHeading(in: info.trimmed) == nil,
              LineClassifier.parseChineseSection(in: info.trimmed) == nil
        else { return false }
        
        let (unwrapped, wasBold) = LineClassifier.unwrapEmphasisWrapper(info.trimmed)
        let cleaned = AIDocumentTextCleaner.inline(unwrapped)
        return !LineClassifier.isShortColonLabel(cleaned, wasBoldStandalone: wasBold)
    }
}
