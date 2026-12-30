//
//  DocumentCenterView.swift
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
import Combine
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// High-speed reusable AppKit text previewer so switching between large documents/reports
/// happens in <1ms with zero SwiftUI `Text` layout teardown, supporting live keyword highlighting.
struct CenterPreviewTextView: NSViewRepresentable {
    
    let text: String
    var monospace: Bool = false
    var highlightTerms: [String] = []
    
    final class Coordinator {
        var lastText: String?
        var lastMonospace: Bool?
        var lastHighlightKey: String?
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
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 30, height: 22)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 5.5
        textView.defaultParagraphStyle = paragraphStyle
        textView.font = self.monospace
            ? .monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : .systemFont(ofSize: 13.5)
        textView.textColor = .labelColor
        
        scrollView.documentView = textView
        return scrollView
    }
    
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        let highlightKey = self.highlightTerms.joined(separator: "\u{1F}")
        
        guard coordinator.lastText != self.text
            || coordinator.lastMonospace != self.monospace
            || coordinator.lastHighlightKey != highlightKey
        else {
            return
        }
        coordinator.lastText = self.text
        coordinator.lastMonospace = self.monospace
        coordinator.lastHighlightKey = highlightKey
        
        let targetFont: NSFont = self.monospace
            ? .monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : .systemFont(ofSize: 13.5)
        let boldFont: NSFont = self.monospace
            ? .monospacedSystemFont(ofSize: 12.5, weight: .semibold)
            : .systemFont(ofSize: 13.5, weight: .semibold)
        if textView.font != targetFont {
            textView.font = targetFont
        }
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 5.5
        let attributed = NSMutableAttributedString(string: self.text, attributes: [
            .font: targetFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle,
        ])
        
        let nsText = self.text as NSString
        let fullLength = nsText.length
        var firstMatchRange: NSRange?
        var remainingHighlights = 400
        let cleanTerms = self.highlightTerms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        
        if !cleanTerms.isEmpty, fullLength > 0 {
            let matchBg = NSColor.systemYellow.withAlphaComponent(0.36)
            for term in cleanTerms {
                var searchLocation = 0
                while searchLocation < fullLength && remainingHighlights > 0 {
                    let searchRange = NSRange(location: searchLocation, length: fullLength - searchLocation)
                    let found = nsText.range(
                        of: term,
                        options: [.caseInsensitive, .diacriticInsensitive],
                        range: searchRange
                    )
                    guard found.location != NSNotFound, found.length > 0 else { break }
                    attributed.addAttributes([
                        .backgroundColor: matchBg,
                        .font: boldFont,
                    ], range: found)
                    if let currentFirst = firstMatchRange {
                        if found.location < currentFirst.location {
                            firstMatchRange = found
                        }
                    } else {
                        firstMatchRange = found
                    }
                    remainingHighlights -= 1
                    searchLocation = found.location + found.length
                }
            }
        }
        
        textView.textStorage?.setAttributedString(attributed)
        if let firstMatchRange, let container = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: container)
            textView.scrollRangeToVisible(firstMatchRange)
            textView.showFindIndicator(for: firstMatchRange)
        } else {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }
}



// MARK: - Agent Auto-Organize Engine (文档中心一键整理)

nonisolated enum DocumentCenterAgentOrganizer {
    
    struct InputItem: Sendable {
        let id: String
        let title: String
        let syntax: String
        let currentGroup: String
        let excerpt: String
        let isUntitled: Bool
    }
    
    struct Assignment: Codable, Sendable, Equatable {
        let id: String
        let group: String
        let suggestedTitle: String?
    }
    
    struct SemanticDeleteProposal: Codable, Sendable, Equatable {
        let id: String
        let reason: String?
    }
    
    struct SemanticMergeProposal: Codable, Sendable, Equatable {
        let primaryId: String
        let mergeIds: [String]
        let mergedTitle: String?
        let group: String?
        let reason: String?
    }
    
    struct Plan: Codable, Sendable, Equatable {
        let assignments: [Assignment]
        let merges: [SemanticMergeProposal]
        let deletes: [SemanticDeleteProposal]
        
        enum CodingKeys: String, CodingKey {
            case assignments
            case merges
            case deletes
        }
        
        init(
            assignments: [Assignment],
            merges: [SemanticMergeProposal] = [],
            deletes: [SemanticDeleteProposal] = []
        ) {
            self.assignments = assignments
            self.merges = merges
            self.deletes = deletes
        }
        
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.assignments = try container.decodeIfPresent([Assignment].self, forKey: .assignments) ?? []
            self.merges = try container.decodeIfPresent([SemanticMergeProposal].self, forKey: .merges) ?? []
            self.deletes = try container.decodeIfPresent([SemanticDeleteProposal].self, forKey: .deletes) ?? []
        }
    }
    
    
    static let bloatedGroupThreshold = 8
    
    static func isMonolithicGroup(count: Int, totalItems: Int) -> Bool {
        if count >= Self.bloatedGroupThreshold {
            return true
        }
        return totalItems >= 4 && Double(count) / Double(max(1, totalItems)) >= 0.70
    }
    
    static let catchAllGroupNames: Set<String> = [
        "未分组", "日常记录", "日常随记", "杂记", "随笔", "默认", "其他", "临时", "综合",
    ]
    
    static let coreTopicPalette: [String] = [
        "评测与数据", "工程与开发", "方案与会议", "周报与待办", "日常随记",
    ]
    
    /// Checks whether a document title is generic / placeholder (including `GeneratedDocumentName`
    /// whimsical names like `"啃瓜的小浣熊"`) and safe for Agent title cleanup.
    static func isGenericUntitled(_ title: String, hasFilePath: Bool) -> Bool {
        if hasFilePath { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = trimmed.lowercased()
        if clean.isEmpty || clean.count == 1 { return true }
        if GeneratedDocumentName.isGeneratedName(trimmed) {
            return true
        }
        let prefixes = [
            "untitled", "未命名", "新建文档", "无标题", "note ", "draft ",
            "草稿", "临时", "新建", "随便写", "备忘", "test", "tmp", "temp",
        ]
        if prefixes.contains(where: { clean == $0.trimmingCharacters(in: .whitespaces) || clean.hasPrefix($0) }) {
            return true
        }
        // Pure digits / timestamps like "111", "222", "20261124", "11-24"
        let strippedPunct = clean.replacingOccurrences(of: #"[\d\-_/\.\s:]+"#, with: "", options: .regularExpression)
        if strippedPunct.isEmpty {
            return true
        }
        return false
    }
    
    
    /// Returns true when a scratch document's title is untitled/whimsical OR a vague generic label
    /// (such as `"笔记1"`, `"方案"`, `"想法"`, `"文档2"`) that AI can safely upgrade to reflect its actual content.
    static func isWeakScratchTitle(_ title: String, hasFilePath: Bool) -> Bool {
        if hasFilePath { return false }
        if Self.isGenericUntitled(title, hasFilePath: false) { return true }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var stem = trimmed
        let trailingChars = CharacterSet.decimalDigits
            .union(.whitespaces)
            .union(CharacterSet(charactersIn: "_-·#()（）vV"))
        while let last = stem.unicodeScalars.last, trailingChars.contains(last) {
            stem.unicodeScalars.removeLast()
        }
        let vagueLabels: Set<String> = [
            "笔记", "文档", "记录", "方案", "想法", "随手记", "随笔", "杂记", "问题", "总结",
            "整理", "资料", "清单", "待办", "新的", "内容", "测试文档", "草稿箱",
            "note", "notes", "doc", "docs", "memo", "scratch", "idea", "ideas", "todo", "plan", "draft",
        ]
        if vagueLabels.contains(stem.lowercased()) {
            return true
        }
        if trimmed.count <= 2, trimmed.unicodeScalars.allSatisfy(\.isASCII) {
            return true
        }
        return false
    }
    
    
    /// Parses the Agent JSON response (tolerating markdown code fences and surrounding prose).
    static func parsePlan(from rawResponse: String, validIDs: Set<String>) -> Plan? {
        var cleaned = rawResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(Plan.self, from: data)
        else { return nil }
        
        var seen = Set<String>()
        var sanitized: [Assignment] = []
        for item in decoded.assignments {
            guard validIDs.contains(item.id), seen.insert(item.id).inserted else { continue }
            let rawGroup = item.group.trimmingCharacters(in: .whitespacesAndNewlines)
            let group = (rawGroup == "未分组" || rawGroup.isEmpty) ? "" : String(rawGroup.prefix(14))
            let title = Self.sanitizeSuggestedTitle(item.suggestedTitle)
            sanitized.append(Assignment(id: item.id, group: group, suggestedTitle: title))
        }
        
        var sanitizedMerges: [SemanticMergeProposal] = []
        for proposal in decoded.merges {
            guard validIDs.contains(proposal.primaryId) else { continue }
            var uniqueMergeIDs: [String] = []
            var mergeSeen = Set<String>([proposal.primaryId])
            for mid in proposal.mergeIds where validIDs.contains(mid) && mergeSeen.insert(mid).inserted {
                uniqueMergeIDs.append(mid)
            }
            guard !uniqueMergeIDs.isEmpty else { continue }
            let cleanGroup: String? = proposal.group.flatMap { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return (trimmed.isEmpty || trimmed == "未分组") ? nil : String(trimmed.prefix(14))
            }
            sanitizedMerges.append(SemanticMergeProposal(
                primaryId: proposal.primaryId,
                mergeIds: uniqueMergeIDs,
                mergedTitle: Self.sanitizeSuggestedTitle(proposal.mergedTitle),
                group: cleanGroup,
                reason: proposal.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        
        var seenDeletes = Set<String>()
        var sanitizedDeletes: [SemanticDeleteProposal] = []
        for item in decoded.deletes {
            guard validIDs.contains(item.id), seenDeletes.insert(item.id).inserted else { continue }
            let reason = item.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            sanitizedDeletes.append(SemanticDeleteProposal(
                id: item.id,
                reason: (reason?.isEmpty == false) ? String(reason!.prefix(24)) : nil
            ))
        }
        
        return (sanitized.isEmpty && sanitizedMerges.isEmpty && sanitizedDeletes.isEmpty)
            ? nil
            : Plan(assignments: sanitized, merges: sanitizedMerges, deletes: sanitizedDeletes)
    }
    
    
    static func sanitizeSuggestedTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\"'“”《》【】#*-•>"))
        guard trimmed.count >= 2,
              !Self.isGenericUntitled(trimmed, hasFilePath: false)
        else { return nil }
        return String(trimmed.prefix(36))
    }
    
    
    /// Fast deterministic local classifier used when AI is unconfigured, offline, or returns partial JSON.
    /// Automatically splits bloated (`>= 8` docs) or catch-all groups by content semantics instead of freezing them.
    static func buildLocalFallbackPlan(
        items: [InputItem],
        existingGroups: [String],
        allowPreserveExisting: Bool = true
    ) -> Plan {
        var groupCounts: [String: Int] = [:]
        for item in items where !item.currentGroup.isEmpty {
            groupCounts[item.currentGroup, default: 0] += 1
        }
        let existingSet = Set(existingGroups)
        
        var assignments: [Assignment] = []
        assignments.reserveCapacity(items.count)
        
        for item in items {
            let resolvedGroup = Self.classifyTopicGroup(
                for: item,
                existingSet: existingSet,
                groupCounts: groupCounts,
                totalItems: items.count,
                allowPreserveExisting: allowPreserveExisting
            )
            let suggestedTitle: String? = item.isUntitled ? Self.deriveTitleFromExcerpt(item.excerpt) : nil
            assignments.append(Assignment(id: item.id, group: resolvedGroup, suggestedTitle: suggestedTitle))
        }
        return Plan(assignments: assignments)
    }
    
    
    private static func classifyTopicGroup(
        for item: InputItem,
        existingSet: Set<String>,
        groupCounts: [String: Int],
        totalItems: Int,
        allowPreserveExisting: Bool
    ) -> String {
        if allowPreserveExisting,
           !item.currentGroup.isEmpty,
           existingSet.contains(item.currentGroup),
           !Self.catchAllGroupNames.contains(item.currentGroup),
           !Self.isMonolithicGroup(count: groupCounts[item.currentGroup, default: 0], totalItems: totalItems)
        {
            return item.currentGroup
        }
        
        let codeSyntaxes: Set<String> = [
            "swift", "python", "javascript", "typescript", "json", "yaml", "toml",
            "html", "css", "sql", "shell script", "bash", "c", "c++", "rust", "go", "java", "ruby",
        ]
        let titleLower = item.title.lowercased()
        let syntaxLower = item.syntax.lowercased()
        let effectiveTitle = item.isUntitled ? "" : item.title
        
        // 1. Prioritize direct title affinity against existing healthy user groups (e.g. "cot优化roadmap" -> "cot优化").
        if !effectiveTitle.isEmpty {
            let sig = OrganizeTopicSignature.extract(title: effectiveTitle, content: item.excerpt, isUntitled: false)
            if !sig.titleProjectStems.isEmpty {
                let bestExisting = existingSet
                    .filter { !Self.catchAllGroupNames.contains($0) && !Self.isMonolithicGroup(count: groupCounts[$0, default: 0], totalItems: totalItems) }
                    .max { lhs, rhs in
                        OrganizeTopicSignature.titleAffinityScore(for: sig, groupName: lhs)
                            < OrganizeTopicSignature.titleAffinityScore(for: sig, groupName: rhs)
                    }
                if let bestExisting,
                   OrganizeTopicSignature.titleAffinityScore(for: sig, groupName: bestExisting) >= 12
                {
                    return bestExisting
                }
            }
        }
        
        // 2. Check explicit title signals before falling back to body excerpts so body examples never hijack the group.
        func matchCategory(in text: String) -> String? {
            if text.contains("会议") || text.contains("纪要") || text.contains("例会") || text.contains("周会") || text.contains("meeting") || text.contains("sync") {
                return "会议纪要"
            }
            if text.contains("方案") || text.contains("需求") || text.contains("prd") || text.contains("设计") || text.contains("规划") || text.contains("架构") || text.contains("roadmap") || text.contains("路线图") {
                return "项目方案"
            }
            if text.contains("评测") || text.contains("重评") || text.contains("归因") || text.contains("badcase") || text.contains("goldencase") || text.contains("评级") || text.contains("压测") || text.contains("基准") || text.contains("看板") || text.contains("eval") || text.contains("benchmark") {
                return "评测分析"
            }
            if text.contains("数据梳理") || text.contains("聚类") || text.contains("统计") || text.contains("指标") || text.contains("大盘") || text.contains("口径") || text.contains("报表") || text.contains("trace") || text.contains("dataset") {
                return "数据分析"
            }
            if text.contains("周报") || text.contains("日报") || text.contains("复盘") || text.contains("总结") || text.contains("todo") || text.contains("清单") || text.contains("排期") || text.contains("待办") {
                return "工作清单"
            }
            return nil
        }
        
        if !effectiveTitle.isEmpty, let titleMatch = matchCategory(in: effectiveTitle.lowercased()) {
            return titleMatch
        }
        
        let sampleLower = (effectiveTitle + "\n" + item.excerpt).lowercased()
        if let bodyMatch = matchCategory(in: sampleLower) {
            return bodyMatch
        }
        if syntaxLower == "json" || syntaxLower == "yaml" || syntaxLower == "toml" || syntaxLower == "xml" || syntaxLower == "csv" || titleLower.hasSuffix(".env") {
            return "配置数据"
        }
        if codeSyntaxes.contains(syntaxLower) || sampleLower.contains("func ") || sampleLower.contains("import ") || sampleLower.contains("class ") || sampleLower.contains("def ") || sampleLower.contains("部署") || sampleLower.contains("worker") || sampleLower.contains("脚本") || sampleLower.contains("docker") {
            return "代码开发"
        }
        if sampleLower.contains("api") || sampleLower.contains("bug") || sampleLower.contains("debug") || sampleLower.contains("排查") || sampleLower.contains("文档") || sampleLower.contains("教程") || sampleLower.contains("笔记") || sampleLower.contains("优化") {
            return "技术笔记"
        }
        return "日常记录"
    }
    
    
    /// Derives a crisp, human-readable title from document content, stripping Markdown chrome,
    /// code fences, URLs, and table divider lines.
    static func deriveTitleFromExcerpt(_ excerpt: String) -> String? {
        for rawLine in excerpt.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { continue }
            
            // Skip horizontal rules & markdown table separator rows (e.g. "|---|---|")
            let ruleSet = CharacterSet(charactersIn: "-*_=|: ")
            if line.count >= 3, line.unicodeScalars.allSatisfy({ ruleSet.contains($0) }) {
                continue
            }
            
            // Turn a markdown table header row into a concise readable title
            if line.hasPrefix("|") && line.contains("|") {
                let cells = line
                    .split(separator: "|", omittingEmptySubsequences: true)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if cells.count >= 2 {
                    let preview = cells.prefix(3).joined(separator: "·")
                    let tableTitle = String("\(preview) 数据表".prefix(22))
                    if !Self.isGenericUntitled(tableTitle, hasFilePath: false) {
                        return tableTitle
                    }
                }
                continue
            }
            
            // Skip bare URL lines
            let lower = line.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") { continue }
            
            // Strip leading markdown heading / quote / bullet / numbered list prefixes
            while let first = line.first, first == "#" || first == ">" {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespaces)
            }
            for prefix in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "+ ", "• "] {
                if line.hasPrefix(prefix) {
                    line.removeFirst(prefix.count)
                    line = line.trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            if let dotIdx = line.firstIndex(where: { !$0.isNumber }),
               dotIdx > line.startIndex,
               line[dotIdx] == "." || line[dotIdx] == ")" || line[dotIdx] == "、"
            {
                let after = line.index(after: dotIdx)
                if after < line.endIndex {
                    line = String(line[after...]).trimmingCharacters(in: .whitespaces)
                }
            }
            
            // Strip inline markdown wrappers and filesystem-unsafe separators
            line = line
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
                .replacingOccurrences(of: "~~", with: "")
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: " ")
                .replacingOccurrences(of: "：", with: " ")
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'“”()（）[]【】—–-，,。.;；、"))
            
            guard line.count >= 2 else { continue }
            
            // Prefer cutting at a natural clause boundary when the first line is a full paragraph
            var candidate = line
            if candidate.count > 22 {
                let stopChars: Set<Character> = ["。", "；", ";", "，", ",", "？", "?", "！", "!"]
                if let breakIdx = candidate.firstIndex(where: { stopChars.contains($0) }),
                   candidate.distance(from: candidate.startIndex, to: breakIdx) >= 6,
                   candidate.distance(from: candidate.startIndex, to: breakIdx) <= 22
                {
                    candidate = String(candidate[..<breakIdx])
                } else {
                    candidate = String(candidate.prefix(20))
                }
                candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: " \t—–-，,。.;；、"))
            }
            
            guard candidate.count >= 2, !Self.isGenericUntitled(candidate, hasFilePath: false) else { continue }
            return candidate
        }
        return nil
    }
    
    
    @MainActor
    static func generatePlan(
        items: [InputItem],
        existingGroups: [String],
        analyticsFeature: String = "documentCenterAgentOrganize"
    ) async -> (plan: Plan, usedAI: Bool) {
        guard !items.isEmpty else {
            return (Plan(assignments: []), false)
        }
        
        let funnelInputs = items.map { item in
            OrganizeFunnelInput(
                id: item.id,
                dbRecordID: item.id,
                title: item.title,
                filePath: item.isUntitled ? nil : item.id,
                syntax: item.syntax,
                currentGroup: item.currentGroup,
                content: item.excerpt,
                updatedAt: Date(),
                isOpenNow: false,
                isUntitled: item.isUntitled
            )
        }
        
        let fullPlan = await DocumentOrganizeFunnel.runFullPipeline(
            items: funnelInputs,
            existingGroups: existingGroups,
            allowRemoteAI: true,
            analyticsFeature: analyticsFeature
        )
        
        let assignedByID = Dictionary(uniqueKeysWithValues: fullPlan.assignments.map { ($0.id, $0) })
        let fallbackMap = Dictionary(
            uniqueKeysWithValues: Self.buildLocalFallbackPlan(items: items, existingGroups: existingGroups).assignments.map { ($0.id, $0) }
        )
        let completeAssignments = items.compactMap { assignedByID[$0.id] ?? fallbackMap[$0.id] }
        return (Plan(assignments: completeAssignments), fullPlan.usedAI)
    }
}


