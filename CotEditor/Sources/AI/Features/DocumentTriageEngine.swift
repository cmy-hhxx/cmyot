//
//  DocumentTriageEngine.swift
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

// MARK: - Incremental Clustering & Information Scent Metadata Extractor (On-Write, < 0.2ms)

nonisolated enum IncrementalTopicClusterer {
    
    private static let synonymNormalization: [String: String] = [
        "代码": "代码开发",
        "编程": "代码开发",
        "源码": "代码开发",
        "开发文档": "技术笔记",
        "技术文档": "技术笔记",
        "开发笔记": "技术笔记",
        "学习笔记": "技术笔记",
        "会议": "会议纪要",
        "会议记录": "会议纪要",
        "待办": "工作清单",
        "待办清单": "工作清单",
        "任务清单": "工作清单",
        "产品方案": "项目方案",
        "设计方案": "项目方案",
        "需求文档": "项目方案",
        "架构设计": "项目方案",
        "配置文件": "配置数据",
        "随笔": "日常随记",
        "杂记": "日常随记",
        "日常记录": "日常随记",
    ]
    
    private static let codeSyntaxes: Set<String> = [
        "swift", "python", "javascript", "typescript", "sql", "shell script", "bash", "c", "c++", "rust", "go", "java",
    ]
    
    private static let configSyntaxes: Set<String> = [
        "json", "yaml", "toml", "xml", "csv",
    ]
    
    
    /// Computes `display_title`, `excerpt`, `char_count`, `topic_cluster`, and `content_fingerprint`
    /// deterministically on write so new notes enter the index already structured.
    static func computeMeta(
        title: String,
        filePath: String?,
        syntax: String,
        explicitGroup: String,
        content: String,
        knownClusters: [String]
    ) -> IncrementalDocumentMeta {
        let hasDiskPath = (filePath != nil && filePath?.isEmpty == false)
        let charCount = content.count
        let fingerprint = StoredDocumentRecord.computeContentFingerprint(title: title, content: content)
        
        let isPlaceholderTitle = DocumentCenterAgentOrganizer.isGenericUntitled(title, hasFilePath: hasDiskPath)
        let leadSample = String(content.prefix(720))
        
        let resolvedDisplayTitle: String = {
            let trimmedRaw = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hasDiskPath, isPlaceholderTitle else {
                return trimmedRaw
            }
            if let derived = DocumentCenterAgentOrganizer.deriveTitleFromExcerpt(leadSample),
               !derived.isEmpty
            {
                return derived
            }
            return trimmedRaw
        }()
        
        let effectiveShownTitle = (!hasDiskPath && !resolvedDisplayTitle.isEmpty)
            ? resolvedDisplayTitle
            : title
        let excerpt = DocumentCenterState.bodyExcerptSkippingTitle(
            from: content,
            skippedTitle: effectiveShownTitle,
            maxLength: 112
        )
        
        let resolvedTopic = Self.inferTopicCluster(
            rawTitle: title,
            displayTitle: resolvedDisplayTitle,
            hasDiskPath: hasDiskPath,
            isPlaceholderTitle: isPlaceholderTitle,
            syntax: syntax,
            explicitGroup: explicitGroup,
            leadSample: leadSample,
            knownClusters: knownClusters
        )
        
        return IncrementalDocumentMeta(
            displayTitle: resolvedDisplayTitle,
            excerpt: excerpt,
            charCount: charCount,
            topicCluster: resolvedTopic,
            contentFingerprint: fingerprint
        )
    }
    
    
    static func inferTopicCluster(
        rawTitle: String,
        displayTitle: String,
        hasDiskPath: Bool,
        isPlaceholderTitle: Bool,
        syntax: String,
        explicitGroup: String,
        leadSample: String,
        knownClusters: [String]
    ) -> String {
        let trimmedExplicit = explicitGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedExplicit.isEmpty, trimmedExplicit != "未分组" {
            return Self.synonymNormalization[trimmedExplicit] ?? trimmedExplicit
        }
        
        let effectiveTitle = isPlaceholderTitle ? displayTitle : rawTitle
        let sig = OrganizeTopicSignature.extract(
            title: effectiveTitle,
            content: leadSample,
            isUntitled: false
        )
        
        // 1. Match existing user/project clusters by direct project-stem affinity
        let healthyKnown = knownClusters.filter {
            !$0.isEmpty && !DocumentCenterAgentOrganizer.catchAllGroupNames.contains($0)
        }
        if !sig.titleProjectStems.isEmpty, !healthyKnown.isEmpty {
            if let best = healthyKnown.max(by: {
                OrganizeTopicSignature.titleAffinityScore(for: sig, groupName: $0)
                    < OrganizeTopicSignature.titleAffinityScore(for: sig, groupName: $1)
            }), OrganizeTopicSignature.titleAffinityScore(for: sig, groupName: best) >= 12 {
                return best
            }
        }
        
        // 2. Semantic facet matching on title first, then lead body sample
        let titleLower = effectiveTitle.lowercased()
        if let hit = Self.matchSemanticFacet(in: titleLower) {
            return hit
        }
        
        let syntaxLower = syntax.lowercased()
        if Self.configSyntaxes.contains(syntaxLower) || rawTitle.lowercased().hasSuffix(".env") {
            return "配置数据"
        }
        if Self.codeSyntaxes.contains(syntaxLower) {
            return "代码开发"
        }
        
        let combinedLower = (effectiveTitle + "\n" + leadSample).lowercased()
        if let hit = Self.matchSemanticFacet(in: combinedLower) {
            return hit
        }
        if combinedLower.contains("func ") || combinedLower.contains("import ") || combinedLower.contains("class ") || combinedLower.contains("def ") || combinedLower.contains("docker") || combinedLower.contains("脚本") {
            return "代码开发"
        }
        if combinedLower.contains("api") || combinedLower.contains("bug") || combinedLower.contains("排查") || combinedLower.contains("架构") || combinedLower.contains("索引") || combinedLower.contains("优化") {
            return "技术笔记"
        }
        return leadSample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "日常随记"
    }
    
    
    private static func matchSemanticFacet(in lower: String) -> String? {
        if lower.contains("会议") || lower.contains("纪要") || lower.contains("例会") || lower.contains("周会") || lower.contains("sync") {
            return "会议纪要"
        }
        if lower.contains("方案") || lower.contains("需求") || lower.contains("prd") || lower.contains("设计") || lower.contains("路线") || lower.contains("roadmap") || lower.contains("规划") {
            return "项目方案"
        }
        if lower.contains("评测") || lower.contains("归因") || lower.contains("badcase") || lower.contains("压测") || lower.contains("基准") || lower.contains("benchmark") || lower.contains("eval") {
            return "评测分析"
        }
        if lower.contains("聚类") || lower.contains("统计") || lower.contains("指标") || lower.contains("大盘") || lower.contains("口径") || lower.contains("报表") || lower.contains("dataset") {
            return "数据分析"
        }
        if lower.contains("周报") || lower.contains("日报") || lower.contains("复盘") || lower.contains("todo") || lower.contains("清单") || lower.contains("待办") || lower.contains("排期") {
            return "工作清单"
        }
        return nil
    }
}


