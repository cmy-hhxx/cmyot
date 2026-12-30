//
//  DocumentTriageModels.swift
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

// MARK: - Covering-Index Metadata Projection (Zero Full-Text Blob)

/// Slim metadata row read strictly from SQLite's covering index (`idx_documents_triage_covering`)
/// without touching `content` or `highlights_json` pages.
nonisolated struct DocumentMetadataProjection: Identifiable, Equatable, Sendable {
    
    var id: String
    var rawTitle: String
    var displayTitle: String
    var filePath: String?
    var syntax: String
    var charCount: Int
    var updatedAt: Date
    var deletedAt: Date?
    var lifecycleStage: DocumentLifecycleStage
    var isPinned: Bool
    var topicCluster: String
    var groupName: String
    var excerpt: String
    var digestSummary: String
    var compactedIntoID: String?
    var derivedFromJSON: String
    var diskMtime: TimeInterval?
    
    var isDiskFile: Bool {
        guard let path = self.filePath else { return false }
        return !path.isEmpty
    }
    
    var isTrashed: Bool {
        self.deletedAt != nil
    }
    
    var isArchived: Bool {
        self.deletedAt == nil && self.lifecycleStage == .archived
    }
    
    /// Unified topic facet prioritizing explicit user `group_name` and falling back to incremental `topic_cluster`.
    var effectiveTopic: String {
        let legacy = self.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacy.isEmpty, legacy != "未分组" {
            return legacy
        }
        let cluster = self.topicCluster.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cluster.isEmpty, cluster != "未分组" {
            return cluster
        }
        return ""
    }
    
    /// Semantic title maximizing Information Scent: promotes extracted H1/opening clause when a scratchpad
    /// still carries a whimsical/generic placeholder name (`"打盹的橘猫"`, `"未命名"`).
    var effectiveTitle: String {
        let cleanDisplay = self.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !self.isDiskFile, !cleanDisplay.isEmpty {
            return cleanDisplay
        }
        let cleanRaw = self.rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanRaw.isEmpty ? "未命名草稿" : cleanRaw
    }
    
    /// Secondary origin cue when a scratchpad's placeholder title was promoted behind a semantic heading.
    var promotedFromPlaceholderTitle: String? {
        guard !self.isDiskFile else { return nil }
        let raw = self.rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = self.effectiveTitle
        guard !raw.isEmpty, raw != effective else { return nil }
        return raw
    }
    
    var provenanceRefs: [DocumentProvenanceRef] {
        guard !self.derivedFromJSON.isEmpty,
              self.derivedFromJSON != "[]",
              let data = self.derivedFromJSON.data(using: .utf8),
              let refs = try? JSONDecoder().decode([DocumentProvenanceRef].self, from: data)
        else { return [] }
        return refs
    }
}


/// Precomputed incremental metadata derived synchronously on write (`< 0.2ms`).
nonisolated struct IncrementalDocumentMeta: Equatable, Sendable {
    let displayTitle: String
    let excerpt: String
    let charCount: Int
    let topicCluster: String
    let contentFingerprint: String
}


// MARK: - Browser View Modes & Source-List Sidebar Locations

nonisolated enum DocumentBrowserViewMode: String, CaseIterable, Identifiable, Sendable {
    case gallery = "gallery"
    case table = "table"
    case splitReader = "reader"
    
    var id: String { self.rawValue }
    
    var label: String {
        switch self {
            case .gallery: "画廊"
            case .table: "列表"
            case .splitReader: "分栏"
        }
    }
    
    var symbolName: String {
        switch self {
            case .gallery: "square.grid.2x2"
            case .table: "list.bullet"
            case .splitReader: "sidebar.right"
        }
    }
}


nonisolated enum DocumentSidebarLocation: Hashable, Sendable {
    case all
    case openNow
    case pinned
    case diskFiles
    case scratchpads
    case archived
    case trash
    case topicFolder(String)
    
    var title: String {
        switch self {
            case .all: "全部文档"
            case .openNow: "打开中"
            case .pinned: "置顶"
            case .diskFiles: "磁盘文件"
            case .scratchpads: "随手草稿"
            case .archived: "归档"
            case .trash: "废纸篓"
            case .topicFolder(let topic):
                topic == "__unclustered__" ? "未归簇" : topic
        }
    }
    
    func symbolName(isSelected: Bool) -> String {
        switch self {
            case .all:
                isSelected ? "doc.on.doc.fill" : "doc.on.doc"
            case .openNow:
                "macwindow"
            case .pinned:
                isSelected ? "pin.fill" : "pin"
            case .diskFiles:
                isSelected ? "doc.text.fill" : "doc.text"
            case .scratchpads:
                "note.text"
            case .archived:
                isSelected ? "archivebox.fill" : "archivebox"
            case .trash:
                isSelected ? "trash.fill" : "trash"
            case .topicFolder(let topic):
                if topic == "__unclustered__" {
                    isSelected ? "tray.fill" : "tray"
                } else {
                    isSelected ? "folder.fill" : "folder"
                }
        }
    }
}