// MARK: - Document Center State

@MainActor @Observable final class DocumentCenterState {
    
    enum SidebarFilter: Hashable {
        case all
        case archived
        case openNow
        case group(String)
        case ungrouped
        case trash
    }
    
    enum TimeHorizon: String, CaseIterable, Equatable {
        case all = "全部时间"
        case today = "今天"
        case last7Days = "近7天"
        case last30Days = "近30天"
        case older = "更早"
        
        func matches(_ date: Date, now: Date = Date()) -> Bool {
            let cal = Calendar.current
            switch self {
                case .all:
                    return true
                case .today:
                    return cal.isDate(date, inSameDayAs: now)
                case .last7Days:
                    let cutoff = cal.date(byAdding: .day, value: -7, to: now) ?? now.addingTimeInterval(-7 * 86_400)
                    return date >= cutoff
                case .last30Days:
                    let cutoff = cal.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 86_400)
                    return date >= cutoff
                case .older:
                    let cutoff = cal.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 86_400)
                    return date < cutoff
            }
        }
    }
    
    struct OrganizeUndoEntry {
        enum Kind {
            case modified
            case deleted
            case mergedPrimary
        }
        
        let kind: Kind
        let itemID: String
        let dbRecordID: String
        let filePath: String?
        let previousGroup: String
        let previousTitle: String
        let titleWasChanged: Bool
        let syntax: String
        let content: String
    }
    
    static let unclusteredTopicKey = "__unclustered__"
    
    struct ManagedDocumentItem: Identifiable, Equatable {
        let id: String
        let dbRecordID: String?
        let title: String
        let effectiveTitle: String
        let promotedFromPlaceholderTitle: String?
        let filePath: String?
        let fileExists: Bool
        let isMissingOnDisk: Bool
        let syntax: String
        let excerpt: String
        let updatedAt: Date
        let isOpenNow: Bool
        let isDirty: Bool
        let isPinned: Bool
        let characterCount: Int
        let compactCharCount: String
        let relativeTimeText: String
        let groupName: String
        let topicCluster: String
        var isTrashed: Bool = false
        var lifecycleStage: DocumentLifecycleStage = .inbox
        var digestSummary: String = ""
        var provenanceRefs: [DocumentProvenanceRef] = []
        var compactedIntoID: String? = nil
        var disambiguationTag: String? = nil
        
        var isDiskFile: Bool {
            guard let path = self.filePath else { return false }
            return !path.isEmpty
        }
        
        var parentFolderName: String {
            guard let path = self.filePath, !path.isEmpty else { return "" }
            let parent = URL(filePath: path).deletingLastPathComponent().lastPathComponent
            return parent.isEmpty ? "本地磁盘" : parent
        }
        
        var abbreviatedParentPath: String {
            guard let path = self.filePath, !path.isEmpty else { return "" }
            let parent = URL(filePath: path).deletingLastPathComponent().path(percentEncoded: false)
            return (parent as NSString).abbreviatingWithTildeInPath
        }
        
        var fileExtensionBadge: String? {
            if let path = self.filePath, !path.isEmpty {
                let ext = URL(filePath: path).pathExtension.uppercased()
                if !ext.isEmpty {
                    return String(ext.prefix(5))
                }
            }
            let syn = self.syntax.lowercased()
            switch syn {
                case "markdown": return self.isDiskFile ? "MD" : nil
                case "swift": return "SWIFT"
                case "python": return "PY"
                case "json": return "JSON"
                case "yaml": return "YAML"
                case "sql": return "SQL"
                case "shell script", "bash": return "SH"
                case "typescript": return "TS"
                case "javascript": return "JS"
                default: return self.isDiskFile ? "TXT" : nil
            }
        }
        
        var disambiguatedDisplayTitle: String {
            guard let tag = self.disambiguationTag, !tag.isEmpty else {
                return self.effectiveTitle
            }
            return "\(self.effectiveTitle) · \(tag)"
        }
        
        var effectiveTopic: String {
            if !self.groupName.isEmpty, self.groupName != "未分组" {
                return self.groupName
            }
            if !self.topicCluster.isEmpty, self.topicCluster != "未分组" {
                return self.topicCluster
            }
            return ""
        }
        
        var isCanonical: Bool { self.isPinned || self.lifecycleStage == .canonical }
        var isArchived: Bool { self.lifecycleStage == .archived }
        var isInbox: Bool { !self.isCanonical && !self.isArchived && !self.isTrashed }
        
        var focusSnippet: String {
            let trimmed = self.digestSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = trimmed.isEmpty ? self.excerpt : trimmed
            return DocumentCenterState.stripRedundantLeadingTitle(from: raw, title: self.effectiveTitle)
        }
        
        /// Lazily fetches the single stored record on demand when opening a virtual note in the editor.
        @MainActor var storedRecord: StoredDocumentRecord? {
            CotLocalDatabase.shared.fetchDocumentRecord(id: self.dbRecordID ?? self.id, filePath: self.filePath)
        }
        
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id
                && lhs.title == rhs.title
                && lhs.effectiveTitle == rhs.effectiveTitle
                && lhs.disambiguationTag == rhs.disambiguationTag
                && lhs.isOpenNow == rhs.isOpenNow
                && lhs.isDirty == rhs.isDirty
                && lhs.isPinned == rhs.isPinned
                && lhs.isMissingOnDisk == rhs.isMissingOnDisk
                && lhs.characterCount == rhs.characterCount
                && lhs.groupName == rhs.groupName
                && lhs.topicCluster == rhs.topicCluster
                && lhs.updatedAt == rhs.updatedAt
                && lhs.isTrashed == rhs.isTrashed
                && lhs.lifecycleStage == rhs.lifecycleStage
                && lhs.digestSummary == rhs.digestSummary
                && lhs.provenanceRefs.count == rhs.provenanceRefs.count
                && lhs.compactedIntoID == rhs.compactedIntoID
        }
    }
    
    struct DocumentGroupSection: Identifiable {
        let name: String
        let items: [ManagedDocumentItem]
        let isUngrouped: Bool
        var id: String { self.isUngrouped ? "__ungrouped__" : "group:\(self.name)" }
    }
    
    var items: [ManagedDocumentItem] = []
    var canonicalItems: [ManagedDocumentItem] = []
    var inboxItems: [ManagedDocumentItem] = []
    var archivedItems: [ManagedDocumentItem] = []
    var trashedItems: [ManagedDocumentItem] = []
    var displayedItems: [ManagedDocumentItem] = []
    var virtualizedRows: [VirtualizedDocumentRowModel] = []
    var groupSections: [DocumentGroupSection] = []
    var collapsedGroups: Set<String> = []
    var collapsedClusterIDs: Set<String> = []
    var defaultCollapseAll: Bool = true
    
    private static let viewModeDefaultsKey = "CotDocumentCenterBrowserViewMode"
    
    var viewMode: DocumentBrowserViewMode = {
        if let raw = UserDefaults.standard.string(forKey: "CotDocumentCenterBrowserViewMode"),
           let saved = DocumentBrowserViewMode(rawValue: raw)
        {
            return saved
        }
        return .gallery
    }() {
        didSet {
            if oldValue != self.viewMode {
                UserDefaults.standard.set(self.viewMode.rawValue, forKey: Self.viewModeDefaultsKey)
            }
        }
    }
    
    var isSidebarCollapsed: Bool = false
    
    // Orthogonal Facets
    var statusFacet: DocumentStatusFacet = .active {
        didSet {
            if oldValue != self.statusFacet {
                self.syncLegacySidebarFilterFromFacets()
                self.recomputeDisplayedItems()
            }
        }
    }
    var originFacet: DocumentOriginFacet = .all {
        didSet {
            if oldValue != self.originFacet {
                self.recomputeDisplayedItems()
            }
        }
    }
    var selectedTopicFacet: String? = nil {
        didSet {
            if oldValue != self.selectedTopicFacet {
                self.syncLegacySidebarFilterFromFacets()
                self.recomputeDisplayedItems()
            }
        }
    }
    var topicFacetOptions: [TopicFacetOption] = []
    var sidebarTopicFolders: [TopicFacetOption] = []
    var sidebarUnclusteredCount: Int = 0
    var diskFileCount: Int = 0
    var scratchpadCount: Int = 0
    var unclusteredCount: Int = 0
    var pinnedCount: Int = 0
    var pendingTriageCandidateCount: Int = 0
    
    var activeSidebarLocation: DocumentSidebarLocation {
        switch self.statusFacet {
            case .trash:
                return .trash
            case .archived:
                return .archived
            case .openNow:
                return .openNow
            case .pinned:
                return .pinned
            case .active:
                if let topic = self.selectedTopicFacet {
                    return .topicFolder(topic)
                }
                switch self.originFacet {
                    case .diskFiles: return .diskFiles
                    case .scratchpads: return .scratchpads
                    case .all: return .all
                }
        }
    }
    
    var timeHorizon: TimeHorizon = .all {
        didSet {
            if oldValue != self.timeHorizon {
                self.recomputeDisplayedItems()
            }
        }
    }
    var relations: [StarMapRelationEdge] = []
    var searchHits: [StarMapSearchHit] = []
    var searchMatchesByID: [String: StarMapSearchEngine.MatchEvaluation] = [:]
    var ftsHitsByID: [String: DocumentFTSSearchHit] = [:]
    var openCount: Int = 0
    var ungroupedCount: Int = 0
    var groupCounts: [String: Int] = [:]
    
    var selectedID: String? {
        didSet {
            if oldValue != self.selectedID {
                self.loadSelectedDocumentBodyIfNeeded()
            }
        }
    }
    
    // Lazy Single-Document Body & Persistent Revisions
    var activeResolvedBody: ResolvedDocumentBody?
    var activeRevisions: [DocumentRevisionRecord] = []
    
    // Mixed-Initiative Triage & Persistent Undo Batch
    var pendingTriagePlan: TriagePlan?
    var latestUndoBatch: DocumentRevisionBatchSummary?
    var isUndoBannerVisible: Bool = false
    
    private var isSyncingFilter = false
    var sidebarFilter: SidebarFilter = .all {
        didSet {
            guard !self.isSyncingFilter, oldValue != self.sidebarFilter else { return }
            self.isSyncingFilter = true
            switch self.sidebarFilter {
                case .all:
                    self.usesStrictExplicitGroupFilter = false
                    self.statusFacet = .active
                    self.originFacet = .all
                    self.selectedTopicFacet = nil
                case .archived:
                    self.usesStrictExplicitGroupFilter = false
                    self.statusFacet = .archived
                    self.originFacet = .all
                    self.selectedTopicFacet = nil
                case .openNow:
                    self.usesStrictExplicitGroupFilter = false
                    self.statusFacet = .openNow
                    self.originFacet = .all
                    self.selectedTopicFacet = nil
                case .group(let name):
                    self.usesStrictExplicitGroupFilter = true
                    self.statusFacet = .active
                    self.originFacet = .all
                    self.selectedTopicFacet = name
                case .ungrouped:
                    self.usesStrictExplicitGroupFilter = true
                    self.statusFacet = .active
                    self.originFacet = .all
                    self.selectedTopicFacet = Self.unclusteredTopicKey
                case .trash:
                    self.usesStrictExplicitGroupFilter = false
                    self.statusFacet = .trash
                    self.originFacet = .all
                    self.selectedTopicFacet = nil
            }
            let isTrash = (self.sidebarFilter == .trash)
            if self.showingTrash != isTrash {
                self.showingTrash = isTrash
            }
            self.isSyncingFilter = false
            self.recomputeDisplayedItems()
        }
    }
    
    var showingTrash = false {
        didSet {
            guard !self.isSyncingFilter, oldValue != self.showingTrash else { return }
            if self.showingTrash && self.sidebarFilter != .trash {
                self.sidebarFilter = .trash
            } else if !self.showingTrash && self.sidebarFilter == .trash {
                self.sidebarFilter = .all
            }
        }
    }
    
    private var appliedSearchText = ""
    @ObservationIgnored private var parsedAppliedSearchTerms: [String] = []
    @ObservationIgnored private var activeSearchTask: Task<Bool, Never>?
    @ObservationIgnored private var searchGeneration: UInt64 = 0
    
    var hasActiveSearchTask: Bool {
        self.activeSearchTask != nil
    }
    
    var searchText: String {
        get { self.appliedSearchText }
        set {
            self.cancelPendingSearch()
            if newValue != self.appliedSearchText {
                self.appliedSearchText = newValue
                self.parsedAppliedSearchTerms = StarMapSearchEngine.parseTerms(newValue)
                self.runSynchronousFTSSearch(for: newValue)
            }
        }
    }
    
    // Legacy properties retained for source compatibility
    struct OrganizeLogEntry: Identifiable, Sendable, Equatable {
        enum Kind: Sendable, Equatable { case deleted, merged, renamed, groupSummary }
        let id = UUID()
        let kind: Kind
        let title: String
        let detail: String?
    }
    var pendingCompactionPlan: CompactionPlan?
    var isBuildingCompactionPlan: Bool = false
    var compactionProgressText: String = ""
    var lastCompactionUndo: CompactionUndoSnapshot?
    var lastCompactionBanner: String?
    var autoTriggerCompactionToken: Int = 0
    
    private var liveDocsByID: [String: Document] = [:]
    var retainedLiveDocumentCount: Int { self.liveDocsByID.count }
    private var projectionsByCanonicalID: [String: DocumentMetadataProjection] = [:]
    private var projectionsByRecordID: [String: DocumentMetadataProjection] = [:]
    private var allItemsByID: [String: ManagedDocumentItem] = [:]
    private var usesStrictExplicitGroupFilter = false
    @ObservationIgnored private var initializedClusterIDs: Set<String> = []
    @ObservationIgnored private var displayRevision = 0
    
    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()
    
    private static let timelineHourMinuteFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    
    private static let timelineMonthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()
    
    private static let timelineYearMonthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d"
        return f
    }()
    
    static func timelineMilestoneText(for date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) {
            return "今天 \(Self.timelineHourMinuteFormatter.string(from: date))"
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
           cal.isDate(date, inSameDayAs: yesterday)
        {
            return "昨天 \(Self.timelineHourMinuteFormatter.string(from: date))"
        }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            return Self.timelineMonthDayFormatter.string(from: date)
        }
        return Self.timelineYearMonthDayFormatter.string(from: date)
    }
    
    func registerClustersForDefaultCollapse(_ ids: [String]) {
        for cid in ids where self.initializedClusterIDs.insert(cid).inserted {
            if self.defaultCollapseAll {
                self.collapsedClusterIDs.insert(cid)
            }
        }
    }
    
    func setClusterExpanded(_ cid: String, expanded: Bool) {
        self.initializedClusterIDs.insert(cid)
        if expanded {
            self.collapsedClusterIDs.remove(cid)
        } else {
            self.collapsedClusterIDs.insert(cid)
        }
    }
    
    func expandAllClusters(_ ids: [String]) {
        for cid in ids {
            self.initializedClusterIDs.insert(cid)
            self.collapsedClusterIDs.remove(cid)
        }
    }
    
    func collapseAllClusters(_ ids: [String]) {
        for cid in ids {
            self.initializedClusterIDs.insert(cid)
            self.collapsedClusterIDs.insert(cid)
        }
    }
    
    /// Sets a crisp post-organize expansion state: expands all clusters when every group fits
    /// cleanly into a single vertical column (`<= 24` docs total and `<= 8` per group), or
    /// presents a clean collapsed cluster overview when the corpus is larger.
    func applyCleanPostOrganizeClusterState() {
        var countsByCluster: [String: Int] = [:]
        for item in self.displayedItems {
            let cid = item.groupName.isEmpty ? "__ungrouped__" : "group:\(item.groupName)"
            countsByCluster[cid, default: 0] += 1
        }
        let clusterIDs = Array(countsByCluster.keys)
        guard !clusterIDs.isEmpty else { return }
        
        let maxClusterSize = countsByCluster.values.max() ?? 0
        if self.displayedItems.count <= 24 && maxClusterSize <= 8 {
            self.expandAllClusters(clusterIDs)
        } else {
            self.collapseAllClusters(clusterIDs)
        }
    }
    
    func liveDocument(for id: String) -> Document? {
        self.liveDocsByID[id]
    }
    
    func item(forID id: String) -> ManagedDocumentItem? {
        self.allItemsByID[id]
    }
    
    func selectDocument(id: String?) {
        if self.selectedID != id {
            self.selectedID = id
        } else {
            self.loadSelectedDocumentBodyIfNeeded()
        }
    }
    
    func selectStatusFacet(_ facet: DocumentStatusFacet) {
        self.usesStrictExplicitGroupFilter = false
        self.statusFacet = facet
    }
    
    func selectTopicFacet(_ topic: String?) {
        self.usesStrictExplicitGroupFilter = false
        self.selectedTopicFacet = topic
    }
    
    func resetFacets() {
        self.usesStrictExplicitGroupFilter = false
        self.originFacet = .all
        self.selectedTopicFacet = nil
        if !self.appliedSearchText.isEmpty {
            self.searchText = ""
        }
    }
    
    func selectSidebarLocation(_ location: DocumentSidebarLocation) {
        self.usesStrictExplicitGroupFilter = false
        self.isSyncingFilter = true
        switch location {
            case .all:
                self.statusFacet = .active
                self.originFacet = .all
                self.selectedTopicFacet = nil
                self.sidebarFilter = .all
                self.showingTrash = false
            case .openNow:
                self.statusFacet = .openNow
                self.originFacet = .all
                self.selectedTopicFacet = nil
                self.sidebarFilter = .openNow
                self.showingTrash = false
            case .pinned:
                self.statusFacet = .pinned
                self.originFacet = .all
                self.selectedTopicFacet = nil
                self.sidebarFilter = .all
                self.showingTrash = false
            case .diskFiles:
                self.statusFacet = .active
                self.originFacet = .diskFiles
                self.selectedTopicFacet = nil
                self.sidebarFilter = .all
                self.showingTrash = false
            case .scratchpads:
                self.statusFacet = .active
                self.originFacet = .scratchpads
                self.selectedTopicFacet = nil
                self.sidebarFilter = .all
                self.showingTrash = false
            case .archived:
                self.statusFacet = .archived
                self.originFacet = .all
                self.selectedTopicFacet = nil
                self.sidebarFilter = .archived
                self.showingTrash = false
            case .trash:
                self.statusFacet = .trash
                self.originFacet = .all
                self.selectedTopicFacet = nil
                self.sidebarFilter = .trash
                self.showingTrash = true
            case .topicFolder(let topic):
                self.statusFacet = .active
                self.originFacet = .all
                self.selectedTopicFacet = topic
                self.sidebarFilter = (topic == Self.unclusteredTopicKey) ? .ungrouped : .group(topic)
                self.showingTrash = false
        }
        self.isSyncingFilter = false
        self.recomputeDisplayedItems()
    }
    
    private func syncLegacySidebarFilterFromFacets() {
        guard !self.isSyncingFilter else { return }
        self.isSyncingFilter = true
        defer { self.isSyncingFilter = false }
        switch self.statusFacet {
            case .trash:
                self.sidebarFilter = .trash
                self.showingTrash = true
            case .archived:
                self.sidebarFilter = .archived
                self.showingTrash = false
            case .openNow:
                self.sidebarFilter = .openNow
                self.showingTrash = false
            case .active, .pinned:
                self.showingTrash = false
                if let topic = self.selectedTopicFacet {
                    self.sidebarFilter = (topic == Self.unclusteredTopicKey) ? .ungrouped : .group(topic)
                } else {
                    self.sidebarFilter = .all
                }
        }
    }
    
    
    // MARK: Fast Covering-Index Refresh (Zero 700-Doc Content Copies, Zero O(N^2) Relation Scan)
    
    func refresh() {
        let now = Date()
        let db = CotLocalDatabase.shared
        let allProjections = db.fetchAllDocumentProjections()
        let knownGroups = db.documentGroups
        
        var activeProjByKey: [String: DocumentMetadataProjection] = [:]
        var archivedProjs: [DocumentMetadataProjection] = []
        var trashedProjs: [DocumentMetadataProjection] = []
        var trashedKeys = Set<String>()
        var projByRecordID: [String: DocumentMetadataProjection] = [:]
        var projByCanonID: [String: DocumentMetadataProjection] = [:]
        
        for proj in allProjections {
            projByRecordID[proj.id] = proj
            let key = Self.canonicalKey(filePath: proj.filePath, rawID: proj.id)
            if proj.isTrashed {
                trashedKeys.insert(key)
                trashedProjs.append(proj)
            } else if proj.isArchived {
                projByCanonID[key] = proj
                archivedProjs.append(proj)
            } else if activeProjByKey[key] == nil {
                activeProjByKey[key] = proj
                projByCanonID[key] = proj
            }
        }
        
        var liveByKey: [String: Document] = [:]
        var activeItems: [ManagedDocumentItem] = []
        var usedKeys = Set<String>()
        var openTotal = 0
        var pinnedTotal = 0
        var ungroupedTotal = 0
        var countsByGroup: [String: Int] = [:]
        var lookupByID: [String: ManagedDocumentItem] = [:]
        
        for doc in Self.collectOpenDocuments() where !doc.databaseDocumentID.hasPrefix("weekly:") {
            guard let liveEntry = Self.makeLiveOpenEntry(
                doc: doc,
                now: now,
                knownGroups: knownGroups,
                trashedKeys: trashedKeys,
                activeProjByKey: activeProjByKey,
                projByCanonID: projByCanonID
            ) else { continue }
            liveByKey[liveEntry.key] = doc
            if liveEntry.isArchivedClean { continue }
            guard usedKeys.insert(liveEntry.key).inserted else { continue }
            
            openTotal += 1
            if liveEntry.projection.groupName.isEmpty {
                ungroupedTotal += 1
            } else {
                countsByGroup[liveEntry.projection.groupName, default: 0] += 1
            }
            if liveEntry.projection.isPinned { pinnedTotal += 1 }
            projByRecordID[liveEntry.projection.id] = liveEntry.projection
            projByCanonID[liveEntry.key] = liveEntry.projection
            activeItems.append(liveEntry.item)
            lookupByID[liveEntry.key] = liveEntry.item
        }
        
        for proj in allProjections where !proj.isTrashed && !proj.isArchived {
            let key = Self.canonicalKey(filePath: proj.filePath, rawID: proj.id)
            guard usedKeys.insert(key).inserted else { continue }
            if proj.groupName.isEmpty { ungroupedTotal += 1 } else { countsByGroup[proj.groupName, default: 0] += 1 }
            if proj.isPinned { pinnedTotal += 1 }
            let item = Self.makeManagedItem(key: key, projection: proj, isOpenNow: false, isDirty: false, now: now)
            activeItems.append(item)
            lookupByID[key] = item
        }
        
        let mappedArchived: [ManagedDocumentItem] = archivedProjs
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { proj in
                let key = Self.canonicalKey(filePath: proj.filePath, rawID: proj.id)
                let item = Self.makeManagedItem(key: key, projection: proj, isOpenNow: liveByKey[key] != nil, isDirty: false, now: now)
                lookupByID[key] = item
                return item
            }
        
        let mappedTrash: [ManagedDocumentItem] = trashedProjs
            .sorted { ($0.deletedAt ?? $0.updatedAt) > ($1.deletedAt ?? $1.updatedAt) }
            .map { proj in
                let key = Self.canonicalKey(filePath: proj.filePath, rawID: proj.id)
                let item = Self.makeManagedItem(key: key, projection: proj, isOpenNow: false, isDirty: false, now: now)
                lookupByID[key] = item
                return item
            }
        
        var disambiguatedActive = activeItems
        var disambiguatedArchived = mappedArchived
        Self.assignSiblingDisambiguationTags(
            activeItems: &disambiguatedActive,
            archivedItems: &disambiguatedArchived,
            now: now
        )
        for item in disambiguatedActive {
            lookupByID[item.id] = item
        }
        for item in disambiguatedArchived {
            lookupByID[item.id] = item
        }
        self.updateSidebarLocationCounts(from: disambiguatedActive)
        
        self.liveDocsByID = liveByKey
        self.projectionsByRecordID = projByRecordID
        self.projectionsByCanonicalID = projByCanonID
        self.allItemsByID = lookupByID
        self.items = disambiguatedActive
        self.canonicalItems = disambiguatedActive.filter(\.isCanonical).sorted { $0.updatedAt > $1.updatedAt }
        self.inboxItems = disambiguatedActive.filter { !$0.isCanonical }.sorted { $0.updatedAt > $1.updatedAt }
        self.archivedItems = disambiguatedArchived
        self.trashedItems = mappedTrash
        self.openCount = openTotal
        self.pinnedCount = pinnedTotal
        self.ungroupedCount = ungroupedTotal
        self.groupCounts = countsByGroup
        self.latestUndoBatch = db.latestRevisionBatchSummary()
        self.pendingTriageCandidateCount = Self.estimateTriageCandidateCount(in: activeItems)
        
        if !self.appliedSearchText.isEmpty {
            self.runSynchronousFTSSearch(for: self.appliedSearchText)
        } else {
            self.ftsHitsByID = [:]
            self.recomputeDisplayedItems()
        }
        self.loadSelectedDocumentBodyIfNeeded()
    }
    
    
    private func updateSidebarLocationCounts(from activeItems: [ManagedDocumentItem]) {
        var folderCounts: [String: Int] = [:]
        var rootUnclustered = 0
        var diskTotal = 0
        var scratchTotal = 0
        for item in activeItems {
            if item.isDiskFile { diskTotal += 1 } else { scratchTotal += 1 }
            let topic = item.effectiveTopic
            if topic.isEmpty {
                rootUnclustered += 1
            } else {
                folderCounts[topic, default: 0] += 1
            }
        }
        self.sidebarTopicFolders = folderCounts
            .filter { $0.value > 0 }
            .map { TopicFacetOption(name: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name < rhs.name
            }
        self.sidebarUnclusteredCount = rootUnclustered
        self.diskFileCount = diskTotal
        self.scratchpadCount = scratchTotal
    }
    
    
    private static func makeLiveOpenEntry(
        doc: Document,
        now: Date,
        knownGroups: [String],
        trashedKeys: Set<String>,
        activeProjByKey: [String: DocumentMetadataProjection],
        projByCanonID: [String: DocumentMetadataProjection]
    ) -> (key: String, projection: DocumentMetadataProjection, item: ManagedDocumentItem, isArchivedClean: Bool)? {
        let filePath = doc.fileURL?.standardizedFileURL.path(percentEncoded: false)
        let dirty = doc.hasUncommittedChanges || doc.isDocumentEdited
        let liveString = doc.textStorage.string
        if filePath == nil, !doc.isExplicitlyNamed, liveString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !dirty {
            return nil
        }
        let key = Self.canonicalKey(filePath: filePath, rawID: doc.databaseDocumentID)
        guard !trashedKeys.contains(key) else { return nil }
        let archivedClean = (projByCanonID[key]?.isArchived == true && !dirty)
        
        let dbProj = activeProjByKey[key]
        let modifiedDate = max(
            doc.lastManualSaveDate ?? .distantPast,
            doc.fileModificationDate ?? .distantPast,
            dbProj?.updatedAt ?? now
        )
        let fallbackID = filePath ?? (doc.databaseDocumentID.hasPrefix("doc:") ? doc.databaseDocumentID : "doc:\(doc.databaseDocumentID)")
        let groupName = dbProj?.groupName ?? ""
        let meta = IncrementalTopicClusterer.computeMeta(
            title: doc.displayName,
            filePath: filePath,
            syntax: doc.syntaxName,
            explicitGroup: groupName,
            content: liveString,
            knownClusters: knownGroups
        )
        let isPinned = dbProj?.isPinned ?? false
        let synthesizedProj = DocumentMetadataProjection(
            id: dbProj?.id ?? fallbackID,
            rawTitle: doc.displayName,
            displayTitle: meta.displayTitle,
            filePath: filePath,
            syntax: doc.syntaxName,
            charCount: meta.charCount,
            updatedAt: modifiedDate,
            deletedAt: nil,
            lifecycleStage: dbProj?.lifecycleStage ?? (isPinned ? .canonical : .inbox),
            isPinned: isPinned,
            topicCluster: meta.topicCluster,
            groupName: groupName,
            excerpt: meta.excerpt,
            digestSummary: dbProj?.digestSummary ?? "",
            compactedIntoID: dbProj?.compactedIntoID,
            derivedFromJSON: dbProj?.derivedFromJSON ?? "[]",
            diskMtime: dbProj?.diskMtime
        )
        let item = Self.makeManagedItem(
            key: key,
            projection: synthesizedProj,
            isOpenNow: true,
            isDirty: dirty,
            now: now
        )
        return (key, synthesizedProj, item, archivedClean)
    }
    
    
    private static func makeManagedItem(
        key: String,
        projection: DocumentMetadataProjection,
        isOpenNow: Bool,
        isDirty: Bool,
        now: Date
    ) -> ManagedDocumentItem {
        let hasPath = projection.isDiskFile
        return ManagedDocumentItem(
            id: key,
            dbRecordID: projection.id,
            title: projection.rawTitle,
            effectiveTitle: projection.effectiveTitle,
            promotedFromPlaceholderTitle: projection.promotedFromPlaceholderTitle,
            filePath: projection.filePath,
            fileExists: hasPath,
            isMissingOnDisk: false,
            syntax: projection.syntax,
            excerpt: projection.excerpt,
            updatedAt: projection.updatedAt,
            isOpenNow: isOpenNow,
            isDirty: isDirty,
            isPinned: projection.isPinned,
            characterCount: projection.charCount,
            compactCharCount: Self.compactChars(projection.charCount),
            relativeTimeText: Self.relativeTime(projection.updatedAt, now: now),
            groupName: projection.groupName,
            topicCluster: projection.topicCluster,
            isTrashed: projection.isTrashed,
            lifecycleStage: projection.lifecycleStage,
            digestSummary: projection.digestSummary,
            provenanceRefs: projection.provenanceRefs,
            compactedIntoID: projection.compactedIntoID
        )
    }
    
    
    private static func estimateTriageCandidateCount(in activeItems: [ManagedDocumentItem]) -> Int {
        var count = 0
        for item in activeItems where !item.isDiskFile {
            if item.promotedFromPlaceholderTitle != nil || item.characterCount <= 12 && !item.isPinned {
                count += 1
            } else if item.groupName.isEmpty && !item.topicCluster.isEmpty && item.topicCluster != "日常随记" {
                count += 1
            }
        }
        return count
    }
    
    
    func relatedNodes(for itemID: String, in pool: [ManagedDocumentItem]) -> [(item: ManagedDocumentItem, reason: String)] {
        let lookup = Dictionary(uniqueKeysWithValues: pool.map { ($0.id, $0) })
        var results: [(item: ManagedDocumentItem, reason: String)] = []
        var seen = Set<String>()
        for edge in self.relations {
            let neighborID: String
            if edge.sourceID == itemID {
                neighborID = edge.targetID
            } else if edge.targetID == itemID {
                neighborID = edge.sourceID
            } else {
                continue
            }
            guard seen.insert(neighborID).inserted, let target = lookup[neighborID] else { continue }
            results.append((target, edge.reason))
        }
        return results
    }
    
    
    func buildStarMapClusters(tokens: StudioColorTokens) -> [StarMapClusterNode] {
        let paletteHexes = ["#2563EB", "#7C3AED", "#0D9488", "#D97706", "#059669", "#4F46E5", "#E11D48"]
        let isSearching = !self.parsedAppliedSearchTerms.isEmpty
        let now = Date()
        
        if self.showingTrash || self.sidebarFilter == .trash {
            let leaves = self.displayedItems.prefix(40).map { item in
                let eval = self.searchMatchesByID[item.id]
                let badge = eval.map { "命中 \($0.totalHits) 处" }
                return StarMapLeafNode(
                    id: item.id,
                    clusterID: "trash",
                    title: item.title,
                    metaLine: "\(item.compactCharCount) · \(item.relativeTimeText)",
                    statusBadge: badge,
                    dotColor: Color.red.opacity(0.82),
                    weight: 0.65,
                    isHighlighted: eval != nil
                )
            }
            guard !leaves.isEmpty else { return [] }
            self.registerClustersForDefaultCollapse(["trash"])
            let latestTrashDate = self.displayedItems.map(\.updatedAt).max() ?? now
            return [
                StarMapClusterNode(
                    id: "trash",
                    title: "废纸篓",
                    countText: "\(self.displayedItems.count)",
                    accent: Color.red.opacity(0.82),
                    isCollapsed: !isSearching && self.collapsedClusterIDs.contains("trash"),
                    leaves: leaves,
                    timelineLabel: Self.timelineMilestoneText(for: latestTrashDate, now: now),
                    sortTimestamp: latestTrashDate.timeIntervalSince1970
                ),
            ]
        }
        
        var groupedBuckets: [String: [ManagedDocumentItem]] = [:]
        var ungrouped: [ManagedDocumentItem] = []
        for item in self.displayedItems {
            if item.groupName.isEmpty {
                ungrouped.append(item)
            } else {
                groupedBuckets[item.groupName, default: []].append(item)
            }
        }
        
        var orderedGroups: [String] = []
        for g in CotLocalDatabase.shared.documentGroups where groupedBuckets[g] != nil {
            orderedGroups.append(g)
        }
        for leftover in groupedBuckets.keys.sorted() where !orderedGroups.contains(leftover) {
            orderedGroups.append(leftover)
        }
        
        func makeLeaves(from items: [ManagedDocumentItem], clusterID: String, color: Color) -> [StarMapLeafNode] {
            let orderedItems = isSearching
                ? items
                : items.sorted { $0.updatedAt > $1.updatedAt }
            return orderedItems.prefix(40).map { item in
                let hitEval = self.searchMatchesByID[item.id]
                let badge: String? = if let hitEval {
                    "命中 \(hitEval.totalHits) 处"
                } else if item.isDirty {
                    "未保存"
                } else if item.isOpenNow {
                    "打开中"
                } else {
                    nil
                }
                return StarMapLeafNode(
                    id: item.id,
                    clusterID: clusterID,
                    title: item.title,
                    metaLine: "\(item.compactCharCount) · \(item.relativeTimeText)",
                    statusBadge: badge,
                    dotColor: color,
                    weight: hitEval != nil ? 1.0 : (item.isOpenNow ? 0.88 : 0.64),
                    isHighlighted: hitEval != nil || item.isOpenNow
                )
            }
        }
        
        struct CandidateCluster {
            let id: String
            let title: String
            let accent: Color
            let bucket: [ManagedDocumentItem]
            let latestDate: Date
        }
        
        var candidates: [CandidateCluster] = []
        for (idx, groupName) in orderedGroups.enumerated() {
            let bucket = groupedBuckets[groupName] ?? []
            guard !bucket.isEmpty else { continue }
            let cid = "group:\(groupName)"
            let accent = Color(hexString: paletteHexes[idx % paletteHexes.count])
            let latest = bucket.map(\.updatedAt).max() ?? .distantPast
            candidates.append(CandidateCluster(id: cid, title: groupName, accent: accent, bucket: bucket, latestDate: latest))
        }
        if !ungrouped.isEmpty {
            let cid = "__ungrouped__"
            let latest = ungrouped.map(\.updatedAt).max() ?? .distantPast
            candidates.append(CandidateCluster(id: cid, title: "未分组", accent: tokens.accent, bucket: ungrouped, latestDate: latest))
        }
        
        // Sort clusters newest-active first along the top-to-bottom Timeline Spine
        candidates.sort { lhs, rhs in
            if lhs.latestDate != rhs.latestDate {
                return lhs.latestDate > rhs.latestDate
            }
            return lhs.id < rhs.id
        }
        
        self.registerClustersForDefaultCollapse(candidates.map(\.id))
        
        return candidates.map { cand in
            StarMapClusterNode(
                id: cand.id,
                title: cand.title,
                countText: "\(cand.bucket.count)",
                accent: cand.accent,
                isCollapsed: !isSearching && self.collapsedClusterIDs.contains(cand.id),
                leaves: makeLeaves(from: cand.bucket, clusterID: cand.id, color: cand.accent),
                timelineLabel: Self.timelineMilestoneText(for: cand.latestDate, now: now),
                sortTimestamp: cand.latestDate.timeIntervalSince1970
            )
        }
    }
    
    
    // MARK: SQLite FTS5 Search, Faceted Filtering & Lazy Single-Document Body Loading
    
    /// Cancels any in-flight scheduled search pass cooperatively so stale multi-keystroke searches never overwrite fresh results.
    func cancelPendingSearch() {
        self.searchGeneration &+= 1
        self.activeSearchTask?.cancel()
        self.activeSearchTask = nil
    }
    
    
    /// Releases strong live-document references, hydrated full-text bodies, revision snapshots, and pending search tasks on Center close.
    func teardownOnClose() {
        self.cancelPendingSearch()
        self.liveDocsByID.removeAll()
        self.activeResolvedBody = nil
        self.activeRevisions.removeAll()
        self.pendingTriagePlan = nil
        self.pendingCompactionPlan = nil
    }
    
    
    /// Schedules a cooperatively cancellable search pass (with optional debounce), superseding any prior pending search.
    @discardableResult
    func scheduleSearch(_ query: String, debounce: Duration = .zero) -> Task<Bool, Never> {
        self.activeSearchTask?.cancel()
        self.searchGeneration &+= 1
        let generation = self.searchGeneration
        let task = Task { @MainActor [weak self] () -> Bool in
            defer {
                if let self, self.searchGeneration == generation {
                    self.activeSearchTask = nil
                }
            }
            do {
                if debounce > .zero {
                    try await Task.sleep(for: debounce)
                }
                try Task.checkCancellation()
                guard let self, self.searchGeneration == generation else { return false }
                return await self.applySearch(query)
            } catch {
                return false
            }
        }
        self.activeSearchTask = task
        return task
    }
    
    
    func applySearch(_ query: String) async -> Bool {
        do {
            try Task.checkCancellation()
            if query == self.appliedSearchText { return true }
            let terms = StarMapSearchEngine.parseTerms(query)
            guard !terms.isEmpty else {
                try Task.checkCancellation()
                self.appliedSearchText = query
                self.parsedAppliedSearchTerms = []
                self.ftsHitsByID = [:]
                self.recomputeDisplayedItems()
                return true
            }
            let canonicalHits = self.computeCanonicalFTSSearchHits(for: query)
            try Task.checkCancellation()
            self.appliedSearchText = query
            self.parsedAppliedSearchTerms = terms
            self.ftsHitsByID = canonicalHits
            self.recomputeDisplayedItems()
            return true
        } catch {
            return false
        }
    }
    
    
    private func runSynchronousFTSSearch(for rawQuery: String) {
        let terms = self.parsedAppliedSearchTerms
        guard !terms.isEmpty else {
            self.ftsHitsByID = [:]
            self.recomputeDisplayedItems()
            return
        }
        self.ftsHitsByID = self.computeCanonicalFTSSearchHits(for: rawQuery)
        self.recomputeDisplayedItems()
    }
    
    
    private func computeCanonicalFTSSearchHits(for rawQuery: String) -> [String: DocumentFTSSearchHit] {
        let rawDBHits = CotLocalDatabase.shared.searchDocumentsFTS(query: rawQuery, limit: 800)
        var canonicalHits: [String: DocumentFTSSearchHit] = [:]
        canonicalHits.reserveCapacity(rawDBHits.count)
        for (docID, hit) in rawDBHits {
            let filePath = self.projectionsByRecordID[docID]?.filePath
            let canonical = Self.canonicalKey(filePath: filePath, rawID: docID)
            if let existing = canonicalHits[canonical] {
                if hit.score > existing.score { canonicalHits[canonical] = hit }
            } else {
                canonicalHits[canonical] = DocumentFTSSearchHit(
                    id: canonical,
                    score: hit.score,
                    totalHits: hit.totalHits,
                    snippet: hit.snippet
                )
            }
        }
        
        guard !self.liveDocsByID.isEmpty else { return canonicalHits }
        
        // Merge live unsaved dirty buffers through ConstellationStarMapModule.searchCorpus
        let liveCorpus = self.liveDocsByID.map { canonID, liveDoc in
            ConstellationStarMapModule.SearchableCorpusItem(
                id: canonID,
                title: liveDoc.displayName,
                category: self.allItemsByID[canonID]?.effectiveTopic ?? "",
                metadata: liveDoc.fileURL?.path(percentEncoded: false) ?? "",
                content: liveDoc.textStorage.string
            )
        }
        let liveSearch = ConstellationStarMapModule.searchCorpus(liveCorpus, query: rawQuery)
        for (canonID, eval) in liveSearch.evaluationsByID {
            let mergedScore = max(canonicalHits[canonID]?.score ?? 0, eval.score)
            canonicalHits[canonID] = DocumentFTSSearchHit(
                id: canonID,
                score: mergedScore,
                totalHits: max(1, eval.totalHits),
                snippet: eval.snippet ?? canonicalHits[canonID]?.snippet
            )
        }
        return canonicalHits
    }
    
    
    func resolvedSelectedItem() -> ManagedDocumentItem? {
        if let id = self.selectedID, let found = self.displayedItems.first(where: { $0.id == id }) {
            return found
        }
        return self.displayedItems.first
    }
    
    
    /// Lazily resolves ONLY the single selected document's body + disk `mtime` status + revision log.
    func loadSelectedDocumentBodyIfNeeded() {
        guard let active = self.resolvedSelectedItem() else {
            self.activeResolvedBody = nil
            self.activeRevisions = []
            return
        }
        let db = CotLocalDatabase.shared
        let liveText = self.liveDocsByID[active.id]?.textStorage.string
        if let proj = self.projectionsByCanonicalID[active.id] {
            let resolved = db.resolveDocumentBody(for: proj, liveOpenContent: liveText)
            self.activeResolvedBody = resolved
            self.activeRevisions = db.fetchRevisions(forDocID: proj.id)
        } else if let liveText {
            self.activeResolvedBody = ResolvedDocumentBody(
                docID: active.id,
                content: liveText,
                syncState: .liveOpenBuffer,
                updatedAt: active.updatedAt
            )
            self.activeRevisions = []
        } else {
            let fallback = db.fetchDocumentBodyOnly(id: active.dbRecordID ?? active.id, filePath: active.filePath) ?? ""
            self.activeResolvedBody = ResolvedDocumentBody(
                docID: active.id,
                content: fallback,
                syncState: active.isDiskFile ? .inSync : .scratchpad,
                updatedAt: active.updatedAt
            )
            self.activeRevisions = db.fetchRevisions(forDocID: active.dbRecordID ?? active.id)
        }
    }
    
    
    /// Jumps across active/archived facets to inspect a transcluded or provenance source document.
    @discardableResult
    func focusDocumentAcrossFacets(targetRawOrCanonicalID rawID: String) -> Bool {
        let clean = rawID.hasPrefix("doc:") ? String(rawID.dropFirst(4)) : rawID
        let candidates = Set([rawID, clean, "doc:\(clean)"])
        
        let allItems = self.items + self.archivedItems
        guard let hit = allItems.first(where: { item in
            candidates.contains(item.id) || (item.dbRecordID.map { candidates.contains($0) } ?? false)
        }) else {
            return false
        }
        
        self.originFacet = .all
        self.selectedTopicFacet = nil
        if !self.appliedSearchText.isEmpty {
            self.cancelPendingSearch()
            self.appliedSearchText = ""
            self.parsedAppliedSearchTerms = []
            self.ftsHitsByID = [:]
        }
        self.statusFacet = hit.isArchived ? .archived : .active
        self.recomputeDisplayedItems()
        self.selectDocument(id: hit.id)
        return true
    }
    
    
    // MARK: Instant Local Triage & Persistent SQLite Undo
    
    func buildInstantTriagePlan() -> TriagePlan {
        let db = CotLocalDatabase.shared
        let activeProjs = self.items.compactMap { self.projectionsByCanonicalID[$0.id] }
        return DocumentTriageEngine.buildInstantLocalPlan(
            projections: activeProjs,
            knownGroups: db.documentGroups,
            bodyLoader: { proj in
                let canon = Self.canonicalKey(filePath: proj.filePath, rawID: proj.id)
                if let live = self.liveDocsByID[canon] {
                    return live.textStorage.string
                }
                return db.fetchDocumentBodyOnly(id: proj.id, filePath: proj.filePath) ?? ""
            }
        )
    }
    
    
    func mergeAIPolishedProposals(_ polished: [(id: String, title: String?, digest: String?)]) {
        guard var plan = self.pendingTriagePlan else { return }
        let byID = Dictionary(uniqueKeysWithValues: polished.map { ($0.id, $0) })
        for idx in plan.proposals.indices {
            let prop = plan.proposals[idx]
            guard let update = byID[prop.id] else { continue }
            if let newTitle = update.title, !newTitle.isEmpty {
                plan.proposals[idx].proposedTitle = newTitle
            }
            if let newDigest = update.digest, !newDigest.isEmpty {
                plan.proposals[idx].digestSummary = newDigest
            }
            plan.proposals[idx].isAIPolished = true
        }
        self.pendingTriagePlan = plan
    }
    
    
    func applyPendingTriagePlan(
        closeTrashedUntitledTab: (String) -> Void
    ) -> DocumentTriageEngine.ApplyOutcome? {
        guard let plan = self.pendingTriagePlan else { return nil }
        let outcome = DocumentTriageEngine.applyPlan(
            plan,
            database: CotLocalDatabase.shared,
            projectionsByID: self.projectionsByRecordID,
            liveDocLookup: { self.liveDocsByID[$0] },
            closeTrashedUntitledTab: closeTrashedUntitledTab
        )
        self.pendingTriagePlan = nil
        if outcome != nil {
            self.isUndoBannerVisible = true
            self.refresh()
        }
        return outcome
    }
    
    
    @discardableResult
    func rollbackLatestBatch() -> Bool {
        guard let batch = self.latestUndoBatch else { return false }
        let ok = CotLocalDatabase.shared.rollbackRevisionBatch(batchID: batch.batchID) { entry in
            self.restoreLiveOpenDocumentIfUntitled(entry)
        }
        if ok {
            self.isUndoBannerVisible = false
            self.refresh()
        }
        return ok
    }
    
    
    func restoreSingleRevision(_ revision: DocumentRevisionRecord) {
        CotLocalDatabase.shared.restoreSingleRevisionRecord(revision) { entry in
            self.restoreLiveOpenDocumentIfUntitled(entry)
        }
        self.refresh()
    }
    
    
    private func restoreLiveOpenDocumentIfUntitled(_ entry: DocumentRevisionRecord) {
        let canon = Self.canonicalKey(filePath: entry.filePath, rawID: entry.docID)
        guard let liveDoc = self.liveDocsByID[canon], liveDoc.fileURL == nil else { return }
        if liveDoc.textStorage.string != entry.previousContent {
            liveDoc.textStorage.replaceCharacters(
                in: NSRange(location: 0, length: liveDoc.textStorage.length),
                with: entry.previousContent
            )
            liveDoc.updateChangeCount(.changeCleared)
        }
        if liveDoc.displayName != entry.previousTitle {
            liveDoc.displayName = entry.previousTitle
        }
    }
    
    
    /// Looks up provenance or transcluded source items referenced by `canonicalItem`.
    func provenanceSources(for canonicalItem: ManagedDocumentItem) -> [ManagedDocumentItem] {
        let canonicalID = canonicalItem.dbRecordID ?? canonicalItem.id
        let cleanID = canonicalID.hasPrefix("doc:") ? String(canonicalID.dropFirst(4)) : canonicalID
        let matchTargets = Set([canonicalID, cleanID, "doc:\(cleanID)"])
        let refSourceIDs = Set(canonicalItem.provenanceRefs.map(\.sourceID))
        
        let pool = self.items + self.archivedItems
        return pool.filter { cand in
            guard cand.id != canonicalItem.id else { return false }
            if let into = cand.compactedIntoID, matchTargets.contains(into) {
                return true
            }
            if let dbID = cand.dbRecordID, refSourceIDs.contains(dbID) {
                return true
            }
            return refSourceIDs.contains(cand.id)
        }
    }
    
    
    func canonicalTitle(forCompactedIntoID targetID: String?) -> String? {
        guard let targetID, !targetID.isEmpty else { return nil }
        let clean = targetID.hasPrefix("doc:") ? String(targetID.dropFirst(4)) : targetID
        let targets = Set([targetID, clean, "doc:\(clean)"])
        return self.items.first(where: { item in
            if let dbID = item.dbRecordID, targets.contains(dbID) { return true }
            return targets.contains(item.id)
        })?.effectiveTitle
    }
    
    
    private func recomputeDisplayedItems() {
        self.displayRevision &+= 1
        let now = Date()
        let isSearching = !self.parsedAppliedSearchTerms.isEmpty
        
        // 1. Base Status Pool (searching from active scopes also surfaces Cold Archive matches)
        let statusPool: [ManagedDocumentItem] = switch self.statusFacet {
            case .trash:
                self.trashedItems
            case .archived:
                self.archivedItems
            case .openNow:
                isSearching ? (self.items.filter(\.isOpenNow) + self.archivedItems) : self.items.filter(\.isOpenNow)
            case .pinned:
                isSearching ? (self.items.filter(\.isPinned) + self.archivedItems) : self.items.filter(\.isPinned)
            case .active:
                isSearching ? (self.items + self.archivedItems) : self.items
        }
        
        // 2. Origin Facet + Time Horizon Filter (before computing live Topic query-preview counts)
        let originFiltered = statusPool.filter { item in
            guard self.statusFacet == .trash || self.originFacet.matches(isDiskFile: item.isDiskFile) else {
                return false
            }
            if self.timeHorizon != .all, !self.timeHorizon.matches(item.updatedAt, now: now) {
                return false
            }
            if isSearching {
                return self.ftsHitsByID[item.id] != nil
            }
            return true
        }
        
        // 3. Recompute dynamic Topic Facet query-preview counts over `originFiltered`
        var topicCounts: [String: Int] = [:]
        var unclustered = 0
        for item in originFiltered {
            let topic = item.effectiveTopic
            if topic.isEmpty {
                unclustered += 1
            } else {
                topicCounts[topic, default: 0] += 1
            }
        }
        self.unclusteredCount = unclustered
        self.topicFacetOptions = topicCounts
            .map { TopicFacetOption(name: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name < rhs.name
            }
        
        // 4. Apply Topic Facet (respecting explicit programmatic `sidebarFilter = .group / .ungrouped` exact `groupName` expectations)
        let strictExplicitGroup = self.usesStrictExplicitGroupFilter && ({
            switch self.sidebarFilter {
                case .group, .ungrouped: true
                default: false
            }
        }())
        let topicFiltered: [ManagedDocumentItem] = if let activeTopic = self.selectedTopicFacet, self.statusFacet != .trash {
            originFiltered.filter { item in
                if activeTopic == Self.unclusteredTopicKey {
                    return strictExplicitGroup ? item.groupName.isEmpty : item.effectiveTopic.isEmpty
                }
                return strictExplicitGroup ? (item.groupName == activeTopic) : (item.effectiveTopic == activeTopic)
            }
        } else {
            originFiltered
        }
        
        // 5. Rank & Sort
        var evalMap: [String: StarMapSearchEngine.MatchEvaluation] = [:]
        var hits: [StarMapSearchHit] = []
        if isSearching {
            for item in topicFiltered {
                guard let fts = self.ftsHitsByID[item.id] else { continue }
                evalMap[item.id] = StarMapSearchEngine.MatchEvaluation(
                    isMatch: true,
                    score: fts.score,
                    totalHits: fts.totalHits,
                    snippet: fts.snippet,
                    matchedTerms: []
                )
                hits.append(StarMapSearchHit(
                    id: item.id,
                    title: item.effectiveTitle,
                    categoryLabel: item.isArchived ? "归档" : (item.effectiveTopic.isEmpty ? "草稿" : item.effectiveTopic),
                    metaLabel: "\(item.compactCharCount) · \(item.relativeTimeText)",
                    totalHits: fts.totalHits,
                    score: fts.score,
                    snippet: fts.snippet
                ))
            }
        }
        
        let sortedVisible = topicFiltered.sorted { lhs, rhs in
            if isSearching {
                let sL = self.ftsHitsByID[lhs.id]?.score ?? 0
                let sR = self.ftsHitsByID[rhs.id]?.score ?? 0
                if sL != sR { return sL > sR }
            } else {
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned && !rhs.isPinned
                }
                if lhs.isOpenNow != rhs.isOpenNow {
                    return lhs.isOpenNow && !rhs.isOpenNow
                }
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        
        self.searchMatchesByID = evalMap
        self.searchHits = hits.sorted { $0.score > $1.score }
        self.displayedItems = sortedVisible
        self.virtualizedRows = sortedVisible.map { item in
            Self.makeVirtualizedRow(for: item, searchHit: isSearching ? self.ftsHitsByID[item.id] : nil)
        }
        self.rebuildLegacyGroupSections(for: sortedVisible, isSearching: isSearching)
        
        if let topHitID = self.searchHits.first?.id, isSearching {
            if let current = self.selectedID, self.ftsHitsByID[current] != nil, sortedVisible.contains(where: { $0.id == current }) {
                return
            }
            self.selectedID = topHitID
            return
        }
        
        if let current = self.selectedID, sortedVisible.contains(where: { $0.id == current }) {
            return
        }
        self.selectedID = sortedVisible.first?.id
    }
    
    
    private static func makeVirtualizedRow(
        for item: ManagedDocumentItem,
        searchHit: DocumentFTSSearchHit?
    ) -> VirtualizedDocumentRowModel {
        let originBadge: String = {
            if item.isDiskFile {
                return item.abbreviatedParentPath
            }
            if let placeholder = item.promotedFromPlaceholderTitle {
                return placeholder
            }
            return ""
        }()
        
        let snippetText: String = if let hitSnippet = searchHit?.snippet, !hitSnippet.isEmpty {
            Self.stripRedundantLeadingTitle(from: hitSnippet, title: item.effectiveTitle)
        } else {
            item.focusSnippet
        }
        
        let countOrHits: String = if let searchHit {
            "\(searchHit.totalHits) 处"
        } else {
            item.compactCharCount
        }
        
        return VirtualizedDocumentRowModel(
            id: item.id,
            primaryTitle: item.effectiveTitle,
            disambiguationTag: item.disambiguationTag,
            originBadge: originBadge,
            secondaryLine: snippetText,
            topicTag: item.isArchived ? "归档" : item.effectiveTopic,
            timeText: item.relativeTimeText,
            sizeOrHitText: countOrHits,
            isSearchHitCount: searchHit != nil,
            isDiskFile: item.isDiskFile,
            isPinned: item.isPinned,
            isArchived: item.isArchived,
            isTrashed: item.isTrashed,
            isOpenNow: item.isOpenNow,
            isDirty: item.isDirty,
            isMissingOnDisk: item.isMissingOnDisk
        )
    }
    
    
    private func rebuildLegacyGroupSections(for visible: [ManagedDocumentItem], isSearching: Bool) {
        var groupedBuckets: [String: [ManagedDocumentItem]] = [:]
        var ungrouped: [ManagedDocumentItem] = []
        for item in visible {
            if item.groupName.isEmpty {
                ungrouped.append(item)
            } else {
                groupedBuckets[item.groupName, default: []].append(item)
            }
        }
        var sections: [DocumentGroupSection] = []
        for groupName in CotLocalDatabase.shared.documentGroups {
            let bucket = groupedBuckets.removeValue(forKey: groupName) ?? []
            if !isSearching || !bucket.isEmpty {
                sections.append(DocumentGroupSection(name: groupName, items: bucket, isUngrouped: false))
            }
        }
        for leftoverName in groupedBuckets.keys.sorted() {
            sections.append(DocumentGroupSection(name: leftoverName, items: groupedBuckets[leftoverName] ?? [], isUngrouped: false))
        }
        if !ungrouped.isEmpty || sections.isEmpty {
            sections.append(DocumentGroupSection(name: "未分组", items: ungrouped, isUngrouped: true))
        }
        self.groupSections = sections
        self.registerClustersForDefaultCollapse(sections.map(\.id))
    }
    
    
    nonisolated static func buildPreviewText(from content: String) -> String {
        if content.isEmpty {
            return ""
        }
        if content.count > 120_000 {
            return String(content.prefix(120_000)) + "\n\n..."
        }
        return content
    }
    
    
    nonisolated static func cleanExcerpt(from content: String, maxLength: Int = 96) -> String {
        guard maxLength > 0, !content.isEmpty else { return "" }
        
        var collected: [String] = []
        for rawLine in content.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { continue }
            
            let ruleChars = CharacterSet(charactersIn: "-*_=")
            if line.count >= 3 && line.unicodeScalars.allSatisfy({ ruleChars.contains($0) || $0 == " " }) {
                continue
            }
            
            while let first = line.first, first == "#" || first == ">" {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespaces)
            }
            
            for prefix in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "+ "] {
                if line.hasPrefix(prefix) {
                    line.removeFirst(prefix.count)
                    line = line.trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            
            if let dotIdx = line.firstIndex(where: { !$0.isNumber }),
               dotIdx > line.startIndex,
               line[dotIdx] == "." || line[dotIdx] == ")"
            {
                let after = line.index(after: dotIdx)
                if after < line.endIndex && line[after] == " " {
                    line = String(line[line.index(after: after)...]).trimmingCharacters(in: .whitespaces)
                }
            }
            
            let collapsed = line
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard !collapsed.isEmpty else { continue }
            
            collected.append(collapsed)
            if collected.count >= 2 || collected.joined(separator: " ").count >= maxLength {
                break
            }
        }
        
        let joined = collected.joined(separator: " ")
        guard joined.count > maxLength else { return joined }
        let cutoff = joined.index(joined.startIndex, offsetBy: max(1, maxLength - 1))
        return String(joined[..<cutoff]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
    
    
    /// Extracts a clean body preview strictly from lines **after** any promoted title heading/sentence,
    /// eliminating duplicated title-as-excerpt rows.
    nonisolated static func bodyExcerptSkippingTitle(
        from content: String,
        skippedTitle: String,
        maxLength: Int = 112
    ) -> String {
        guard maxLength > 0, !content.isEmpty else { return "" }
        let normalizedSkip = Self.normalizeTitleComparisonKey(skippedTitle)
        var didCheckLeadLine = false
        var remainingLines: [String] = []
        
        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if !didCheckLeadLine {
                if trimmed.isEmpty || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    continue
                }
                let ruleChars = CharacterSet(charactersIn: "-*_=")
                if trimmed.count >= 3 && trimmed.unicodeScalars.allSatisfy({ ruleChars.contains($0) || $0 == " " }) {
                    continue
                }
                didCheckLeadLine = true
                let strippedLead = Self.stripRedundantLeadingTitle(from: trimmed, title: skippedTitle)
                let normalizedLine = Self.normalizeTitleComparisonKey(trimmed)
                if !normalizedSkip.isEmpty,
                   (normalizedLine == normalizedSkip || normalizedLine.hasPrefix(normalizedSkip))
                {
                    if !strippedLead.isEmpty {
                        remainingLines.append(strippedLead)
                    }
                    continue
                }
            }
            remainingLines.append(rawLine)
        }
        
        let rawExcerpt = Self.cleanExcerpt(from: remainingLines.joined(separator: "\n"), maxLength: maxLength)
        return Self.stripRedundantLeadingTitle(from: rawExcerpt, title: skippedTitle)
    }
    
    
    /// Removes any leading echo of `title` from an existing stored `excerpt` or `digestSummary`.
    nonisolated static func stripRedundantLeadingTitle(from snippet: String, title: String) -> String {
        var work = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !work.isEmpty else { return "" }
        while let first = work.first, first == "#" || first == ">" {
            work.removeFirst()
            work = work.trimmingCharacters(in: .whitespaces)
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanTitle.count >= 2 else { return work }
        
        let trimPunct = CharacterSet(charactersIn: " \t\n。，、；：:;,.!！？?—–-·|/\"'“”()（）[]【】")
        if work == cleanTitle {
            return ""
        }
        if work.hasPrefix(cleanTitle) {
            let tail = String(work.dropFirst(cleanTitle.count)).trimmingCharacters(in: trimPunct)
            if tail == "…" || tail == "..." {
                return ""
            }
            return tail
        }
        let normTitle = Self.normalizeTitleComparisonKey(cleanTitle)
        let normWork = Self.normalizeTitleComparisonKey(work)
        if !normTitle.isEmpty, normWork == normTitle {
            return ""
        }
        return work
    }
    
    
    private nonisolated static func normalizeTitleComparisonKey(_ text: String) -> String {
        let ignored = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "#>*`-—–_·:：;；,，.。!！?？/\\\"'“”()（）[]【】"))
        return text.unicodeScalars
            .filter { !ignored.contains($0) }
            .map(String.init)
            .joined()
            .lowercased()
    }
    
    
    private static let siblingSameDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    
    private static let siblingMonthDayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f
    }()
    
    /// Assigns compact disambiguating cues whenever 2+ documents share the exact same `effectiveTitle`
    /// so sibling drafts and provenance chips never look like indistinguishable clones.
    private static func assignSiblingDisambiguationTags(
        activeItems: inout [ManagedDocumentItem],
        archivedItems: inout [ManagedDocumentItem],
        now: Date
    ) {
        struct Ref {
            let isArchived: Bool
            let index: Int
            let updatedAt: Date
            let isDiskFile: Bool
            let parentFolder: String
            let isPinned: Bool
        }
        
        var groups: [String: [Ref]] = [:]
        for (idx, item) in activeItems.enumerated() {
            let key = item.effectiveTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            groups[key, default: []].append(Ref(
                isArchived: false,
                index: idx,
                updatedAt: item.updatedAt,
                isDiskFile: item.isDiskFile,
                parentFolder: item.parentFolderName,
                isPinned: item.isPinned
            ))
        }
        for (idx, item) in archivedItems.enumerated() {
            let key = item.effectiveTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            groups[key, default: []].append(Ref(
                isArchived: true,
                index: idx,
                updatedAt: item.updatedAt,
                isDiskFile: item.isDiskFile,
                parentFolder: item.parentFolderName,
                isPinned: item.isPinned
            ))
        }
        
        let cal = Calendar.current
        for (_, members) in groups where members.count > 1 {
            let sorted = members.sorted { $0.updatedAt > $1.updatedAt }
            var stampCounts: [String: Int] = [:]
            var baseStamps: [String] = []
            for m in sorted {
                let timeStamp = cal.isDate(m.updatedAt, inSameDayAs: now)
                    ? Self.siblingSameDayFormatter.string(from: m.updatedAt)
                    : Self.siblingMonthDayTimeFormatter.string(from: m.updatedAt)
                let base: String = if m.isDiskFile, !m.parentFolder.isEmpty {
                    m.parentFolder
                } else if m.isPinned && !m.isArchived {
                    "置顶 \(timeStamp)"
                } else if m.isArchived {
                    "归档 \(timeStamp)"
                } else {
                    timeStamp
                }
                baseStamps.append(base)
                stampCounts[base, default: 0] += 1
            }
            
            var seenPerStamp: [String: Int] = [:]
            for (rank, m) in sorted.enumerated() {
                let base = baseStamps[rank]
                let tag: String
                if (stampCounts[base] ?? 0) > 1 {
                    let seq = (seenPerStamp[base] ?? 0) + 1
                    seenPerStamp[base] = seq
                    tag = "\(base) #\(seq)"
                } else {
                    tag = base
                }
                if m.isArchived {
                    archivedItems[m.index].disambiguationTag = tag
                } else {
                    activeItems[m.index].disambiguationTag = tag
                }
            }
        }
    }
    
    
    nonisolated static func compactChars(_ count: Int) -> String {
        if count >= 10_000 { return String(format: "%.1f万字", Double(count) / 10_000.0) }
        if count >= 1_000 { return String(format: "%.1fK字", Double(count) / 1_000.0) }
        return "\(count)字"
    }
    
    
    static func relativeTime(_ date: Date, now: Date = Date()) -> String {
        let interval = max(0, now.timeIntervalSince(date))
        if interval < 60 { return "刚刚" }
        if interval < 3600 { return "\(Int(interval / 60))分前" }
        if interval < 86_400 { return "\(Int(interval / 3600))时前" }
        let days = Int(interval / 86_400)
        if days < 30 { return "\(days)天前" }
        return Self.shortDateFormatter.string(from: date)
    }
    
    
    private static func collectOpenDocuments() -> [Document] {
        var orderedOpenDocs: [Document] = []
        var seenPointers = Set<ObjectIdentifier>()
        
        for window in NSApp.orderedWindows {
            guard let docVC = (window.windowController as? DocumentWindowController)?.documentViewController else { continue }
            for pane in docVC.editorViewControllers {
                for tab in pane.tabs {
                    let doc = tab.document
                    if seenPointers.insert(ObjectIdentifier(doc)).inserted {
                        orderedOpenDocs.append(doc)
                    }
                }
            }
        }
        for case let doc as Document in NSDocumentController.shared.documents where seenPointers.insert(ObjectIdentifier(doc)).inserted {
            orderedOpenDocs.append(doc)
        }
        return orderedOpenDocs
    }
    
    
    nonisolated static func canonicalKey(filePath: String?, rawID: String) -> String {
        if let filePath, !filePath.isEmpty {
            return "file:\(URL(filePath: filePath).standardizedFileURL.path(percentEncoded: false))"
        }
        let clean = rawID.hasPrefix("doc:") ? String(rawID.dropFirst(4)) : rawID
        return "doc:\(clean)"
    }
}




