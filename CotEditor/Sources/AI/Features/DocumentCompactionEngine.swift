//
//  DocumentCompactionEngine.swift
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
import Foundation

// MARK: - Compaction Value Types

nonisolated struct CompactionDoc: Identifiable, Equatable, Sendable {
    let id: String
    let dbRecordID: String
    let title: String
    let filePath: String?
    let syntax: String
    let content: String
    let updatedAt: Date
    let stage: DocumentLifecycleStage
    let digestSummary: String
    let existingProvenance: [DocumentProvenanceRef]
    let isOpenNow: Bool
    let isUntitled: Bool
}


nonisolated struct CompactionSourceRef: Identifiable, Equatable, Sendable {
    let id: String
    let dbRecordID: String
    let title: String
    let filePath: String?
    let charCount: Int
    let updatedAt: Date
    
    init(from doc: CompactionDoc) {
        self.id = doc.id
        self.dbRecordID = doc.dbRecordID
        self.title = doc.title
        self.filePath = doc.filePath
        self.charCount = doc.content.count
        self.updatedAt = doc.updatedAt
    }
}


nonisolated struct CompactionPlan: Equatable, Sendable {
    
    struct CanonicalUpdate: Identifiable, Equatable, Sendable {
        let id: String
        let targetID: String
        let targetDBRecordID: String
        let targetTitle: String
        let absorbedSources: [CompactionSourceRef]
        let synthesizedContent: String
        let digestSummary: String
        let reason: String
        var isIncluded: Bool = true
    }
    
    struct NewCanonical: Identifiable, Equatable, Sendable {
        let id: String
        let proposedTitle: String
        let promoteSourceID: String?
        let promoteDBRecordID: String?
        let absorbedSources: [CompactionSourceRef]
        let synthesizedContent: String
        let digestSummary: String
        let reason: String
        var isIncluded: Bool = true
    }
    
    struct DirectArchive: Identifiable, Equatable, Sendable {
        let id: String
        let source: CompactionSourceRef
        let reason: String
        var isIncluded: Bool = true
    }
    
    struct JunkTrash: Identifiable, Equatable, Sendable {
        let id: String
        let source: CompactionSourceRef
        let reason: String
        var isIncluded: Bool = true
    }
    
    let existingCanonicalCount: Int
    let initialInboxCount: Int
    let maxCanonicalBudget: Int
    let usedAI: Bool
    var canonicalUpdates: [CanonicalUpdate]
    var newCanonicals: [NewCanonical]
    var directArchives: [DirectArchive]
    var junkToTrash: [JunkTrash]
    
    var isNoOp: Bool {
        self.canonicalUpdates.isEmpty
            && self.newCanonicals.isEmpty
            && self.directArchives.isEmpty
            && self.junkToTrash.isEmpty
    }
    
    var includedActionCount: Int {
        self.canonicalUpdates.filter(\.isIncluded).count
            + self.newCanonicals.filter(\.isIncluded).count
            + self.directArchives.filter(\.isIncluded).count
            + self.junkToTrash.filter(\.isIncluded).count
    }
    
    var resultingCanonicalCount: Int {
        self.existingCanonicalCount + self.newCanonicals.filter(\.isIncluded).count
    }
    
    var resultingArchivedCount: Int {
        let fromUpdates = self.canonicalUpdates
            .filter(\.isIncluded)
            .reduce(0) { $0 + $1.absorbedSources.count }
        let fromCreates = self.newCanonicals
            .filter(\.isIncluded)
            .reduce(0) { sum, entry in
                let absorbed = entry.absorbedSources.filter { $0.id != entry.promoteSourceID }
                return sum + absorbed.count
            }
        let direct = self.directArchives.filter(\.isIncluded).count
        return fromUpdates + fromCreates + direct
    }
    
    var resultingTrashCount: Int {
        self.junkToTrash.filter(\.isIncluded).count
    }
}


nonisolated enum CompactionProgress: Equatable, Sendable {
    case analyzing(inboxCount: Int)
    case globalReducing(clusterCount: Int, budget: Int)
    case synthesizing(completed: Int, total: Int)
    
    var label: String {
        switch self {
            case .analyzing(let count):
                "分析 \(count) 篇待整理文档"
            case .globalReducing(let count, let budget):
                "全局收敛 \(count) 组至 ≤\(budget) 篇"
            case .synthesizing(let done, let total):
                "提炼重点 \(done)/\(total)"
        }
    }
}


nonisolated struct CompactionUndoEntry: Sendable, Equatable {
    let itemID: String
    let dbRecordID: String
    let filePath: String?
    let syntax: String
    let previousTitle: String
    let previousContent: String
    let previousGroup: String
    let previousStage: DocumentLifecycleStage
    let previousDigest: String
    let previousDerivedFromJSON: String
    let previousCompactedIntoID: String?
    let wasTrashed: Bool
    let wasCreatedNew: Bool
}


nonisolated struct CompactionUndoSnapshot: Sendable, Equatable {
    let entries: [CompactionUndoEntry]
    let summary: String
}


nonisolated struct CompactionApplyStats: Sendable, Equatable {
    let updatedCanonicalCount: Int
    let createdCanonicalCount: Int
    let archivedCount: Int
    let trashedCount: Int
    let totalCanonicalAfter: Int
    
    var summaryText: String {
        var parts: [String] = ["剩余 \(self.totalCanonicalAfter) 篇核心"]
        if self.archivedCount > 0 { parts.append("归档 \(self.archivedCount) 篇") }
        if self.trashedCount > 0 { parts.append("清理 \(self.trashedCount) 篇") }
        return parts.joined(separator: " · ")
    }
}


// MARK: - Internal Cluster & AI DTOs

nonisolated struct CompactionInboxCluster: Sendable {
    let id: String
    let primary: CompactionDoc
    let members: [CompactionDoc]
    let mergedRawContent: String
    let suggestedTitle: String
    let signature: OrganizeTopicSignature
    let terms: Set<String>
    let latestDate: Date
    let allSavedDiskFiles: Bool
}


nonisolated struct GlobalReduceResponseDTO: Decodable {
    struct Absorb: Decodable {
        let targetCanonicalId: String
        let sourceIds: [String]
        let reason: String?
    }
    struct Create: Decodable {
        let title: String
        let sourceIds: [String]
        let digest: String?
        let reason: String?
    }
    struct Archive: Decodable {
        let sourceId: String
        let reason: String?
    }
    struct Trash: Decodable {
        let sourceId: String
        let reason: String?
    }
    let absorbs: [Absorb]?
    let creates: [Create]?
    let archives: [Archive]?
    let trashes: [Trash]?
}


// MARK: - Pure Deterministic & AI Compaction Engine