// MARK: - Orthogonal Faceted Classification

nonisolated enum DocumentOriginFacet: String, CaseIterable, Identifiable, Sendable {
    case all = "全部来源"
    case diskFiles = "磁盘文件"
    case scratchpads = "随手草稿"
    
    var id: String { self.rawValue }
    
    var shortLabel: String {
        switch self {
            case .all: "全部"
            case .diskFiles: "磁盘文件"
            case .scratchpads: "随手草稿"
        }
    }
    
    func matches(isDiskFile: Bool) -> Bool {
        switch self {
            case .all: true
            case .diskFiles: isDiskFile
            case .scratchpads: !isDiskFile
        }
    }
}


nonisolated enum DocumentStatusFacet: String, CaseIterable, Identifiable, Sendable {
    case active = "活跃"
    case openNow = "打开中"
    case pinned = "置顶"
    case archived = "归档"
    case trash = "废纸篓"
    
    var id: String { self.rawValue }
}


nonisolated struct TopicFacetOption: Identifiable, Equatable, Sendable {
    let name: String
    let count: Int
    
    var id: String { self.name }
}


// MARK: - Disk Sync & FTS5 Search Results

nonisolated enum DocumentDiskSyncState: Equatable, Sendable {
    case scratchpad
    case liveOpenBuffer
    case inSync
    case reconciledExternalEdit
    case missingOnDisk
    
    var statusBadge: String? {
        switch self {
            case .scratchpad, .liveOpenBuffer, .inSync:
                nil
            case .reconciledExternalEdit:
                "已同步磁盘最新修改"
            case .missingOnDisk:
                "磁盘原文件已移除 · 本地快照"
        }
    }
}


nonisolated struct ResolvedDocumentBody: Equatable, Sendable {
    let docID: String
    let content: String
    let syncState: DocumentDiskSyncState
    let updatedAt: Date
}


nonisolated struct DocumentFTSSearchHit: Identifiable, Equatable, Sendable {
    let id: String
    let score: Int
    let totalHits: Int
    let snippet: String?
}


// MARK: - Persistent Revision History

nonisolated struct DocumentRevisionRecord: Identifiable, Equatable, Sendable {
    let revisionID: String
    let batchID: String
    let batchLabel: String
    let docID: String
    let filePath: String?
    let syntax: String
    let previousTitle: String
    let previousContent: String
    let previousTopic: String
    let previousStage: DocumentLifecycleStage
    let previousPinned: Bool
    let previousDigest: String
    let previousDerivedJSON: String
    let previousCompactedInto: String?
    let wasTrashed: Bool
    let wasCreatedNew: Bool
    let createdAt: Date
    
    var id: String { self.revisionID }
}


nonisolated struct DocumentRevisionBatchSummary: Identifiable, Equatable, Sendable {
    let batchID: String
    let label: String
    let entryCount: Int
    let createdAt: Date
    
    var id: String { self.batchID }
}


// MARK: - Mixed-Initiative Triage & Progressive Formalization Plan

nonisolated enum TriageProposalKind: String, CaseIterable, Sendable, Equatable {
    case formalizeTitle = "语义命名"
    case assignTopic = "主题归簇"
    case transcludeHub = "同主题汇编"
    case trashEmptyStub = "清理空白碎片"
}


nonisolated enum TopicRollupMode: String, CaseIterable, Identifiable, Sendable, Equatable {
    case transclusionHub = "嵌入引用汇编（保留原稿）"
    case mergedDocument = "合并正文（记录版本历史）"
    
    var id: String { self.rawValue }
}


nonisolated struct TriageSourceNoteRef: Identifiable, Equatable, Sendable {
    let id: String
    let dbRecordID: String
    let title: String
    let effectiveTitle: String
    let filePath: String?
    let charCount: Int
    let updatedAt: Date
    let excerpt: String
}