// MARK: - Scheduled Nightly AI Document Organizer (凌晨 3 点自动重命名 · 星图整理 · 总结干了啥 · 预测要干啥)

@MainActor @Observable final class ScheduledAIDocumentOrganizer {
    
    enum ScheduleFrequency: String, CaseIterable, Identifiable, Sendable {
        case daily
        case weekdays
        case weekends
        
        var id: String { self.rawValue }
        
        var title: String {
            switch self {
                case .daily: AppLanguage.text("每天", en: "Daily")
                case .weekdays: AppLanguage.text("工作日", en: "Weekdays")
                case .weekends: AppLanguage.text("周末", en: "Weekends")
            }
        }
        
        func matches(_ date: Date, calendar: Calendar = .current) -> Bool {
            let weekday = calendar.component(.weekday, from: date) // 1 = Sun ... 7 = Sat
            switch self {
                case .daily: return true
                case .weekdays: return (2...6).contains(weekday)
                case .weekends: return weekday == 1 || weekday == 7
            }
        }
    }
    
    struct OrganizeReport: Sendable, Equatable {
        let renamedCount: Int
        let regroupedCount: Int
        let groupCount: Int
        let relationCount: Int
        let doneTodayCount: Int
        let predictionCount: Int
        let usedAI: Bool
        let summaryText: String
    }
    