// MARK: - Local-First Mixed-Initiative Triage & Progressive Formalization Engine

nonisolated enum DocumentTriageEngine {
    
    private static let transclusionPrefix = "![[doc:"
    
    
    /// Builds an inspectable, non-destructive `TriagePlan` synchronously in `< 16ms` using Covering-Index
    /// projections and targeted single-row body reads (zero blocking network/LLM calls on the critical path).
    static func buildInstantLocalPlan(
        projections: [DocumentMetadataProjection],
        knownGroups: [String],
        bodyLoader: (DocumentMetadataProjection) -> String
    ) -> TriagePlan {
        let start = ContinuousClock.now
        let active = projections.filter { !$0.isTrashed && !$0.isArchived }
        guard !active.isEmpty else {
            return TriagePlan(proposals: [], buildLatencyMs: 0)
        }
        
        var proposals: [TriageProposal] = []
        var trashedIDs = Set<String>()
        
        // 1. Empty / Test Scratchpad Cleanup (never touches disk files or pinned docs)
        for proj in active where !proj.isDiskFile && !proj.isPinned && proj.charCount <= 160 {
            let body = bodyLoader(proj)
            let isPlaceholder = DocumentCenterAgentOrganizer.isGenericUntitled(proj.rawTitle, hasFilePath: false)
            if let junkReason = DocumentOrganizeFunnel.classifyJunk(
                title: proj.rawTitle,
                content: body,
                filePath: nil,
                isUntitled: isPlaceholder
            ) {
                trashedIDs.insert(proj.id)
                let canonicalID = DocumentCenterState.canonicalKey(filePath: nil, rawID: proj.id)
                proposals.append(TriageProposal(
                    id: "trash:\(proj.id)",
                    kind: .trashEmptyStub,
                    targetID: canonicalID,
                    targetDBRecordID: proj.id,
                    currentTitle: proj.rawTitle,
                    proposedTitle: proj.rawTitle,
                    currentTopic: proj.effectiveTopic,
                    proposedTopic: proj.effectiveTopic,
                    sources: [Self.makeSourceRef(proj)],
                    beforeContent: body,
                    transcludedContent: "",
                    mergedContent: "",
                    digestSummary: junkReason.label,
                    rollupMode: .transclusionHub,
                    reason: junkReason.label,
                    confidence: 0.96,
                    isIncluded: true
                ))
            }
        }
        
        let survivors = active.filter { !trashedIDs.contains($0.id) }
        
        // 2. Progressive Title Formalization for placeholder/whimsical scratchpads ("打盹的橘猫" -> semantic heading)
        var resolvedTitlesByID: [String: String] = [:]
        for proj in survivors {
            let isWeak = DocumentCenterAgentOrganizer.isWeakScratchTitle(proj.rawTitle, hasFilePath: proj.isDiskFile)
            guard !proj.isDiskFile, isWeak else {
                resolvedTitlesByID[proj.id] = proj.rawTitle
                continue
            }
            let candidate = proj.effectiveTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty,
               candidate != proj.rawTitle,
               !DocumentCenterAgentOrganizer.isGenericUntitled(candidate, hasFilePath: false)
            {
                resolvedTitlesByID[proj.id] = candidate
                let body = bodyLoader(proj)
                let canonicalID = DocumentCenterState.canonicalKey(filePath: nil, rawID: proj.id)
                proposals.append(TriageProposal(
                    id: "rename:\(proj.id)",
                    kind: .formalizeTitle,
                    targetID: canonicalID,
                    targetDBRecordID: proj.id,
                    currentTitle: proj.rawTitle,
                    proposedTitle: candidate,
                    currentTopic: proj.effectiveTopic,
                    proposedTopic: proj.effectiveTopic,
                    sources: [Self.makeSourceRef(proj)],
                    beforeContent: body,
                    transcludedContent: body,
                    mergedContent: body,
                    digestSummary: proj.excerpt,
                    rollupMode: .transclusionHub,
                    reason: "从正文首标题提取语义名称",
                    confidence: 0.92,
                    isIncluded: true
                ))
            } else {
                resolvedTitlesByID[proj.id] = proj.rawTitle
            }
        }
        
        // 3. Same-Series / Same-Project Non-Destructive Transclusion Hub Proposals
        proposals.append(contentsOf: Self.buildTransclusionHubProposals(
            survivors: survivors,
            resolvedTitlesByID: resolvedTitlesByID,
            bodyLoader: bodyLoader
        ))
        
        // 4. Explicit Topic Cluster Formalization for ungrouped notes with clear topic signatures
        for proj in survivors where proj.groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let inferred = proj.topicCluster.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !inferred.isEmpty, inferred != "未分组", inferred != "日常随记" else { continue }
            let canonicalID = DocumentCenterState.canonicalKey(filePath: proj.filePath, rawID: proj.id)
            let shownTitle = resolvedTitlesByID[proj.id] ?? proj.effectiveTitle
            proposals.append(TriageProposal(
                id: "topic:\(proj.id)",
                kind: .assignTopic,
                targetID: canonicalID,
                targetDBRecordID: proj.id,
                currentTitle: shownTitle,
                proposedTitle: shownTitle,
                currentTopic: "未归簇",
                proposedTopic: inferred,
                sources: [Self.makeSourceRef(proj)],
                beforeContent: proj.excerpt,
                transcludedContent: proj.excerpt,
                mergedContent: proj.excerpt,
                digestSummary: proj.excerpt,
                rollupMode: .transclusionHub,
                reason: "按项目与语义特征归入「\(inferred)」",
                confidence: 0.86,
                isIncluded: true
            ))
        }
        
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1_000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        return TriagePlan(proposals: proposals, buildLatencyMs: ms)
    }
    
    
    // MARK: Transclusion Assembly (Preserves 100% of Original Notes)
    
    private static func buildTransclusionHubProposals(
        survivors: [DocumentMetadataProjection],
        resolvedTitlesByID: [String: String],
        bodyLoader: (DocumentMetadataProjection) -> String
    ) -> [TriageProposal] {
        // Skip synthetic hub documents themselves when clustering source drafts
        let existingHubs = survivors.filter { $0.rawTitle.hasSuffix("· 汇编") || $0.derivedFromJSON != "[]" && $0.isPinned }
        let existingHubSourceIDs = Set(existingHubs.flatMap { $0.provenanceRefs.map(\.sourceID) })
        
        let candidates = survivors.filter { proj in
            !proj.rawTitle.hasSuffix("· 汇编") && !existingHubSourceIDs.contains(proj.id)
        }
        guard candidates.count >= 2 else { return [] }
        
        var bucketsByStem: [String: [DocumentMetadataProjection]] = [:]
        var stemOrder: [String] = []
        
        for proj in candidates {
            let effectiveTitle = resolvedTitlesByID[proj.id] ?? proj.effectiveTitle
            let sig = OrganizeTopicSignature.extract(
                title: effectiveTitle,
                content: proj.excerpt,
                isUntitled: false
            )
            let stem = sig.primaryProjectStem
            guard stem.count >= 2 else { continue }
            if bucketsByStem[stem] == nil {
                stemOrder.append(stem)
            }
            bucketsByStem[stem, default: []].append(proj)
        }
        
        var hubProposals: [TriageProposal] = []
        for stem in stemOrder {
            guard let members = bucketsByStem[stem], members.count >= 2, members.count <= 12 else { continue }
            let sortedMembers = members.sorted { $0.updatedAt > $1.updatedAt }
            let bodiesByID: [String: String] = Dictionary(
                uniqueKeysWithValues: sortedMembers.map { ($0.id, bodyLoader($0)) }
            )
            
            // Skip if any member already contains transclusion embeds
            if bodiesByID.values.contains(where: { $0.contains(Self.transclusionPrefix) }) {
                continue
            }
            
            let cleanBaseTitle = Self.deriveSeriesHubTitle(
                stem: stem,
                members: sortedMembers,
                resolvedTitlesByID: resolvedTitlesByID
            )
            let hubTitle = "\(cleanBaseTitle) · 汇编"
            let topic = sortedMembers.compactMap { m in
                let t = m.effectiveTopic
                return t.isEmpty ? nil : t
            }.first ?? cleanBaseTitle
            
            let transcludedBody = Self.composeTransclusionDocument(
                hubTitle: hubTitle,
                members: sortedMembers,
                resolvedTitlesByID: resolvedTitlesByID,
                bodiesByID: bodiesByID
            )
            let mergedBody = Self.composeMergedDocument(
                members: sortedMembers,
                resolvedTitlesByID: resolvedTitlesByID,
                bodiesByID: bodiesByID
            )
            let digest = sortedMembers
                .prefix(3)
                .map { resolvedTitlesByID[$0.id] ?? $0.effectiveTitle }
                .joined(separator: " · ")
            
            let hubID = "doc:hub-\(stem.lowercased())"
            hubProposals.append(TriageProposal(
                id: "hub:\(stem)",
                kind: .transcludeHub,
                targetID: hubID,
                targetDBRecordID: hubID,
                currentTitle: "新建主题汇编（保留 \(sortedMembers.count) 篇原稿）",
                proposedTitle: hubTitle,
                currentTopic: topic,
                proposedTopic: topic,
                sources: sortedMembers.map(Self.makeSourceRef),
                beforeContent: "",
                transcludedContent: transcludedBody,
                mergedContent: mergedBody,
                digestSummary: digest,
                rollupMode: .transclusionHub,
                reason: "聚合 \(sortedMembers.count) 篇同系列笔记 · 原稿零修改",
                confidence: 0.89,
                isIncluded: sortedMembers.count >= 2
            ))
        }
        return hubProposals
    }
    
    
    /// Renders a non-destructive Transclusion Hub document referencing each source note via `![[doc:<id>|<title>]]`.
    static func composeTransclusionDocument(
        hubTitle: String,
        members: [DocumentMetadataProjection],
        resolvedTitlesByID: [String: String],
        bodiesByID: [String: String]
    ) -> String {
        var lines: [String] = ["# \(hubTitle)", ""]
        let summaryPoints = members.prefix(4).compactMap { proj -> String? in
            let title = resolvedTitlesByID[proj.id] ?? proj.effectiveTitle
            let brief = proj.excerpt.isEmpty
                ? DocumentCompactionEngine.extractDigestSummary(from: bodiesByID[proj.id] ?? "", maxLines: 1, maxChars: 72)
                : String(proj.excerpt.prefix(72))
            return brief.isEmpty ? "- \(title)" : "- **\(title)**：\(brief)"
        }
        if !summaryPoints.isEmpty {
            lines.append("## 核心脉络")
            lines.append(contentsOf: summaryPoints)
            lines.append("")
        }
        
        lines.append("## 嵌入原稿（Transclusion）")
        for (idx, proj) in members.enumerated() {
            let noteTitle = resolvedTitlesByID[proj.id] ?? proj.effectiveTitle
            let targetToken = proj.id.hasPrefix("doc:") ? proj.id : "doc:\(proj.id)"
            lines.append("")
            lines.append("### \(idx + 1). \(noteTitle)")
            lines.append("![[\(targetToken)|\(noteTitle)]]")
            let body = bodiesByID[proj.id] ?? ""
            let previewExcerpt = DocumentCompactionEngine.extractDigestSummary(from: body, maxLines: 3, maxChars: 180)
            if !previewExcerpt.isEmpty {
                lines.append("> \(previewExcerpt)")
            }
        }
        return lines.joined(separator: "\n")
    }
    
    
    private static func composeMergedDocument(
        members: [DocumentMetadataProjection],
        resolvedTitlesByID: [String: String],
        bodiesByID: [String: String]
    ) -> String {
        let inputs: [OrganizeFunnelInput] = members.map { proj in
            OrganizeFunnelInput(
                id: proj.id,
                dbRecordID: proj.id,
                title: resolvedTitlesByID[proj.id] ?? proj.effectiveTitle,
                filePath: proj.filePath,
                syntax: proj.syntax,
                currentGroup: proj.effectiveTopic,
                content: bodiesByID[proj.id] ?? "",
                updatedAt: proj.updatedAt,
                isOpenNow: false,
                isUntitled: false
            )
        }
        guard let first = inputs.first else { return "" }
        if inputs.count == 1 { return first.content }
        return DocumentOrganizeFunnel.mergeStructuredContents(primary: first, secondaries: Array(inputs.dropFirst()))
    }
    
    
    private static func deriveSeriesHubTitle(
        stem: String,
        members: [DocumentMetadataProjection],
        resolvedTitlesByID: [String: String]
    ) -> String {
        let inputs: [OrganizeFunnelInput] = members.map { proj in
            OrganizeFunnelInput(
                id: proj.id,
                dbRecordID: proj.id,
                title: resolvedTitlesByID[proj.id] ?? proj.effectiveTitle,
                filePath: proj.filePath,
                syntax: proj.syntax,
                currentGroup: proj.effectiveTopic,
                content: proj.excerpt,
                updatedAt: proj.updatedAt,
                isOpenNow: false,
                isUntitled: false
            )
        }
        if let first = inputs.first {
            let cleaned = OrganizeTopicSignature.cleanSeriesTitle(primary: first, secondaries: Array(inputs.dropFirst()))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.count >= 2 {
                return cleaned
            }
        }
        return stem.unicodeScalars.allSatisfy(\.isASCII) ? stem.uppercased() : stem
    }
    
    
    private static func makeSourceRef(_ proj: DocumentMetadataProjection) -> TriageSourceNoteRef {
        TriageSourceNoteRef(
            id: DocumentCenterState.canonicalKey(filePath: proj.filePath, rawID: proj.id),
            dbRecordID: proj.id,
            title: proj.rawTitle,
            effectiveTitle: proj.effectiveTitle,
            filePath: proj.filePath,
            charCount: proj.charCount,
            updatedAt: proj.updatedAt,
            excerpt: proj.excerpt
        )
    }
    
    
    // MARK: Non-Blocking Asynchronous AI Polish (Backfills Open Sheet Rows)
    
    private struct AIPolishResponseDTO: Decodable {
        struct Item: Decodable {
            let id: String
            let title: String?
            let digest: String?
        }
        let items: [Item]?
    }
    
    
    /// Refines proposed titles and executive digests in the background after the local triage sheet is already open.
    /// Never overwrites source document bodies.
    @MainActor
    static func streamAIPolish(
        for plan: TriagePlan,
        onApplyPolishedItems: @MainActor ([(id: String, title: String?, digest: String?)]) -> Void
    ) async {
        guard AIService.shared.isConfigured else { return }
        let candidates = plan.proposals.filter { $0.kind == .formalizeTitle || $0.kind == .transcludeHub }.prefix(18)
        guard !candidates.isEmpty else { return }
        
        let lines = candidates.map { prop in
            let sample = String(prop.digestSummary.prefix(140))
            return "id=\"\(prop.id)\" | kind=\"\(prop.kind.rawValue)\" | draftTitle=\"\(prop.proposedTitle)\" | summary=\"\(sample)\""
        }.joined(separator: "\n")
        
        let systemPrompt = """
        你是极简技术文档编辑。请对给定的待分拣条目润色更简练准确的标题（4–18 字，保留项目专有名词；汇编条目保留 ` · 汇编` 后缀）和一句话重点摘要（≤ 80 字）。
        严格输出 JSON：{"items":[{"id":"原id","title":"润色标题","digest":"一句话重点"}]}
        """
        var config = AIBotStore.shared.resolvedConfiguration(for: .organizeAndMerge, baseConfig: .current)
        config.reasoningEffort = "low"
        
        guard let raw = try? await AIService.shared.chat(
            [.system(systemPrompt), .user(lines)],
            configuration: config,
            disablesThinking: true,
            maxOutputTokens: 1500,
            timeoutInterval: 25,
            analyticsFeature: "documentTriageAsyncPolish"
        ) else { return }
        
        guard !Task.isCancelled, let decoded = Self.decodePolishDTO(from: raw), let items = decoded.items else { return }
        let sanitized: [(id: String, title: String?, digest: String?)] = items.map { entry in
            let cleanTitle = DocumentCenterAgentOrganizer.sanitizeSuggestedTitle(entry.title)
            let cleanDigest = entry.digest?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (entry.id, cleanTitle, cleanDigest?.isEmpty == false ? String(cleanDigest!.prefix(140)) : nil)
        }
        onApplyPolishedItems(sanitized)
    }
    
    
    private static func decodePolishDTO(from raw: String) -> AIPolishResponseDTO? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let s = cleaned.firstIndex(of: "{"), let e = cleaned.lastIndex(of: "}"), s <= e {
            cleaned = String(cleaned[s...e])
        }
        guard let data = cleaned.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AIPolishResponseDTO.self, from: data)
    }
    
    
    // MARK: Transactional Apply with Persistent SQLite Revision Log
    
    struct ApplyOutcome: Equatable, Sendable {
        let batchID: String
        let summaryText: String
        let renamedCount: Int
        let clusteredCount: Int
        let hubCount: Int
        let trashedCount: Int
    }
    
    
    @MainActor
    static func applyPlan(
        _ plan: TriagePlan,
        database: CotLocalDatabase,
        projectionsByID: [String: DocumentMetadataProjection],
        liveDocLookup: (String) -> Document?,
        closeTrashedUntitledTab: (String) -> Void
    ) -> ApplyOutcome? {
        let included = plan.proposals.filter(\.isIncluded)
        guard !included.isEmpty else { return nil }
        
        let batchID = "triage-\(UUID().uuidString.lowercased())"
        let now = Date()
        var recordedDocIDs = Set<String>()
        var renamedCount = 0
        var clusteredCount = 0
        var hubCount = 0
        var trashedCount = 0
        
        // Precompute summary label for persistent revision history
        let summaryLabel = Self.buildBatchSummaryLabel(for: included)
        
        func snapshotBeforeMutation(dbRecordID: String, wasTrashed: Bool = false) {
            guard recordedDocIDs.insert(dbRecordID).inserted else { return }
            guard let proj = projectionsByID[dbRecordID] else { return }
            let liveKey = DocumentCenterState.canonicalKey(filePath: proj.filePath, rawID: proj.id)
            let body = liveDocLookup(liveKey)?.textStorage.string
                ?? database.fetchDocumentBodyOnly(id: proj.id, filePath: proj.filePath)
                ?? ""
            database.recordDocumentRevision(DocumentRevisionRecord(
                revisionID: "rev-\(UUID().uuidString.lowercased())",
                batchID: batchID,
                batchLabel: summaryLabel,
                docID: proj.id,
                filePath: proj.filePath,
                syntax: proj.syntax,
                previousTitle: proj.rawTitle,
                previousContent: body,
                previousTopic: proj.groupName,
                previousStage: proj.lifecycleStage,
                previousPinned: proj.isPinned,
                previousDigest: proj.digestSummary,
                previousDerivedJSON: proj.derivedFromJSON,
                previousCompactedInto: proj.compactedIntoID,
                wasTrashed: wasTrashed,
                wasCreatedNew: false,
                createdAt: now
            ))
        }
        
        database.withTransaction {
            // 1. Empty scratchpad trash
            for prop in included where prop.kind == .trashEmptyStub {
                guard let proj = projectionsByID[prop.targetDBRecordID], !proj.isDiskFile else { continue }
                snapshotBeforeMutation(dbRecordID: proj.id, wasTrashed: true)
                database.trashDocument(id: proj.id, filePath: nil)
                closeTrashedUntitledTab(prop.targetID)
                trashedCount += 1
            }
            
            // 2. Progressive Title Formalization
            for prop in included where prop.kind == .formalizeTitle {
                guard let proj = projectionsByID[prop.targetDBRecordID], !proj.isDiskFile else { continue }
                let newTitle = prop.proposedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !newTitle.isEmpty, newTitle != proj.rawTitle else { continue }
                snapshotBeforeMutation(dbRecordID: proj.id)
                if let liveDoc = liveDocLookup(prop.targetID), liveDoc.fileURL == nil {
                    liveDoc.displayName = newTitle
                    liveDoc.isExplicitlyNamed = true
                }
                database.renameDocument(
                    oldID: proj.id,
                    oldFilePath: nil,
                    newID: proj.id,
                    newTitle: newTitle,
                    newFilePath: nil,
                    reloadAfter: false
                )
                renamedCount += 1
            }
            
            // 3. Topic Cluster Assignment
            for prop in included where prop.kind == .assignTopic {
                guard let proj = projectionsByID[prop.targetDBRecordID] else { continue }
                let topic = prop.proposedTopic.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !topic.isEmpty else { continue }
                snapshotBeforeMutation(dbRecordID: proj.id)
                database.setDocumentTopicCluster(
                    id: proj.id,
                    filePath: proj.filePath,
                    topic: topic,
                    reloadAfter: false
                )
                clusteredCount += 1
            }
            
            // 4. Transclusion Hub or Diff-Confirmed Merge
            for prop in included where prop.kind == .transcludeHub {
                Self.applyHubProposal(
                    prop,
                    batchID: batchID,
                    batchLabel: summaryLabel,
                    now: now,
                    database: database,
                    projectionsByID: projectionsByID,
                    snapshotBeforeMutation: { snapshotBeforeMutation(dbRecordID: $0, wasTrashed: false) },
                    closeTrashedUntitledTab: closeTrashedUntitledTab
                )
                hubCount += 1
            }
        }
        
        database.reloadDocuments()
        return ApplyOutcome(
            batchID: batchID,
            summaryText: summaryLabel,
            renamedCount: renamedCount,
            clusteredCount: clusteredCount,
            hubCount: hubCount,
            trashedCount: trashedCount
        )
    }
    
    
    @MainActor
    private static func applyHubProposal(
        _ prop: TriageProposal,
        batchID: String,
        batchLabel: String,
        now: Date,
        database: CotLocalDatabase,
        projectionsByID: [String: DocumentMetadataProjection],
        snapshotBeforeMutation: (String) -> Void,
        closeTrashedUntitledTab: (String) -> Void
    ) {
        let hubRecordID = prop.targetDBRecordID
        let existedBefore = (projectionsByID[hubRecordID] != nil)
        if existedBefore {
            snapshotBeforeMutation(hubRecordID)
        } else {
            database.recordDocumentRevision(DocumentRevisionRecord(
                revisionID: "rev-\(UUID().uuidString.lowercased())",
                batchID: batchID,
                batchLabel: batchLabel,
                docID: hubRecordID,
                filePath: nil,
                syntax: "Markdown",
                previousTitle: prop.proposedTitle,
                previousContent: "",
                previousTopic: prop.proposedTopic,
                previousStage: .inbox,
                previousPinned: false,
                previousDigest: "",
                previousDerivedJSON: "[]",
                previousCompactedInto: nil,
                wasTrashed: false,
                wasCreatedNew: true,
                createdAt: now
            ))
        }
        
        let refs = prop.sources.map {
            DocumentProvenanceRef(sourceID: $0.dbRecordID, sourceTitle: $0.effectiveTitle, compactedAt: now, reason: prop.reason)
        }
        let provJSON = StoredDocumentRecord.encodeProvenance(refs)
        let body = prop.effectiveAfterContent
        let fp = StoredDocumentRecord.computeContentFingerprint(title: prop.proposedTitle, content: body)
        
        database.saveDocument(
            id: hubRecordID,
            title: prop.proposedTitle,
            filePath: nil,
            syntax: "Markdown",
            content: body,
            groupName: prop.proposedTopic
        )
        database.setDocumentLifecycle(
            id: hubRecordID,
            filePath: nil,
            stage: .canonical,
            compactedIntoID: .some(nil),
            digestSummary: prop.digestSummary,
            derivedFromJSON: provJSON,
            contentFingerprint: fp,
            reloadAfter: false
        )
        database.setDocumentPinned(id: hubRecordID, filePath: nil, isPinned: true, reloadAfter: false)
        
        // Only archive source drafts when user explicitly switched rollupMode to `.mergedDocument`.
        // In default `.transclusionHub` mode, every original note remains active, untouched, and directly navigable.
        if prop.rollupMode == .mergedDocument {
            for src in prop.sources {
                guard let proj = projectionsByID[src.dbRecordID] else { continue }
                snapshotBeforeMutation(proj.id)
                database.archiveDocument(
                    id: proj.id,
                    filePath: proj.filePath,
                    compactedIntoID: hubRecordID,
                    reloadAfter: false
                )
                if !proj.isDiskFile {
                    closeTrashedUntitledTab(src.id)
                }
            }
        }
    }
    
    
    private static func buildBatchSummaryLabel(for proposals: [TriageProposal]) -> String {
        let renames = proposals.filter { $0.kind == .formalizeTitle }.count
        let topics = proposals.filter { $0.kind == .assignTopic }.count
        let hubs = proposals.filter { $0.kind == .transcludeHub }.count
        let trashes = proposals.filter { $0.kind == .trashEmptyStub }.count
        
        var parts: [String] = []
        if renames > 0 { parts.append("命名 \(renames) 篇") }
        if hubs > 0 { parts.append("汇编 \(hubs) 组") }
        if topics > 0 { parts.append("归簇 \(topics) 篇") }
        if trashes > 0 { parts.append("清理 \(trashes) 篇") }
        return parts.isEmpty ? "整理完成" : parts.joined(separator: " · ")
    }
}