nonisolated struct TriageProposal: Identifiable, Equatable, Sendable {
    let id: String
    let kind: TriageProposalKind
    let targetID: String
    let targetDBRecordID: String
    let currentTitle: String
    var proposedTitle: String
    let currentTopic: String
    var proposedTopic: String
    let sources: [TriageSourceNoteRef]
    let beforeContent: String
    var transcludedContent: String
    var mergedContent: String
    var digestSummary: String
    var rollupMode: TopicRollupMode
    let reason: String
    let confidence: Double
    var isIncluded: Bool
    var isAIPolished: Bool = false
    
    var effectiveAfterContent: String {
        switch self.kind {
            case .transcludeHub:
                self.rollupMode == .transclusionHub ? self.transcludedContent : self.mergedContent
            case .formalizeTitle, .assignTopic, .trashEmptyStub:
                self.beforeContent
        }
    }
}


nonisolated struct TriagePlan: Equatable, Sendable {
    var proposals: [TriageProposal]
    let buildLatencyMs: Double
    var isAIPolishing: Bool = false
    
    var isEmpty: Bool {
        self.proposals.isEmpty
    }
    
    var includedCount: Int {
        self.proposals.filter(\.isIncluded).count
    }
    
    func proposals(of kind: TriageProposalKind) -> [TriageProposal] {
        self.proposals.filter { $0.kind == kind }
    }
}


// MARK: - Deterministic Line Diff Engine (Before vs. After Preview)

nonisolated struct LineDiffRow: Identifiable, Equatable, Sendable {
    enum ChangeKind: Sendable, Equatable {
        case unchanged
        case added
        case removed
    }
    
    let id: Int
    let kind: ChangeKind
    let lineNumberBefore: Int?
    let lineNumberAfter: Int?
    let text: String
}


nonisolated enum LineDiffEngine {
    
    /// Computes a fast, deterministic LCS line diff capped cleanly for interactive previewing.
    static func diff(before: String, after: String, maxLines: Int = 260) -> [LineDiffRow] {
        if before == after {
            let lines = Self.splitLines(after, limit: min(80, maxLines))
            return lines.enumerated().map { idx, line in
                LineDiffRow(id: idx, kind: .unchanged, lineNumberBefore: idx + 1, lineNumberAfter: idx + 1, text: line)
            }
        }
        
        let a = Self.splitLines(before, limit: maxLines)
        let b = Self.splitLines(after, limit: maxLines)
        
        if a.isEmpty {
            return b.enumerated().map { idx, line in
                LineDiffRow(id: idx, kind: .added, lineNumberBefore: nil, lineNumberAfter: idx + 1, text: line)
            }
        }
        if b.isEmpty {
            return a.enumerated().map { idx, line in
                LineDiffRow(id: idx, kind: .removed, lineNumberBefore: idx + 1, lineNumberAfter: nil, text: line)
            }
        }
        
        let n = a.count
        let m = b.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        
        var rows: [LineDiffRow] = []
        rows.reserveCapacity(n + m)
        var i = 0
        var j = 0
        var nextID = 0
        while i < n && j < m {
            if a[i] == b[j] {
                rows.append(LineDiffRow(id: nextID, kind: .unchanged, lineNumberBefore: i + 1, lineNumberAfter: j + 1, text: a[i]))
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                rows.append(LineDiffRow(id: nextID, kind: .removed, lineNumberBefore: i + 1, lineNumberAfter: nil, text: a[i]))
                i += 1
            } else {
                rows.append(LineDiffRow(id: nextID, kind: .added, lineNumberBefore: nil, lineNumberAfter: j + 1, text: b[j]))
                j += 1
            }
            nextID += 1
        }
        while i < n {
            rows.append(LineDiffRow(id: nextID, kind: .removed, lineNumberBefore: i + 1, lineNumberAfter: nil, text: a[i]))
            i += 1
            nextID += 1
        }
        while j < m {
            rows.append(LineDiffRow(id: nextID, kind: .added, lineNumberBefore: nil, lineNumberAfter: j + 1, text: b[j]))
            j += 1
            nextID += 1
        }
        return rows
    }
    
    
    private static func splitLines(_ text: String, limit: Int) -> [String] {
        guard !text.isEmpty else { return [] }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let all = normalized.components(separatedBy: "\n")
        if all.count <= limit {
            return all
        }
        return Array(all.prefix(limit)) + ["…（其余 \(all.count - limit) 行已省略）"]
    }
}