    static let shared = ScheduledAIDocumentOrganizer()
    static let didCompleteOrganizeNotification = Notification.Name("ScheduledAIDocumentOrganizerDidComplete")
    
    private let database: CotLocalDatabase
    private let analytics: AnalyticsManager
    private var schedulerTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    
    private var suppressAutoSlotStamp = false
    
    var isEnabled: Bool {
        didSet {
            guard oldValue != self.isEnabled else { return }
            self.database.set(self.isEnabled ? "1" : "0", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeEnabled)
            if self.isEnabled && !self.suppressAutoSlotStamp {
                self.markPassedSlotAsHandledIfNeeded(now: Date())
            }
        }
    }
    
    var frequency: ScheduleFrequency {
        didSet {
            guard oldValue != self.frequency else { return }
            self.database.set(self.frequency.rawValue, forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeFrequency)
            if self.isEnabled && !self.suppressAutoSlotStamp {
                self.markPassedSlotAsHandledIfNeeded(now: Date())
            }
        }
    }
    
    var renameUntitledEnabled: Bool {
        didSet {
            guard oldValue != self.renameUntitledEnabled else { return }
            self.database.set(self.renameUntitledEnabled ? "1" : "0", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeRenameUntitled)
        }
    }
    
    var organizeStarMapEnabled: Bool {
        didSet {
            guard oldValue != self.organizeStarMapEnabled else { return }
            self.database.set(self.organizeStarMapEnabled ? "1" : "0", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeStarMap)
        }
    }
    