nonisolated enum DocumentCompactionEngine {
    
    // MARK: Progressive Summarization Helper
    
    /// Extracts 2–3 crisp focus lines ("当前重点") directly from document structure without AI.
    static func extractDigestSummary(from content: String, maxLines: Int = 3, maxChars: Int = 165) -> String {
        let lines = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var picks: [String] = []
        var seen = Set<String>()
        var inCodeFence = false
        
        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence.toggle()
                continue
            }
            if inCodeFence || trimmed.isEmpty { continue }
            if trimmed.hasPrefix("|") { continue }
            if trimmed.allSatisfy({ "-*_= ".contains($0) }) { continue }
            
            var cleaned = Self.stripLeadingMarkdownChrome(trimmed)
            guard cleaned.count >= 4 else { continue }
            if cleaned.count > 56 {
                cleaned = String(cleaned.prefix(54)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            }
            let key = cleaned.lowercased()
            guard seen.insert(key).inserted else { continue }
            picks.append(cleaned)
            if picks.count >= maxLines { break }
        }
        
        let joined = picks.joined(separator: " · ")
        guard joined.count > maxChars else { return joined }
        return String(joined.prefix(maxChars - 1)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
    
    
    private static func stripLeadingMarkdownChrome(_ raw: String) -> String {
        var line = raw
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
        return line
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    
    // MARK: Plan-Before-Apply Entry Point (Read-Only)
    
    /// Computes an inspectable `CompactionPlan` without mutating SQLite or open documents.
    /// Strictly idempotent: when `inboxDocs` is empty, immediately returns a no-op plan with 0 AI calls.
    @MainActor
    static func buildPlan(
        canonicalDocs: [CompactionDoc],
        inboxDocs: [CompactionDoc],
        maxCanonicalBudget: Int = 6,
        allowRemoteAI: Bool = true,
        onProgress: (@MainActor (CompactionProgress) -> Void)? = nil
    ) async -> CompactionPlan {
        let budget = min(10, max(3, maxCanonicalBudget))
        guard !inboxDocs.isEmpty else {
            return CompactionPlan(
                existingCanonicalCount: canonicalDocs.count,
                initialInboxCount: 0,
                maxCanonicalBudget: budget,
                usedAI: false,
                canonicalUpdates: [],
                newCanonicals: [],
                directArchives: [],
                junkToTrash: []
            )
        }
        
        onProgress?(.analyzing(inboxCount: inboxDocs.count))
        let prepass = await Task.detached(priority: .userInitiated) {
            Self.runLocalPrepass(inboxDocs: inboxDocs)
        }.value
        
        guard !prepass.clusters.isEmpty else {
            return CompactionPlan(
                existingCanonicalCount: canonicalDocs.count,
                initialInboxCount: inboxDocs.count,
                maxCanonicalBudget: budget,
                usedAI: false,
                canonicalUpdates: [],
                newCanonicals: [],
                directArchives: [],
                junkToTrash: prepass.junk
            )
        }
        
        let useAI = allowRemoteAI && AIService.shared.isConfigured
        if !useAI {
            return Self.buildOfflineReducedPlan(
                canonicalDocs: canonicalDocs,
                clusters: prepass.clusters,
                junk: prepass.junk,
                initialInboxCount: inboxDocs.count,
                budget: budget
            )
        }
        
        onProgress?(.globalReducing(clusterCount: prepass.clusters.count, budget: budget))
        if let aiPlan = await Self.buildAIReducedPlan(
            canonicalDocs: canonicalDocs,
            clusters: prepass.clusters,
            junk: prepass.junk,
            initialInboxCount: inboxDocs.count,
            budget: budget,
            onProgress: onProgress
        ) {
            return aiPlan
        }
        
        return Self.buildOfflineReducedPlan(
            canonicalDocs: canonicalDocs,
            clusters: prepass.clusters,
            junk: prepass.junk,
            initialInboxCount: inboxDocs.count,
            budget: budget
        )
    }
    
    
    // MARK: Stage A — Deterministic Local Pre-Pass
    
    static func runLocalPrepass(inboxDocs: [CompactionDoc]) -> (
        clusters: [CompactionInboxCluster],
        junk: [CompactionPlan.JunkTrash]
    ) {
        let docByID = Dictionary(uniqueKeysWithValues: inboxDocs.map { ($0.id, $0) })
        let funnelInputs = inboxDocs.map { Self.toFunnelInput($0) }
        let localFunnel = DocumentOrganizeFunnel.runLocalFunnel(items: funnelInputs)
        
        var junkList: [CompactionPlan.JunkTrash] = []
        var rescuedDiskInputs: [OrganizeFunnelInput] = []
        for decision in localFunnel.junkToDelete {
            guard let doc = docByID[decision.item.id] else { continue }
            if doc.filePath != nil {
                rescuedDiskInputs.append(decision.item)
            } else {
                junkList.append(CompactionPlan.JunkTrash(
                    id: "trash:\(doc.id)",
                    source: CompactionSourceRef(from: doc),
                    reason: decision.displayReason
                ))
            }
        }
        
        let clusterByPrimaryID = Dictionary(uniqueKeysWithValues: localFunnel.mergeClusters.map { ($0.primary.id, $0) })
        let survivorList = localFunnel.survivors + rescuedDiskInputs
        var clusters: [CompactionInboxCluster] = []
        clusters.reserveCapacity(survivorList.count)
        
        for survivor in survivorList {
            guard let primaryDoc = docByID[survivor.id] else { continue }
            let memberDocs: [CompactionDoc] = if let merged = clusterByPrimaryID[survivor.id] {
                ([merged.primary] + merged.duplicates).compactMap { docByID[$0.id] }
            } else {
                [primaryDoc]
            }
            let effectiveMembers = memberDocs.isEmpty ? [primaryDoc] : memberDocs
            let title = Self.resolveClusterTitle(primary: primaryDoc, members: effectiveMembers, suggested: survivor.title)
            let sig = OrganizeTopicSignature.extract(
                title: title,
                content: survivor.content,
                isUntitled: DocumentCenterAgentOrganizer.isGenericUntitled(title, hasFilePath: primaryDoc.filePath != nil)
            )
            let terms = Set(
                StarMapRelationEngine.extractKeyTerms(title: primaryDoc.isUntitled ? "" : title, content: survivor.content)
                    .map { $0.lowercased() }
            )
            clusters.append(CompactionInboxCluster(
                id: "cluster:\(primaryDoc.id)",
                primary: primaryDoc,
                members: effectiveMembers,
                mergedRawContent: survivor.content,
                suggestedTitle: title,
                signature: sig,
                terms: terms,
                latestDate: effectiveMembers.map(\.updatedAt).max() ?? primaryDoc.updatedAt,
                allSavedDiskFiles: effectiveMembers.allSatisfy { $0.filePath != nil }
            ))
        }
        return (clusters, junkList)
    }
    
    
    // MARK: Stage B (Offline) — Controlled Vocabulary + Global Reduce
    
    static func buildOfflineReducedPlan(
        canonicalDocs: [CompactionDoc],
        clusters: [CompactionInboxCluster],
        junk: [CompactionPlan.JunkTrash],
        initialInboxCount: Int,
        budget: Int
    ) -> CompactionPlan {
        let canonicalFeatures = canonicalDocs.map { doc -> (doc: CompactionDoc, sig: OrganizeTopicSignature, terms: Set<String>) in
            let sig = OrganizeTopicSignature.extract(title: doc.title, content: doc.content, isUntitled: false)
            let terms = Set(StarMapRelationEngine.extractKeyTerms(title: doc.title, content: doc.content).map { $0.lowercased() })
            return (doc, sig, terms)
        }
        
        var absorbedByCanonicalID: [String: [CompactionInboxCluster]] = [:]
        var unmatched: [CompactionInboxCluster] = []
        
        for cluster in clusters {
            if let match = Self.bestMatchingCanonical(for: cluster, in: canonicalFeatures) {
                absorbedByCanonicalID[match.id, default: []].append(cluster)
            } else {
                unmatched.append(cluster)
            }
        }
        
        let updates = Self.buildCanonicalUpdates(
            canonicalDocs: canonicalDocs,
            absorbedByCanonicalID: absorbedByCanonicalID,
            reasonByCanonicalID: [:]
        )
        
        // Group remaining unmatched inbox clusters by project stem so related notes merge into 1 canonical doc.
        let workstreamBuckets = Self.groupUnmatchedByWorkstream(unmatched)
        let remainingSlots = max(0, budget - canonicalDocs.count)
        let rankedBuckets = workstreamBuckets.sorted { Self.bucketPriorityScore($0) > Self.bucketPriorityScore($1) }
        
        var newCanonicals: [CompactionPlan.NewCanonical] = []
        var directArchives: [CompactionPlan.DirectArchive] = []
        
        for (idx, bucket) in rankedBuckets.enumerated() {
            let allMembers = bucket.flatMap(\.members)
            let canPromote = idx < remainingSlots && Self.isWorthyOfCanonicalSlot(bucket)
            if canPromote {
                let entry = Self.makeNewCanonical(
                    from: bucket,
                    explicitTitle: nil,
                    explicitDigest: nil,
                    reason: allMembers.count > 1 ? "合并 \(allMembers.count) 篇同类草稿" : "提升为核心文档"
                )
                newCanonicals.append(entry)
            } else {
                let archiveReason = bucket.allSatisfy(\.allSavedDiskFiles)
                    ? "磁盘旧文件冷归档"
                    : (idx >= remainingSlots ? "焦点上限外冷归档" : "零散记录归档")
                for doc in allMembers {
                    directArchives.append(CompactionPlan.DirectArchive(
                        id: "archive:\(doc.id)",
                        source: CompactionSourceRef(from: doc),
                        reason: archiveReason
                    ))
                }
            }
        }
        
        return CompactionPlan(
            existingCanonicalCount: canonicalDocs.count,
            initialInboxCount: initialInboxCount,
            maxCanonicalBudget: budget,
            usedAI: false,
            canonicalUpdates: updates,
            newCanonicals: newCanonicals,
            directArchives: directArchives,
            junkToTrash: junk
        )
    }
    
    
    // MARK: Stage B (AI) — Single Global Reduce + Parallel Synthesis
    
    @MainActor
    private static func buildAIReducedPlan(
        canonicalDocs: [CompactionDoc],
        clusters: [CompactionInboxCluster],
        junk: [CompactionPlan.JunkTrash],
        initialInboxCount: Int,
        budget: Int,
        onProgress: (@MainActor (CompactionProgress) -> Void)?
    ) async -> CompactionPlan? {
        let remainingSlots = max(0, budget - canonicalDocs.count)
        let prompt = Self.buildGlobalReducePrompts(
            canonicalDocs: canonicalDocs,
            clusters: clusters,
            budget: budget,
            remainingSlots: remainingSlots
        )
        
        var reduceConfig = AIBotStore.shared.resolvedConfiguration(for: .organizeAndMerge, baseConfig: .current)
        if reduceConfig.reasoningEffort == nil || reduceConfig.reasoningEffort == "low" {
            reduceConfig.reasoningEffort = "medium"
        }
        
        let rawResponse: String
        do {
            rawResponse = try await AIService.shared.chat(
                [.system(prompt.system), .user(prompt.user)],
                configuration: reduceConfig,
                disablesThinking: false,
                maxOutputTokens: 4096,
                timeoutInterval: 90,
                analyticsFeature: "documentCenterCompactionReduce"
            )
        } catch {
            CotLogger.shared.error(category: .ai, "Global reduce failed; using offline compaction", error: error)
            return nil
        }
        
        guard let dto = Self.decodeGlobalReduceDTO(from: rawResponse) else {
            return nil
        }
        
        var plan = Self.materializeGlobalReduceDTO(
            dto,
            canonicalDocs: canonicalDocs,
            clusters: clusters,
            baseJunk: junk,
            initialInboxCount: initialInboxCount,
            budget: budget
        )
        
        plan = await Self.synthesizePlanWithAI(
            plan,
            canonicalDocs: canonicalDocs,
            clusters: clusters,
            onProgress: onProgress
        )
        return plan
    }
    
    
    static func materializeGlobalReduceDTO(
        _ dto: GlobalReduceResponseDTO,
        canonicalDocs: [CompactionDoc],
        clusters: [CompactionInboxCluster],
        baseJunk: [CompactionPlan.JunkTrash],
        initialInboxCount: Int,
        budget: Int
    ) -> CompactionPlan {
        let canonicalByID = Dictionary(uniqueKeysWithValues: canonicalDocs.map { ($0.id, $0) })
        let clusterByID = Dictionary(uniqueKeysWithValues: clusters.map { ($0.id, $0) })
        var claimed = Set<String>()
        
        var absorbedByCanonicalID: [String: [CompactionInboxCluster]] = [:]
        var reasonByCanonicalID: [String: String] = [:]
        for item in dto.absorbs ?? [] {
            guard canonicalByID[item.targetCanonicalId] != nil else { continue }
            let matched = item.sourceIds.compactMap { sid -> CompactionInboxCluster? in
                guard !claimed.contains(sid), let c = clusterByID[sid] else { return nil }
                claimed.insert(sid)
                return c
            }
            guard !matched.isEmpty else { continue }
            absorbedByCanonicalID[item.targetCanonicalId, default: []].append(contentsOf: matched)
            if let reason = item.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                reasonByCanonicalID[item.targetCanonicalId] = String(reason.prefix(24))
            }
        }
        
        let remainingSlots = max(0, budget - canonicalDocs.count)
        var newCanonicals: [CompactionPlan.NewCanonical] = []
        var directArchives: [CompactionPlan.DirectArchive] = []
        var junkList = baseJunk
        
        for item in dto.creates ?? [] {
            let matched = item.sourceIds.compactMap { sid -> CompactionInboxCluster? in
                guard !claimed.contains(sid), let c = clusterByID[sid] else { return nil }
                claimed.insert(sid)
                return c
            }
            guard !matched.isEmpty else { continue }
            if newCanonicals.count < remainingSlots {
                let cleanTitle = DocumentCenterAgentOrganizer.sanitizeSuggestedTitle(item.title)
                let cleanDigest = item.digest?.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanReason = item.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
                newCanonicals.append(Self.makeNewCanonical(
                    from: matched,
                    explicitTitle: cleanTitle,
                    explicitDigest: (cleanDigest?.isEmpty == false) ? cleanDigest : nil,
                    reason: (cleanReason?.isEmpty == false) ? String(cleanReason!.prefix(24)) : "新建核心文档"
                ))
            } else {
                for doc in matched.flatMap(\.members) {
                    directArchives.append(CompactionPlan.DirectArchive(
                        id: "archive:\(doc.id)",
                        source: CompactionSourceRef(from: doc),
                        reason: "焦点上限外冷归档"
                    ))
                }
            }
        }
        
        for item in dto.archives ?? [] {
            guard !claimed.contains(item.sourceId), let cluster = clusterByID[item.sourceId] else { continue }
            claimed.insert(item.sourceId)
            let reason = item.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (reason?.isEmpty == false) ? String(reason!.prefix(20)) : "冷归档"
            for doc in cluster.members {
                directArchives.append(CompactionPlan.DirectArchive(
                    id: "archive:\(doc.id)",
                    source: CompactionSourceRef(from: doc),
                    reason: label
                ))
            }
        }
        
        for item in dto.trashes ?? [] {
            guard !claimed.contains(item.sourceId), let cluster = clusterByID[item.sourceId] else { continue }
            claimed.insert(item.sourceId)
            let reason = item.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (reason?.isEmpty == false) ? String(reason!.prefix(20)) : "无实质碎片"
            for doc in cluster.members {
                let substance = OrganizeDocumentAnalyzer.analyzeSubstance(
                    title: doc.title,
                    content: doc.content,
                    filePath: doc.filePath,
                    isUntitled: doc.isUntitled
                )
                if doc.filePath != nil || substance.isProtectedSubstantiveContent {
                    directArchives.append(CompactionPlan.DirectArchive(
                        id: "archive:\(doc.id)",
                        source: CompactionSourceRef(from: doc),
                        reason: "保护性冷归档"
                    ))
                } else {
                    junkList.append(CompactionPlan.JunkTrash(
                        id: "trash:\(doc.id)",
                        source: CompactionSourceRef(from: doc),
                        reason: label
                    ))
                }
            }
        }
        
        // Guarantee 100% Inbox coverage: any unclaimed cluster is safely archived so Inbox drains to 0.
        for cluster in clusters where !claimed.contains(cluster.id) {
            for doc in cluster.members {
                directArchives.append(CompactionPlan.DirectArchive(
                    id: "archive:\(doc.id)",
                    source: CompactionSourceRef(from: doc),
                    reason: "暂非当前焦点，已归档"
                ))
            }
        }
        
        let updates = Self.buildCanonicalUpdates(
            canonicalDocs: canonicalDocs,
            absorbedByCanonicalID: absorbedByCanonicalID,
            reasonByCanonicalID: reasonByCanonicalID
        )
        return CompactionPlan(
            existingCanonicalCount: canonicalDocs.count,
            initialInboxCount: initialInboxCount,
            maxCanonicalBudget: budget,
            usedAI: true,
            canonicalUpdates: updates,
            newCanonicals: newCanonicals,
            directArchives: directArchives,
            junkToTrash: junkList
        )
    }
    
    
    @MainActor
    private static func synthesizePlanWithAI(
        _ plan: CompactionPlan,
        canonicalDocs: [CompactionDoc],
        clusters: [CompactionInboxCluster],
        onProgress: (@MainActor (CompactionProgress) -> Void)?
    ) async -> CompactionPlan {
        let canonicalByID = Dictionary(uniqueKeysWithValues: canonicalDocs.map { ($0.id, $0) })
        let memberByID: [String: CompactionDoc] = Dictionary(
            uniqueKeysWithValues: clusters.flatMap(\.members).map { ($0.id, $0) }
        )
        
        var synthesisJobs: [(isUpdate: Bool, index: Int, title: String, blocks: String, hasCode: Bool)] = []
        for (idx, upd) in plan.canonicalUpdates.enumerated() {
            guard let existing = canonicalByID[upd.targetID] else { continue }
            let sources = upd.absorbedSources.compactMap { memberByID[$0.id] }
            let blocks = Self.formatSynthesisBlocks(existingCanonical: existing, additions: sources)
            let hasCode = existing.content.contains("```") || sources.contains { $0.content.contains("```") }
            if blocks.count <= 26_000 {
                synthesisJobs.append((true, idx, upd.targetTitle, blocks, hasCode))
            }
        }
        for (idx, created) in plan.newCanonicals.enumerated() where created.absorbedSources.count >= 2 {
            let sources = created.absorbedSources.compactMap { memberByID[$0.id] }
            let blocks = Self.formatSynthesisBlocks(existingCanonical: nil, additions: sources)
            let hasCode = sources.contains { $0.content.contains("```") }
            if blocks.count <= 26_000 {
                synthesisJobs.append((false, idx, created.proposedTitle, blocks, hasCode))
            }
        }
        guard !synthesisJobs.isEmpty else { return plan }
        
        let total = synthesisJobs.count
        onProgress?(.synthesizing(completed: 0, total: total))
        var synthConfig = AIBotStore.shared.resolvedConfiguration(for: .organizeAndMerge, baseConfig: .current)
        synthConfig.reasoningEffort = "low"
        
        var resultPlan = plan
        var done = 0
        await withTaskGroup(of: (Bool, Int, String?, String?).self) { group in
            for job in synthesisJobs {
                group.addTask {
                    let out = await Self.synthesizeSingleDistillation(
                        title: job.title,
                        sourceBlocks: job.blocks,
                        requireCodeFence: job.hasCode,
                        configuration: synthConfig
                    )
                    return (job.isUpdate, job.index, out?.body, out?.digest)
                }
            }
            while let (isUpdate, idx, body, digest) = await group.next() {
                if let body {
                    let resolvedDigest = (digest?.isEmpty == false)
                        ? digest!
                        : Self.extractDigestSummary(from: body)
                    if isUpdate {
                        let old = resultPlan.canonicalUpdates[idx]
                        resultPlan.canonicalUpdates[idx] = CompactionPlan.CanonicalUpdate(
                            id: old.id,
                            targetID: old.targetID,
                            targetDBRecordID: old.targetDBRecordID,
                            targetTitle: old.targetTitle,
                            absorbedSources: old.absorbedSources,
                            synthesizedContent: body,
                            digestSummary: resolvedDigest,
                            reason: old.reason,
                            isIncluded: old.isIncluded
                        )
                    } else {
                        let old = resultPlan.newCanonicals[idx]
                        resultPlan.newCanonicals[idx] = CompactionPlan.NewCanonical(
                            id: old.id,
                            proposedTitle: old.proposedTitle,
                            promoteSourceID: old.promoteSourceID,
                            promoteDBRecordID: old.promoteDBRecordID,
                            absorbedSources: old.absorbedSources,
                            synthesizedContent: body,
                            digestSummary: resolvedDigest,
                            reason: old.reason,
                            isIncluded: old.isIncluded
                        )
                    }
                }
                done += 1
                onProgress?(.synthesizing(completed: done, total: total))
            }
        }
        return resultPlan
    }
    
    
    @MainActor
    private static func synthesizeSingleDistillation(
        title: String,
        sourceBlocks: String,
        requireCodeFence: Bool,
        configuration: AIConfiguration
    ) async -> (body: String, digest: String)? {
        let systemPrompt = """
        你是极简知识主文档提炼编辑。所有原始草稿均已无损归档保留溯源，你的目标不是堆砌字数，而是把多份草稿浓缩成一份**一眼看清重点、结构极简、无重复**的常青主文档。
        输出格式（严格两段）：
        第一行以 `DIGEST:` 开头，用 2–3 条短语（用 ` · ` 分隔，总长 ≤ 120 字）概括当前最核心的结论或待办重点。
        空一行后直接输出提炼后的正文：
        1. 删除重复描述与过期中间态，以最新进展为准，保留关键数字、路径、命令、代码块和未完待办。
        2. 禁止开场白或结束语，不包裹外层代码块。
        """
        let userPrompt = "主文档标题：\(title)\n\n\(sourceBlocks)"
        do {
            let raw = try await AIService.shared.chat(
                [.system(systemPrompt), .user(userPrompt)],
                configuration: configuration,
                disablesThinking: true,
                maxOutputTokens: 4096,
                timeoutInterval: 45,
                analyticsFeature: "documentCenterCompactionDistill"
            )
            return Self.parseDistillationOutput(raw, requireCodeFence: requireCodeFence)
        } catch {
            return nil
        }
    }
    
    
    static func parseDistillationOutput(_ raw: String, requireCodeFence: Bool) -> (body: String, digest: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 24 else { return nil }
        let lines = trimmed.components(separatedBy: "\n")
        var digest = ""
        var bodyLines = lines
        if let first = lines.first?.trimmingCharacters(in: .whitespaces),
           first.uppercased().hasPrefix("DIGEST:")
        {
            digest = String(first.dropFirst("DIGEST:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            bodyLines = Array(lines.dropFirst())
        }
        let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.count >= 24 else { return nil }
        if requireCodeFence && !body.contains("```") {
            return nil
        }
        let finalDigest = digest.isEmpty ? Self.extractDigestSummary(from: body) : String(digest.prefix(165))
        return (body, finalDigest)
    }
    
    
    // MARK: Atomic Apply & Undo (Plan-Before-Apply)
    
    @MainActor
    static func applyPlan(
        _ plan: CompactionPlan,
        database: CotLocalDatabase,
        canonicalDocs: [CompactionDoc],
        inboxDocs: [CompactionDoc],
        liveDocLookup: (String) -> Document?,
        closeMergedUntitledTab: (String) -> Void
    ) -> (stats: CompactionApplyStats, undoSnapshot: CompactionUndoSnapshot) {
        let allByID = Dictionary(uniqueKeysWithValues: (canonicalDocs + inboxDocs).map { ($0.id, $0) })
        let now = Date()
        var ctx = ApplyContext(database: database, allByID: allByID, now: now)
        
        database.withTransaction {
            for update in plan.canonicalUpdates where update.isIncluded {
                Self.applyCanonicalUpdate(
                    update,
                    ctx: &ctx,
                    liveDocLookup: liveDocLookup,
                    closeMergedUntitledTab: closeMergedUntitledTab
                )
            }
            for entry in plan.newCanonicals where entry.isIncluded {
                Self.applyNewCanonical(
                    entry,
                    ctx: &ctx,
                    liveDocLookup: liveDocLookup,
                    closeMergedUntitledTab: closeMergedUntitledTab
                )
            }
            for item in plan.directArchives where item.isIncluded {
                guard let srcDoc = allByID[item.source.id] else { continue }
                ctx.snapshotOnce(srcDoc)
                database.archiveDocument(
                    id: srcDoc.dbRecordID,
                    filePath: srcDoc.filePath,
                    compactedIntoID: nil,
                    fallbackTitle: srcDoc.title,
                    fallbackSyntax: srcDoc.syntax,
                    fallbackContent: srcDoc.content,
                    reloadAfter: false
                )
                ctx.archivedCount += 1
            }
            for junk in plan.junkToTrash where junk.isIncluded {
                guard let srcDoc = allByID[junk.source.id], srcDoc.filePath == nil else { continue }
                ctx.snapshotOnce(srcDoc, trashed: true)
                database.trashDocument(id: srcDoc.dbRecordID, filePath: nil)
                closeMergedUntitledTab(srcDoc.id)
                ctx.trashedCount += 1
            }
        }
        
        database.reloadDocuments()
        let canonicalAfter = database.documents.filter { $0.lifecycleStage == .canonical }.count
        let stats = CompactionApplyStats(
            updatedCanonicalCount: ctx.updatedCount,
            createdCanonicalCount: ctx.createdCount,
            archivedCount: ctx.archivedCount,
            trashedCount: ctx.trashedCount,
            totalCanonicalAfter: canonicalAfter
        )
        return (stats, CompactionUndoSnapshot(entries: ctx.undoEntries, summary: stats.summaryText))
    }
    
    
    @MainActor
    private struct ApplyContext {
        let database: CotLocalDatabase
        let allByID: [String: CompactionDoc]
        let now: Date
        var undoEntries: [CompactionUndoEntry] = []
        var recordedUndoIDs = Set<String>()
        var updatedCount = 0
        var createdCount = 0
        var archivedCount = 0
        var trashedCount = 0
        
        mutating func snapshotOnce(_ doc: CompactionDoc, trashed: Bool = false) {
            guard self.recordedUndoIDs.insert(doc.id).inserted else { return }
            let stored = self.database.documents.first(where: { $0.id == doc.dbRecordID })
                ?? self.database.archivedDocuments.first(where: { $0.id == doc.dbRecordID })
            self.undoEntries.append(CompactionUndoEntry(
                itemID: doc.id,
                dbRecordID: doc.dbRecordID,
                filePath: doc.filePath,
                syntax: doc.syntax,
                previousTitle: doc.title,
                previousContent: doc.content,
                previousGroup: stored?.groupName ?? "",
                previousStage: doc.stage,
                previousDigest: doc.digestSummary,
                previousDerivedFromJSON: StoredDocumentRecord.encodeProvenance(doc.existingProvenance),
                previousCompactedIntoID: stored?.compactedIntoID,
                wasTrashed: trashed,
                wasCreatedNew: false
            ))
        }
    }
    
    
    @MainActor
    private static func applyCanonicalUpdate(
        _ update: CompactionPlan.CanonicalUpdate,
        ctx: inout ApplyContext,
        liveDocLookup: (String) -> Document?,
        closeMergedUntitledTab: (String) -> Void
    ) {
        guard let targetDoc = ctx.allByID[update.targetID] else { return }
        ctx.snapshotOnce(targetDoc)
        
        var refs = targetDoc.existingProvenance
        for src in update.absorbedSources {
            refs.insert(DocumentProvenanceRef(
                sourceID: src.dbRecordID,
                sourceTitle: src.title,
                compactedAt: ctx.now,
                reason: update.reason
            ), at: 0)
        }
        let provJSON = StoredDocumentRecord.encodeProvenance(refs)
        let fp = StoredDocumentRecord.computeContentFingerprint(title: update.targetTitle, content: update.synthesizedContent)
        
        Self.updateLiveDocumentIfUntitled(liveDocLookup(targetDoc.id), title: update.targetTitle, content: update.synthesizedContent)
        ctx.database.saveDocument(
            id: targetDoc.dbRecordID,
            title: update.targetTitle,
            filePath: targetDoc.filePath,
            syntax: targetDoc.syntax,
            content: update.synthesizedContent
        )
        ctx.database.setDocumentLifecycle(
            id: targetDoc.dbRecordID,
            filePath: targetDoc.filePath,
            stage: .canonical,
            compactedIntoID: .some(nil),
            digestSummary: update.digestSummary,
            derivedFromJSON: provJSON,
            contentFingerprint: fp,
            reloadAfter: false
        )
        ctx.updatedCount += 1
        
        for src in update.absorbedSources {
            guard let srcDoc = ctx.allByID[src.id] else { continue }
            ctx.snapshotOnce(srcDoc)
            ctx.database.archiveDocument(
                id: srcDoc.dbRecordID,
                filePath: srcDoc.filePath,
                compactedIntoID: targetDoc.dbRecordID,
                fallbackTitle: srcDoc.title,
                fallbackSyntax: srcDoc.syntax,
                fallbackContent: srcDoc.content,
                reloadAfter: false
            )
            if srcDoc.filePath == nil { closeMergedUntitledTab(srcDoc.id) }
            ctx.archivedCount += 1
        }
    }
    
    
    @MainActor
    private static func applyNewCanonical(
        _ entry: CompactionPlan.NewCanonical,
        ctx: inout ApplyContext,
        liveDocLookup: (String) -> Document?,
        closeMergedUntitledTab: (String) -> Void
    ) {
        let absorbedOnly = entry.absorbedSources.filter { $0.id != entry.promoteSourceID }
        let refs = absorbedOnly.map {
            DocumentProvenanceRef(sourceID: $0.dbRecordID, sourceTitle: $0.title, compactedAt: ctx.now, reason: entry.reason)
        }
        let provJSON = StoredDocumentRecord.encodeProvenance(refs)
        let fp = StoredDocumentRecord.computeContentFingerprint(title: entry.proposedTitle, content: entry.synthesizedContent)
        
        let canonicalRecordID: String
        if let promoteID = entry.promoteSourceID, let primaryDoc = ctx.allByID[promoteID] {
            ctx.snapshotOnce(primaryDoc)
            canonicalRecordID = primaryDoc.dbRecordID
            Self.updateLiveDocumentIfUntitled(liveDocLookup(primaryDoc.id), title: entry.proposedTitle, content: entry.synthesizedContent)
            ctx.database.saveDocument(
                id: canonicalRecordID,
                title: entry.proposedTitle,
                filePath: primaryDoc.filePath,
                syntax: primaryDoc.syntax,
                content: entry.synthesizedContent
            )
            ctx.database.setDocumentLifecycle(
                id: canonicalRecordID,
                filePath: primaryDoc.filePath,
                stage: .canonical,
                compactedIntoID: .some(nil),
                digestSummary: entry.digestSummary,
                derivedFromJSON: provJSON,
                contentFingerprint: fp,
                reloadAfter: false
            )
        } else {
            canonicalRecordID = "doc:canonical-\(UUID().uuidString.lowercased())"
            ctx.undoEntries.append(CompactionUndoEntry(
                itemID: "doc:\(canonicalRecordID.dropFirst(4))",
                dbRecordID: canonicalRecordID,
                filePath: nil,
                syntax: SyntaxName.none,
                previousTitle: entry.proposedTitle,
                previousContent: "",
                previousGroup: "",
                previousStage: .inbox,
                previousDigest: "",
                previousDerivedFromJSON: "[]",
                previousCompactedIntoID: nil,
                wasTrashed: false,
                wasCreatedNew: true
            ))
            ctx.database.saveDocument(
                id: canonicalRecordID,
                title: entry.proposedTitle,
                filePath: nil,
                syntax: SyntaxName.none,
                content: entry.synthesizedContent
            )
            ctx.database.setDocumentLifecycle(
                id: canonicalRecordID,
                filePath: nil,
                stage: .canonical,
                compactedIntoID: .some(nil),
                digestSummary: entry.digestSummary,
                derivedFromJSON: provJSON,
                contentFingerprint: fp,
                reloadAfter: false
            )
        }
        ctx.createdCount += 1
        
        for src in absorbedOnly {
            guard let srcDoc = ctx.allByID[src.id] else { continue }
            ctx.snapshotOnce(srcDoc)
            ctx.database.archiveDocument(
                id: srcDoc.dbRecordID,
                filePath: srcDoc.filePath,
                compactedIntoID: canonicalRecordID,
                fallbackTitle: srcDoc.title,
                fallbackSyntax: srcDoc.syntax,
                fallbackContent: srcDoc.content,
                reloadAfter: false
            )
            if srcDoc.filePath == nil { closeMergedUntitledTab(srcDoc.id) }
            ctx.archivedCount += 1
        }
    }
    
    
    @MainActor
    static func undoCompaction(
        _ snapshot: CompactionUndoSnapshot,
        database: CotLocalDatabase,
        liveDocLookup: (String) -> Document?
    ) {
        guard !snapshot.entries.isEmpty else { return }
        database.withTransaction {
            for entry in snapshot.entries {
                if entry.wasCreatedNew {
                    database.permanentlyDeleteDocument(id: entry.dbRecordID, filePath: nil)
                    continue
                }
                if entry.wasTrashed {
                    database.restoreDocument(id: entry.dbRecordID, filePath: entry.filePath)
                }
                Self.updateLiveDocumentIfUntitled(
                    liveDocLookup(entry.itemID),
                    title: entry.previousTitle,
                    content: entry.previousContent
                )
                database.saveDocument(
                    id: entry.dbRecordID,
                    title: entry.previousTitle,
                    filePath: entry.filePath,
                    syntax: entry.syntax,
                    content: entry.previousContent,
                    groupName: entry.previousGroup
                )
                database.setDocumentLifecycle(
                    id: entry.dbRecordID,
                    filePath: entry.filePath,
                    stage: entry.previousStage,
                    compactedIntoID: .some(entry.previousCompactedIntoID),
                    digestSummary: entry.previousDigest,
                    derivedFromJSON: entry.previousDerivedFromJSON,
                    reloadAfter: false
                )
            }
        }
        database.reloadDocuments()
    }
    
    
    // MARK: Private Pure Helpers
    
    @MainActor
    private static func updateLiveDocumentIfUntitled(_ liveDoc: Document?, title: String, content: String) {
        guard let liveDoc, liveDoc.fileURL == nil else { return }
        if liveDoc.textStorage.string != content {
            liveDoc.textStorage.replaceCharacters(
                in: NSRange(location: 0, length: liveDoc.textStorage.length),
                with: content
            )
            liveDoc.updateChangeCount(.changeCleared)
        }
        if liveDoc.displayName != title {
            liveDoc.displayName = title
            liveDoc.isExplicitlyNamed = true
        }
    }
    
    
    private static func toFunnelInput(_ doc: CompactionDoc) -> OrganizeFunnelInput {
        OrganizeFunnelInput(
            id: doc.id,
            dbRecordID: doc.dbRecordID,
            title: doc.title,
            filePath: doc.filePath,
            syntax: doc.syntax,
            currentGroup: "",
            content: doc.content,
            updatedAt: doc.updatedAt,
            isOpenNow: doc.isOpenNow,
            isUntitled: doc.isUntitled
        )
    }
    
    
    private static func resolveClusterTitle(
        primary: CompactionDoc,
        members: [CompactionDoc],
        suggested: String
    ) -> String {
        if members.count >= 2 {
            let cleaned = OrganizeTopicSignature.cleanSeriesTitle(
                primary: Self.toFunnelInput(primary),
                secondaries: members.dropFirst().map(Self.toFunnelInput)
            )
            if !DocumentCenterAgentOrganizer.isWeakScratchTitle(cleaned, hasFilePath: primary.filePath != nil) {
                return cleaned
            }
        }
        if !DocumentCenterAgentOrganizer.isWeakScratchTitle(suggested, hasFilePath: primary.filePath != nil) {
            return suggested
        }
        return DocumentCenterAgentOrganizer.deriveTitleFromExcerpt(primary.content) ?? primary.title
    }
    
    
    private static func bestMatchingCanonical(
        for cluster: CompactionInboxCluster,
        in canonicals: [(doc: CompactionDoc, sig: OrganizeTopicSignature, terms: Set<String>)]
    ) -> CompactionDoc? {
        var best: (doc: CompactionDoc, score: Int)?
        for cand in canonicals {
            var score = 0
            if OrganizeTopicSignature.isSameSeries(cluster.signature, cand.sig) {
                score += 100
            } else if !cluster.signature.titleProjectStems.isEmpty,
                      OrganizeTopicSignature.sharesProjectStem(cluster.signature.titleProjectStems, cand.sig.titleProjectStems)
            {
                score += 65
            } else if !cluster.signature.allProjectStems.isEmpty,
                      OrganizeTopicSignature.sharesProjectStem(cluster.signature.allProjectStems, cand.sig.allProjectStems)
            {
                score += 32
            }
            let shared = cluster.terms.intersection(cand.terms).count
            let denom = max(1, min(cluster.terms.count, cand.terms.count))
            let overlap = Double(shared) / Double(denom)
            if shared >= 3 && overlap >= 0.35 {
                score += shared * 10
            }
            guard score >= 50 else { continue }
            if best == nil || score > best!.score {
                best = (cand.doc, score)
            }
        }
        return best?.doc
    }
    
    
    private static func groupUnmatchedByWorkstream(_ clusters: [CompactionInboxCluster]) -> [[CompactionInboxCluster]] {
        var byStem: [String: [CompactionInboxCluster]] = [:]
        var stemOrder: [String] = []
        var singles: [[CompactionInboxCluster]] = []
        
        for cluster in clusters {
            let stem = cluster.signature.primaryProjectStem
            if stem.count >= 2 {
                if byStem[stem] == nil { stemOrder.append(stem) }
                byStem[stem, default: []].append(cluster)
            } else {
                singles.append([cluster])
            }
        }
        
        var buckets: [[CompactionInboxCluster]] = stemOrder.compactMap { byStem[$0] }
        buckets.append(contentsOf: singles)
        return buckets
    }
    
    
    private static func bucketPriorityScore(_ bucket: [CompactionInboxCluster]) -> Double {
        let memberCount = bucket.reduce(0) { $0 + $1.members.count }
        let totalChars = bucket.reduce(0) { $0 + $1.mergedRawContent.count }
        let latest = bucket.map(\.latestDate).max() ?? .distantPast
        let ageDays = max(0, Date().timeIntervalSince(latest) / 86_400)
        let recencyScore = max(0, 60.0 - ageDays * 2.0)
        let multiBonus = Double(memberCount) * 45.0
        let depthScore = min(40.0, Double(totalChars) / 120.0)
        let openBonus = bucket.contains(where: { $0.members.contains(where: \.isOpenNow) }) ? 25.0 : 0.0
        let diskPenalty = bucket.allSatisfy(\.allSavedDiskFiles) && memberCount == 1 ? -18.0 : 0.0
        return multiBonus + recencyScore + depthScore + openBonus + diskPenalty
    }
    
    
    private static func isWorthyOfCanonicalSlot(_ bucket: [CompactionInboxCluster]) -> Bool {
        let members = bucket.flatMap(\.members)
        if members.count >= 2 { return true }
        guard let only = members.first else { return false }
        let substance = OrganizeDocumentAnalyzer.analyzeSubstance(
            title: only.title,
            content: only.content,
            filePath: only.filePath,
            isUntitled: only.isUntitled
        )
        return substance.substantiveBodyChars >= 40 || substance.hasCodeBlock || substance.hasSubstantiveTable
    }
    
    
    private static func buildCanonicalUpdates(
        canonicalDocs: [CompactionDoc],
        absorbedByCanonicalID: [String: [CompactionInboxCluster]],
        reasonByCanonicalID: [String: String]
    ) -> [CompactionPlan.CanonicalUpdate] {
        var updates: [CompactionPlan.CanonicalUpdate] = []
        for canonical in canonicalDocs {
            guard let addedClusters = absorbedByCanonicalID[canonical.id], !addedClusters.isEmpty else { continue }
            let addedMembers = addedClusters.flatMap(\.members)
            let merged = DocumentOrganizeFunnel.mergeStructuredContents(
                primary: Self.toFunnelInput(canonical),
                secondaries: addedMembers.map(Self.toFunnelInput)
            )
            let digest = Self.extractDigestSummary(from: merged)
            updates.append(CompactionPlan.CanonicalUpdate(
                id: "update:\(canonical.id)",
                targetID: canonical.id,
                targetDBRecordID: canonical.dbRecordID,
                targetTitle: canonical.title,
                absorbedSources: addedMembers.map(CompactionSourceRef.init(from:)),
                synthesizedContent: merged,
                digestSummary: digest,
                reason: reasonByCanonicalID[canonical.id] ?? "吸收 \(addedMembers.count) 篇相关草稿"
            ))
        }
        return updates
    }
    
    
    private static func makeNewCanonical(
        from bucket: [CompactionInboxCluster],
        explicitTitle: String?,
        explicitDigest: String?,
        reason: String
    ) -> CompactionPlan.NewCanonical {
        let members = bucket.flatMap(\.members)
        let ranked = members.sorted { lhs, rhs in
            if (lhs.filePath == nil) != (rhs.filePath == nil) { return lhs.filePath == nil }
            if lhs.isUntitled != rhs.isUntitled { return !lhs.isUntitled }
            if lhs.content.count != rhs.content.count { return lhs.content.count > rhs.content.count }
            return lhs.updatedAt > rhs.updatedAt
        }
        let primary = ranked[0]
        let secondaries = Array(ranked.dropFirst())
        let merged = secondaries.isEmpty
            ? primary.content
            : DocumentOrganizeFunnel.mergeStructuredContents(
                primary: Self.toFunnelInput(primary),
                secondaries: secondaries.map(Self.toFunnelInput)
            )
        let derivedTitle = explicitTitle
            ?? Self.resolveClusterTitle(primary: primary, members: ranked, suggested: bucket[0].suggestedTitle)
        let digest = explicitDigest ?? Self.extractDigestSummary(from: merged)
        
        // When all sources are saved disk files and there are >= 2, synthesize into a new virtual canonical doc
        // so the original disk files remain completely untouched on disk while archiving cleanly in DB.
        let promoteInPlace = (primary.filePath == nil || members.count == 1)
        return CompactionPlan.NewCanonical(
            id: "create:\(primary.id)",
            proposedTitle: derivedTitle,
            promoteSourceID: promoteInPlace ? primary.id : nil,
            promoteDBRecordID: promoteInPlace ? primary.dbRecordID : nil,
            absorbedSources: ranked.map(CompactionSourceRef.init(from:)),
            synthesizedContent: merged,
            digestSummary: digest,
            reason: reason
        )
    }
    
    
    private static func buildGlobalReducePrompts(
        canonicalDocs: [CompactionDoc],
        clusters: [CompactionInboxCluster],
        budget: Int,
        remainingSlots: Int
    ) -> (system: String, user: String) {
        let canonicalLines: String = canonicalDocs.isEmpty
            ? "（当前暂无核心文档）"
            : canonicalDocs.enumerated().map { idx, doc in
                let digest = doc.digestSummary.isEmpty
                    ? Self.extractDigestSummary(from: doc.content, maxLines: 2, maxChars: 110)
                    : doc.digestSummary
                return "[\(idx + 1)] id=\"\(doc.id)\" | title=\"\(doc.title)\" | focus=\"\(digest)\""
            }.joined(separator: "\n")
        
        let bodyBudget = clusters.count <= 16 ? 340 : 180
        let inboxLines = clusters.enumerated().map { idx, cluster in
            let sample = OrganizeDocumentAnalyzer.multiSectionSample(from: cluster.mergedRawContent, maxChars: bodyBudget)
            let diskTag = cluster.allSavedDiskFiles ? "disk=true" : "disk=false"
            return "[\(idx + 1)] id=\"\(cluster.id)\" | title=\"\(cluster.suggestedTitle)\" | docs=\(cluster.members.count) | \(diskTag) | content: \(sample)"
        }.joined(separator: "\n")
        
        let system = """
        你是工作区 Log Compaction（日志压缩归并）架构师。目标：把所有待整理草稿一次性全局归约，让用户首页最终只保留 ≤\(budget) 篇核心常青文档，其余全部无损冷归档（绝不丢数据）。
        核心规则：
        1. **受控槽位**：现有核心文档是固定槽位，禁止改名或拆散；只要待整理草稿属于某篇现有核心文档的主线，直接放入 `absorbs`。
        2. **硬上限**：最多新建 \(remainingSlots) 篇核心文档（`creates` 长度绝不超过 \(remainingSlots)）。同一项目/主题的多篇草稿必须合并为 1 篇 `creates`，标题 4–16 字直白清晰，附简短 `digest`（2–3 条重点，用 ` · ` 分隔）。
        3. **果断冷归档（`archives`）**：已完结记录、历史参考资料、超出焦点上限的低优内容、或非当前重点的磁盘文件（disk=true），一律放入 `archives`（不会删文件，可随时检索）。
        4. **清理空白（`trashes`）**：仅限 disk=false 且完全无实质内容的测试/占位碎片。
        5. **全覆盖**：每个待整理 id 必须且仅出现一次。

        仅输出严格合法 JSON：
        {"absorbs":[{"targetCanonicalId":"现有核心id","sourceIds":["待整理id"],"reason":"简短理由"}],"creates":[{"title":"新核心标题","sourceIds":["待整理id"],"digest":"重点1 · 重点2","reason":"简短理由"}],"archives":[{"sourceId":"待整理id","reason":"冷归档理由"}],"trashes":[{"sourceId":"待整理id","reason":"清理理由"}]}
        """
        let user = """
        现有核心文档（\(canonicalDocs.count) 篇）：
        \(canonicalLines)

        待整理草稿（共 \(clusters.count) 组，原始 \(clusters.reduce(0) { $0 + $1.members.count }) 篇）：
        \(inboxLines)
        """
        return (system, user)
    }
    
    
    private static func formatSynthesisBlocks(
        existingCanonical: CompactionDoc?,
        additions: [CompactionDoc]
    ) -> String {
        var blocks: [String] = []
        if let existingCanonical {
            blocks.append("=== 现有核心主文档：\(existingCanonical.title) ===\n\(existingCanonical.content)")
        }
        for (idx, doc) in additions.sorted(by: { $0.updatedAt < $1.updatedAt }).enumerated() {
            let label = doc.isUntitled ? "待整理草稿 \(idx + 1)" : doc.title
            blocks.append("=== 新增草稿 \(idx + 1)：\(label) ===\n\(doc.content)")
        }
        return blocks.joined(separator: "\n\n")
    }
    
    
    private static func decodeGlobalReduceDTO(from raw: String) -> GlobalReduceResponseDTO? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start <= end {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(GlobalReduceResponseDTO.self, from: data)
    }
}