    var refreshDashboardEnabled: Bool {
        didSet {
            guard oldValue != self.refreshDashboardEnabled else { return }
            self.database.set(self.refreshDashboardEnabled ? "1" : "0", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeRefreshDashboard)
        }
    }
    
    var catchUpOnWakeEnabled: Bool {
        didSet {
            guard oldValue != self.catchUpOnWakeEnabled else { return }
            self.database.set(self.catchUpOnWakeEnabled ? "1" : "0", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeCatchUpOnWake)
        }
    }
    
    var hasAnyStepEnabled: Bool {
        self.renameUntitledEnabled || self.organizeStarMapEnabled || self.refreshDashboardEnabled
    }
    
    func setEnabled(_ enabled: Bool, now: Date = Date()) {
        self.suppressAutoSlotStamp = true
        self.isEnabled = enabled
        self.suppressAutoSlotStamp = false
        if enabled {
            self.markPassedSlotAsHandledIfNeeded(now: now)
        }
    }
    
    private(set) var scheduledHour: Int
    private(set) var scheduledMinute: Int
    private(set) var lastCycleKey: String
    private(set) var lastSummary: String
    private(set) var isRunning: Bool = false
    
    private static var isRunningUnitTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return NSClassFromString("XCTestCase") != nil
            || env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
    }
    
    private static let summaryStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f
    }()
    
    init(database: CotLocalDatabase = .shared, analytics: AnalyticsManager = .shared) {
        self.database = database
        self.analytics = analytics
        
        let rawEnabled = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeEnabled)
        // Default OFF: silent 03:00 AM background mutation is disabled in favor of Incremental Clustering + Mixed-Initiative Triage.
        self.isEnabled = (rawEnabled == "1")
        
        let rawFreq = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeFrequency)
        self.frequency = ScheduleFrequency(rawValue: rawFreq) ?? .daily
        
        self.renameUntitledEnabled = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeRenameUntitled) != "0"
        self.organizeStarMapEnabled = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeStarMap) != "0"
        self.refreshDashboardEnabled = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeRefreshDashboard) != "0"
        self.catchUpOnWakeEnabled = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeCatchUpOnWake) != "0"
        
        let rawHour = Int(database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeHour))
        let rawMinute = Int(database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeMinute))
        self.scheduledHour = min(23, max(0, rawHour ?? 3))
        self.scheduledMinute = min(59, max(0, rawMinute ?? 0))
        self.lastCycleKey = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeLastCycleKey)
        self.lastSummary = database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeLastSummary)
        
        if rawEnabled.isEmpty {
            database.set("0", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeEnabled)
            database.set("\(self.scheduledHour)", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeHour)
            database.set("\(self.scheduledMinute)", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeMinute)
        }
    }
    
    func reloadFromDatabase() {
        self.suppressAutoSlotStamp = true
        defer { self.suppressAutoSlotStamp = false }
        
        let rawEnabled = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeEnabled)
        self.isEnabled = (rawEnabled == "1")
        let rawFreq = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeFrequency)
        self.frequency = ScheduleFrequency(rawValue: rawFreq) ?? .daily
        self.renameUntitledEnabled = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeRenameUntitled) != "0"
        self.organizeStarMapEnabled = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeStarMap) != "0"
        self.refreshDashboardEnabled = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeRefreshDashboard) != "0"
        self.catchUpOnWakeEnabled = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeCatchUpOnWake) != "0"
        let rawHour = Int(self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeHour))
        let rawMinute = Int(self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeMinute))
        self.scheduledHour = min(23, max(0, rawHour ?? 3))
        self.scheduledMinute = min(59, max(0, rawMinute ?? 0))
        self.lastCycleKey = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeLastCycleKey)
        self.lastSummary = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeLastSummary)
    }
    
    var formattedScheduledTime: String {
        String(format: "%02d:%02d", self.scheduledHour, self.scheduledMinute)
    }
    
    func nextScheduledLabel(now: Date = Date(), calendar: Calendar = .current) -> String {
        guard self.isEnabled, self.hasAnyStepEnabled else {
            return AppLanguage.text("已暂停", en: "Paused")
        }
        let timeText = self.formattedScheduledTime
        let chineseWeekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let englishWeekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        
        for dayOffset in 0...7 {
            guard let candidateDay = calendar.date(byAdding: .day, value: dayOffset, to: now),
                  self.frequency.matches(candidateDay, calendar: calendar),
                  let slot = calendar.date(
                      bySettingHour: self.scheduledHour,
                      minute: self.scheduledMinute,
                      second: 0,
                      of: candidateDay
                  )
            else { continue }
            
            let key = Self.cycleKey(for: slot, hour: self.scheduledHour, minute: self.scheduledMinute, calendar: calendar)
            if slot > now && key != self.lastCycleKey {
                if dayOffset == 0 {
                    return AppLanguage.text("下次 今日 \(timeText)", en: "Next Today \(timeText)")
                } else if dayOffset == 1 {
                    return AppLanguage.text("下次 明日 \(timeText)", en: "Next Tomorrow \(timeText)")
                } else {
                    let wdIdx = max(0, min(6, calendar.component(.weekday, from: slot) - 1))
                    return AppLanguage.text("下次 \(chineseWeekdays[wdIdx]) \(timeText)", en: "Next \(englishWeekdays[wdIdx]) \(timeText)")
                }
            }
        }
        return AppLanguage.text("下次 \(timeText)", en: "Next \(timeText)")
    }
    
    var scheduledDateBindingValue: Date {
        get {
            Calendar.current.date(bySettingHour: self.scheduledHour, minute: self.scheduledMinute, second: 0, of: Date()) ?? Date()
        }
        set {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            self.updateScheduledTime(hour: comps.hour ?? 3, minute: comps.minute ?? 0)
        }
    }
    
    func updateScheduledTime(hour: Int, minute: Int, now: Date = Date()) {
        let clampedH = min(23, max(0, hour))
        let clampedM = min(59, max(0, minute))
        guard clampedH != self.scheduledHour || clampedM != self.scheduledMinute else { return }
        self.scheduledHour = clampedH
        self.scheduledMinute = clampedM
        self.database.set("\(clampedH)", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeHour)
        self.database.set("\(clampedM)", forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeMinute)
        self.markPassedSlotAsHandledIfNeeded(now: now)
    }
    
    /// Marks an already-passed slot earlier today (>90s ago) as handled when the user edits schedule settings interactively,
    /// so the job runs at the next upcoming scheduled time instead of firing mid-configuration.
    private func markPassedSlotAsHandledIfNeeded(now: Date, calendar: Calendar = .current) {
        guard let todayTarget = calendar.date(bySettingHour: self.scheduledHour, minute: self.scheduledMinute, second: 0, of: now) else { return }
        if now.timeIntervalSince(todayTarget) > 90 {
            let key = Self.cycleKey(for: todayTarget, hour: self.scheduledHour, minute: self.scheduledMinute, calendar: calendar)
            self.lastCycleKey = key
            self.database.set(key, forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeLastCycleKey)
        }
    }
    
    static func cycleKey(for slotDate: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: slotDate)
        return String(format: "%04d-%02d-%02d@%02d:%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0, hour, minute)
    }
    
    /// Returns the cycle key if the scheduled time is currently due (or within a 12-hour sleep-wake catch-up window)
    /// and has not yet been executed for that cycle.
    func dueCycleKey(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard self.isEnabled, self.hasAnyStepEnabled else { return nil }
        guard let todayTarget = calendar.date(bySettingHour: self.scheduledHour, minute: self.scheduledMinute, second: 0, of: now) else {
            return nil
        }
        let latestTarget: Date
        if now >= todayTarget {
            latestTarget = todayTarget
        } else if let yesterdayTarget = calendar.date(byAdding: .day, value: -1, to: todayTarget) {
            latestTarget = yesterdayTarget
        } else {
            return nil
        }
        
        guard self.frequency.matches(latestTarget, calendar: calendar) else { return nil }
        
        let maxLag: TimeInterval = self.catchUpOnWakeEnabled ? (12 * 3600) : 120
        let lag = now.timeIntervalSince(latestTarget)
        guard lag >= 0, lag <= maxLag else { return nil }
        
        let key = Self.cycleKey(for: latestTarget, hour: self.scheduledHour, minute: self.scheduledMinute, calendar: calendar)
        guard key != self.lastCycleKey else { return nil }
        return key
    }
    
    func startScheduler() {
        guard !Self.isRunningUnitTests, self.schedulerTask == nil else { return }
        
        self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                await self?.evaluateScheduleAndRunIfNeeded()
            }
        }
        
        self.schedulerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                await self?.evaluateScheduleAndRunIfNeeded()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
    
    func stopScheduler() {
        self.schedulerTask?.cancel()
        self.schedulerTask = nil
        if let wakeObserver = self.wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }
    
    func evaluateScheduleAndRunIfNeeded(now: Date = Date()) async {
        guard !self.isRunning, let cycleKey = self.dueCycleKey(now: now) else { return }
        _ = await self.runOrganizePipeline(markCycleKey: cycleKey, referenceDate: now)
    }
    
    /// Executes all 4 stages:
    /// 1) Rename generic/draft titles, 2) Organize Star-Map groups & relation edges,
    /// 3) Synthesize "干了啥", 4) Predict "要干啥".
    @discardableResult
    func runOrganizePipeline(
        markCycleKey: String? = nil,
        referenceDate: Date = Date(),
        allowRemoteAI: Bool = true
    ) async -> OrganizeReport {
        if self.isRunning {
            return OrganizeReport(
                renamedCount: 0,
                regroupedCount: 0,
                groupCount: self.database.documentGroups.count,
                relationCount: 0,
                doneTodayCount: self.analytics.doneTodayPoints.count,
                predictionCount: self.analytics.actionPredictions.count,
                usedAI: false,
                summaryText: self.lastSummary
            )
        }
        
        self.isRunning = true
        defer { self.isRunning = false }
        
        struct CandidateDoc {
            let canonicalID: String
            let dbRecordID: String
            let title: String
            let filePath: String?
            let syntax: String
            let content: String
            let currentGroup: String
            let updatedAt: Date
            let liveDoc: Document?
        }
        
        var candidates: [CandidateDoc] = []
        var seenCanonical = Set<String>()
        let trashedKeys = Set(
            self.database.trashedDocuments.map {
                DocumentCenterState.canonicalKey(filePath: $0.filePath, rawID: $0.id)
            }
        )
        
        if self.database === CotLocalDatabase.shared {
            var dbLookup: [String: StoredDocumentRecord] = [:]
            for rec in self.database.documents {
                let k = DocumentCenterState.canonicalKey(filePath: rec.filePath, rawID: rec.id)
                if dbLookup[k] == nil { dbLookup[k] = rec }
            }
            for case let doc as Document in NSDocumentController.shared.documents where !doc.databaseDocumentID.hasPrefix("weekly:") {
                let filePath = doc.fileURL?.standardizedFileURL.path(percentEncoded: false)
                let content = doc.textStorage.string
                if filePath == nil, content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }
                let canonical = DocumentCenterState.canonicalKey(filePath: filePath, rawID: doc.databaseDocumentID)
                guard !trashedKeys.contains(canonical), seenCanonical.insert(canonical).inserted else { continue }
                let existing = dbLookup[canonical]
                // Never scramble canonical core docs or archived docs in background nightly jobs.
                if let existing, existing.lifecycleStage != .inbox { continue }
                let fallbackID = filePath ?? (doc.databaseDocumentID.hasPrefix("doc:") ? doc.databaseDocumentID : "doc:\(doc.databaseDocumentID)")
                candidates.append(CandidateDoc(
                    canonicalID: canonical,
                    dbRecordID: existing?.id ?? fallbackID,
                    title: doc.displayName,
                    filePath: filePath,
                    syntax: doc.syntaxName,
                    content: content,
                    currentGroup: existing?.groupName ?? "",
                    updatedAt: existing?.updatedAt ?? referenceDate,
                    liveDoc: doc
                ))
            }
        }
        
        for rec in self.database.documents where !rec.id.hasPrefix("weekly:") {
            // Never mutate user-curated canonical core documents behind the user's back at night.
            guard rec.lifecycleStage == .inbox else { continue }
            let canonical = DocumentCenterState.canonicalKey(filePath: rec.filePath, rawID: rec.id)
            guard !trashedKeys.contains(canonical), seenCanonical.insert(canonical).inserted else { continue }
            candidates.append(CandidateDoc(
                canonicalID: canonical,
                dbRecordID: rec.id,
                title: rec.title,
                filePath: rec.filePath,
                syntax: rec.syntax,
                content: rec.content,
                currentGroup: rec.groupName,
                updatedAt: rec.updatedAt,
                liveDoc: nil
            ))
        }
        
        // Stage 1 & 2: Data Funnel (Junk/Garbled Cleanup + Duplicate Merge) + Sharded Star-Map Organization
        var renamedCount = 0
        var regroupedCount = 0
        var deletedJunkCount = 0
        var mergedDupCount = 0
        var usedAI = false
        
        if !candidates.isEmpty && (self.renameUntitledEnabled || self.organizeStarMapEnabled) {
            let funnelInputs = candidates.map { item in
                OrganizeFunnelInput(
                    id: item.canonicalID,
                    dbRecordID: item.dbRecordID,
                    title: item.title,
                    filePath: item.filePath,
                    syntax: item.syntax,
                    currentGroup: item.currentGroup,
                    content: item.content,
                    updatedAt: item.updatedAt,
                    isOpenNow: item.liveDoc != nil,
                    isUntitled: DocumentCenterAgentOrganizer.isGenericUntitled(item.title, hasFilePath: item.filePath != nil)
                )
            }
            let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.canonicalID, $0) })
            let fullPlan = await DocumentOrganizeFunnel.runFullPipeline(
                items: funnelInputs,
                existingGroups: self.database.documentGroups,
                allowRemoteAI: allowRemoteAI,
                analyticsFeature: "scheduledNightlyOrganize"
            )
            usedAI = fullPlan.usedAI
            
            let allowRename = self.renameUntitledEnabled
            let allowRegroup = self.organizeStarMapEnabled
            let mergedByPrimaryID = Dictionary(uniqueKeysWithValues: fullPlan.funnel.mergeClusters.map { ($0.primary.id, $0) })
            
            self.database.withTransaction {
                // Strictly non-destructive metadata pass: never overwrite open/stored document bodies or move notes to Trash silently.
                for assignment in fullPlan.assignments {
                    guard let item = byID[assignment.id] else { continue }
                    let mergedCluster = mergedByPrimaryID[assignment.id]
                    let effectiveTitle = mergedCluster?.bestTitle ?? item.title
                    let effectiveGroup = mergedCluster?.bestGroup ?? item.currentGroup
                    let effectiveContent = item.content
                    
                    let targetGroup = assignment.group
                    let wantsRename: String? = {
                        guard allowRename,
                              let suggested = assignment.suggestedTitle,
                              !suggested.isEmpty,
                              suggested != effectiveTitle,
                              item.filePath == nil,
                              (fullPlan.usedAI || DocumentCenterAgentOrganizer.isWeakScratchTitle(effectiveTitle, hasFilePath: false))
                        else { return nil }
                        return suggested
                    }()
                    
                    let groupChanged = allowRegroup && (targetGroup != effectiveGroup)
                    guard groupChanged || wantsRename != nil else { continue }
                    
                    if let newTitle = wantsRename {
                        if let liveDoc = item.liveDoc {
                            _ = try? WorkspaceOrganizer.renameDocument(liveDoc, to: newTitle, reloadAfter: false)
                        } else if item.filePath == nil {
                            self.database.renameDocument(
                                oldID: item.dbRecordID,
                                oldFilePath: nil,
                                newID: item.dbRecordID,
                                newTitle: newTitle,
                                newFilePath: nil,
                                reloadAfter: false
                            )
                        }
                        renamedCount += 1
                    }
                    
                    if groupChanged {
                        self.database.assignDocumentGroup(
                            id: item.dbRecordID,
                            filePath: item.filePath,
                            groupName: targetGroup,
                            fallbackTitle: wantsRename ?? effectiveTitle,
                            fallbackSyntax: item.syntax,
                            fallbackContent: effectiveContent,
                            reloadAfter: false
                        )
                        regroupedCount += 1
                    }
                }
            }
            
            if renamedCount > 0 || regroupedCount > 0 || deletedJunkCount > 0 || mergedDupCount > 0 {
                self.database.reloadDocuments()
            }
        }
        
        // Refresh semantic relation graph cache for clean Star-Map connections
        let updatedDocs = self.database.documents.filter { !$0.id.hasPrefix("weekly:") }
        let relationCount: Int = if self.organizeStarMapEnabled {
            StarMapRelationEngine.buildRelations(
                for: updatedDocs.map { rec in
                    let folder = rec.filePath.map { URL(filePath: $0).deletingLastPathComponent().path(percentEncoded: false) }
                    return StarMapRelationEngine.CorpusDocument(
                        id: DocumentCenterState.canonicalKey(filePath: rec.filePath, rawID: rec.id),
                        title: rec.title,
                        group: rec.groupName,
                        folderPath: folder,
                        content: rec.content,
                        sortTimestamp: rec.updatedAt.timeIntervalSince1970
                    )
                }
            ).count
        } else {
            0
        }
        
        // Stage 3: Synthesize "干了啥" (Daily Digest + Lively Commentary) & Stage 4: Predict "要干啥"
        if self.refreshDashboardEnabled {
            if allowRemoteAI {
                await self.analytics.refreshDailyDigest(force: true)
                await self.analytics.refreshDoneTodayCommentary(force: true)
                await self.analytics.refreshActionPredictions(force: true)
            } else {
                self.analytics.loadDoneTodayCommentaryFromDatabase()
                self.analytics.loadActionPredictionsFromDatabase()
            }
        }
        
        let activeGroups = Set(updatedDocs.map(\.groupName).filter { !$0.isEmpty })
        let stamp = Self.summaryStampFormatter.string(from: referenceDate)
        var summaryParts: [String] = ["\(stamp) 已完成"]
        if renamedCount > 0 {
            summaryParts.append("重命名 \(renamedCount) 篇")
        }
        if self.organizeStarMapEnabled {
            summaryParts.append("星图 \(max(1, activeGroups.count)) 组")
        }
        if self.refreshDashboardEnabled {
            summaryParts.append("已更新看板")
        }
        let summary = summaryParts.joined(separator: " · ")
        
        if let cycleKey = markCycleKey {
            self.lastCycleKey = cycleKey
            self.database.set(cycleKey, forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeLastCycleKey)
        }
        self.lastSummary = summary
        self.database.set(summary, forKey: CotLocalDatabase.ConfigKey.aiScheduledOrganizeLastSummary)
        
        NotificationCenter.default.post(name: Self.didCompleteOrganizeNotification, object: self)
        
        return OrganizeReport(
            renamedCount: renamedCount,
            regroupedCount: regroupedCount,
            groupCount: activeGroups.count,
            relationCount: relationCount,
            doneTodayCount: self.analytics.doneTodayPoints.count,
            predictionCount: self.analytics.actionPredictions.count,
            usedAI: usedAI || self.analytics.doneTodayFromAI || self.analytics.actionPredictionsFromAI,
            summaryText: summary
        )
    }
}


// MARK: - Dedicated Scheduled Tasks Settings Pane (Less is More · Zero Clutter)

struct ScheduledAIOrganizeSettingsCard: View {
    
    var isEmbeddedInGroupCard: Bool = false
    
    @Environment(\.colorScheme) private var colorScheme
    @State private var organizer = ScheduledAIDocumentOrganizer.shared
    @State private var justCompleted = false
    
    private static let scheduleHours: [Int] = [0, 3, 6, 9, 12, 15, 18, 21, 23]
    
    private var isDark: Bool { self.colorScheme == .dark }
    
    private var cardSurface: Color {
        self.isDark ? Color.white.opacity(0.055) : Color.white
    }
    
    private var cardBorder: Color {
        self.isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.06)
    }
    
    private var dividerColor: Color {
        self.isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)
    }
    
    private var masterEnabledBinding: Binding<Bool> {
        Binding(
            get: { self.organizer.isEnabled },
            set: { enabled in
                self.organizer.isEnabled = enabled
                if enabled {
                    self.ensureDefaultStepsEnabled()
                }
            }
        )
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Row 1: Single effortless master switch
            HStack(spacing: 12) {
                Text(AppLanguage.text("自动整理文档", en: "Auto-Organize Documents"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                
                Spacer(minLength: 12)
                
                Toggle("", isOn: self.masterEnabledBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            
            if self.organizer.isEnabled {
                self.rowDivider
                
                // Row 2: Single quiet schedule time menu (no preset strip or multi-menu clutter)
                HStack(spacing: 12) {
                    Text(AppLanguage.text("整理时间", en: "Schedule"))
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.primary)
                    
                    Spacer(minLength: 12)
                    
                    Menu {
                        ForEach(Self.scheduleHours, id: \.self) { hour in
                            Button {
                                self.organizer.frequency = .daily
                                self.organizer.updateScheduledTime(hour: hour, minute: 0)
                            } label: {
                                Text(String(format: "%02d:00", hour))
                            }
                        }
                    } label: {
                        Text(AppLanguage.text(
                            "每日 \(self.organizer.formattedScheduledTime)",
                            en: "Daily \(self.organizer.formattedScheduledTime)"
                        ))
                        .font(.system(size: 12.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerStyle(.link)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
            }
            
            self.rowDivider
            
            // Row 3: Quiet last-run status + native Run Now button (zero decorative icons)
            HStack(spacing: 12) {
                Text(
                    self.organizer.lastSummary.isEmpty
                        ? AppLanguage.text("尚未整理", en: "Not run yet")
                        : self.organizer.lastSummary
                )
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                
                Spacer(minLength: 12)
                
                if self.organizer.isRunning {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(AppLanguage.text("整理中…", en: "Running…"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button(
                        self.justCompleted
                            ? AppLanguage.text("已完成", en: "Done")
                            : AppLanguage.text("立即整理", en: "Run Now")
                    ) {
                        self.ensureDefaultStepsEnabled()
                        Task {
                            _ = await self.organizer.runOrganizePipeline()
                            withAnimation(CotMotion.resolve(CotMotion.micro)) {
                                self.justCompleted = true
                            }
                            try? await Task.sleep(for: .seconds(2.0))
                            withAnimation(CotMotion.resolve(CotMotion.snappy)) {
                                self.justCompleted = false
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(self.cardSurface)
                .shadow(
                    color: self.isDark ? Color.clear : Color.black.opacity(0.025),
                    radius: 2,
                    y: 0.5
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(self.cardBorder, lineWidth: 0.5)
        )
        .animation(.easeInOut(duration: 0.18), value: self.organizer.isEnabled)
    }
    
    
    private var rowDivider: some View {
        Rectangle()
            .fill(self.dividerColor)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }
    
    
    private func ensureDefaultStepsEnabled() {
        if !self.organizer.hasAnyStepEnabled {
            self.organizer.renameUntitledEnabled = true
            self.organizer.organizeStarMapEnabled = true
            self.organizer.refreshDashboardEnabled = true
        }
        self.organizer.catchUpOnWakeEnabled = true
    }
}
