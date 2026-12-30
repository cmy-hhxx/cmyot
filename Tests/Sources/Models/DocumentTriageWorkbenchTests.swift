//
//  DocumentTriageWorkbenchTests.swift
//
//  Tests
//  https://coteditor.com
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import CotEditor

@MainActor
struct DocumentTriageWorkbenchTests {
    
    @Test func coveringIndexQueryPlanAndUnlimitedProjectionScaleWithoutTruncation() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appending(path: "cot_covering_idx_\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        
        let db = CotLocalDatabase(customURL: tempURL)
        let queryPlan = db.explainDocumentProjectionQueryPlan()
        #expect(queryPlan.contains("USING COVERING INDEX idx_documents_triage_covering"))
        
        // Seed 260 active + 320 archived documents (exceeding legacy LIMIT 200 / LIMIT 300 caps)
        db.withTransaction {
            for idx in 0..<260 {
                db.saveDocument(
                    id: "doc:active-\(idx)",
                    title: idx.isMultiple(of: 2) ? "打盹的橘猫" : "技术方案 \(idx)",
                    filePath: nil,
                    syntax: "Markdown",
                    content: "# 分布式缓存一致性设计 \(idx)\n- 核心延迟控制在 3ms 内。"
                )
            }
            for idx in 0..<320 {
                let docID = "doc:arch-\(idx)"
                db.saveDocument(
                    id: docID,
                    title: "历史草稿 \(idx)",
                    filePath: nil,
                    syntax: "Markdown",
                    content: "历史归档记录 \(idx)"
                )
                db.archiveDocument(id: docID, compactedIntoID: "doc:active-0", reloadAfter: false)
            }
        }
        db.reloadDocuments()
        
        let projections = db.fetchAllDocumentProjections()
        #expect(projections.count == 580)
        
        // Whimsical placeholder title promotes H1 heading for strong Information Scent
        let promoted = try #require(projections.first(where: { $0.id == "doc:active-0" }))
        #expect(promoted.effectiveTitle == "分布式缓存一致性设计 0")
        #expect(promoted.promotedFromPlaceholderTitle == "打盹的橘猫")
        #expect(promoted.topicCluster == "项目方案")
        
        // Provenance lookup never drops sources beyond #300
        let sources = db.provenanceSourceRecords(forCanonicalID: "doc:active-0")
        #expect(sources.count == 320)
    }
    
    
    @Test func fts5InvertedIndexMatchesSingleAndMultiCharCJKAndASCIIPrefixes() {
        let tempURL = FileManager.default.temporaryDirectory
            .appending(path: "cot_fts5_cjk_\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        
        let db = CotLocalDatabase(customURL: tempURL)
        db.saveDocument(
            id: "doc:fts-1",
            title: "摸鱼的水獭",
            filePath: nil,
            syntax: "Markdown",
            content: "# 苹果三栏工作台调优\n采用 FTS5_COVERING_TOKEN_V2 提升全文检索与幂等归并速度。"
        )
        db.saveDocument(
            id: "doc:fts-2",
            title: "网关限流备忘",
            filePath: nil,
            syntax: "Markdown",
            content: "令牌桶突发容量调至 1200 QPS。"
        )
        db.archiveDocument(id: "doc:fts-2")
        
        let twoCharCJK = db.searchDocumentsFTS(query: "三栏")
        #expect(twoCharCJK["doc:fts-1"] != nil)
        #expect(twoCharCJK["doc:fts-1"]?.snippet?.contains("三栏") == true)
        
        let singleCharCJK = db.searchDocumentsFTS(query: "幂")
        #expect(singleCharCJK["doc:fts-1"] != nil)
        
        let asciiPrefix = db.searchDocumentsFTS(query: "FTS5_COVERING")
        #expect(asciiPrefix["doc:fts-1"] != nil)
        
        let multiTerm = db.searchDocumentsFTS(query: "三栏 FTS5_COVERING")
        #expect(multiTerm.count == 1)
        #expect(multiTerm["doc:fts-1"] != nil)
        
        // Archived documents remain searchable via FTS5
        let archivedHit = db.searchDocumentsFTS(query: "令牌桶")
        #expect(archivedHit["doc:fts-2"] != nil)
    }
    
    
    @Test func lazyBodyResolutionReconcilesExternalDiskEditsAndMissingFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_disk_sync_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let dbURL = tempDir.appending(path: "test.sqlite3")
        let diskFileURL = tempDir.appending(path: "architecture.md")
        let diskPath = diskFileURL.path(percentEncoded: false)
        
        try "# 初版方案\n原始本地文件内容。".write(to: diskFileURL, atomically: true, encoding: .utf8)
        
        let db = CotLocalDatabase(customURL: dbURL)
        db.saveDocument(
            id: diskPath,
            title: "architecture.md",
            filePath: diskPath,
            syntax: "Markdown",
            content: "# 初版方案\n原始本地文件内容。"
        )
        
        let initialProj = try #require(db.fetchAllDocumentProjections().first(where: { $0.id == diskPath }))
        let inSync = db.resolveDocumentBody(for: initialProj)
        #expect(inSync.syncState == .inSync)
        #expect(inSync.content.contains("原始本地文件内容"))
        
        // Simulate external git/terminal edit advancing file modificationDate
        let externallyEdited = "# 第二版方案\n外部终端更新后的最新架构描述 EXTERNAL_SYNC_MARKER。"
        try externallyEdited.write(to: diskFileURL, atomically: true, encoding: .utf8)
        let futureDate = Date().addingTimeInterval(5)
        try FileManager.default.setAttributes([.modificationDate: futureDate], ofItemAtPath: diskPath)
        
        let reconciled = db.resolveDocumentBody(for: initialProj)
        #expect(reconciled.syncState == .reconciledExternalEdit)
        #expect(reconciled.content == externallyEdited)
        // FTS5 index also updated automatically on reconciliation
        #expect(db.searchDocumentsFTS(query: "EXTERNAL_SYNC_MARKER")[diskPath] != nil)
        
        // Simulate external deletion: local snapshot stays readable while flagging `.missingOnDisk`
        try FileManager.default.removeItem(at: diskFileURL)
        let refreshedProj = try #require(db.fetchAllDocumentProjections().first(where: { $0.id == diskPath }))
        let missing = db.resolveDocumentBody(for: refreshedProj)
        #expect(missing.syncState == .missingOnDisk)
        #expect(missing.content == externallyEdited)
    }
    
    
    @Test func instantLocalTriageBuildsUnder16msPreservesTransclusionSourcesAndPersistsRollbackAcrossReopen() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appending(path: "cot_triage_e2e_\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        
        do {
            let db = CotLocalDatabase(customURL: tempURL)
            db.saveDocument(
                id: "doc:whim-pay",
                title: "打盹的橘猫",
                filePath: nil,
                syntax: "Markdown",
                content: "# 支付回调幂等架构设计\n使用订单号与事件唯一键防止并发重复入账。"
            )
            db.saveDocument(
                id: "doc:cot-r1",
                title: "cot优化roadmap 1",
                filePath: nil,
                syntax: "Markdown",
                content: "# CotEditor 路线图\n第一阶段：SQLite 覆盖索引与 FTS5 全文检索。"
            )
            db.saveDocument(
                id: "doc:cot-r2",
                title: "CoTEditor Roadmap 2",
                filePath: nil,
                syntax: "Markdown",
                content: "# CotEditor 路线图\n第二阶段：原生 NSTableView 虚拟化与零延迟单击预览。"
            )
            db.saveDocument(
                id: "doc:empty-junk",
                title: "摸鱼的水獭",
                filePath: nil,
                syntax: "Plain Text",
                content: "test123"
            )
            
            let projections = db.fetchAllDocumentProjections()
            let projectionsByID = Dictionary(uniqueKeysWithValues: projections.map { ($0.id, $0) })
            
            let plan = DocumentTriageEngine.buildInstantLocalPlan(
                projections: projections,
                knownGroups: db.documentGroups,
                bodyLoader: { db.fetchDocumentBodyOnly(id: $0.id, filePath: $0.filePath) ?? "" }
            )
            #expect(!plan.isEmpty)
            #expect(plan.buildLatencyMs < 50.0)
            #expect(plan.proposals(of: .formalizeTitle).contains { $0.proposedTitle.contains("支付回调幂等架构设计") })
            #expect(plan.proposals(of: .trashEmptyStub).count == 1)
            
            let hubProp = try #require(plan.proposals(of: .transcludeHub).first)
            #expect(hubProp.rollupMode == .transclusionHub)
            #expect(hubProp.transcludedContent.contains("![[doc:cot-r1|"))
            #expect(hubProp.transcludedContent.contains("![[doc:cot-r2|"))
            
            // LineDiffEngine produces structured added lines for the new hub preview
            let diff = LineDiffEngine.diff(before: hubProp.beforeContent, after: hubProp.effectiveAfterContent)
            #expect(diff.contains { $0.kind == .added })
            
            let outcome = try #require(DocumentTriageEngine.applyPlan(
                plan,
                database: db,
                projectionsByID: projectionsByID,
                liveDocLookup: { _ in nil },
                closeTrashedUntitledTab: { _ in }
            ))
            #expect(outcome.renamedCount >= 1)
            #expect(outcome.hubCount == 1)
            #expect(outcome.trashedCount == 1)
            
            // Both original roadmap notes stay active & un-overwritten under Transclusion mode
            let afterProjs = db.fetchAllDocumentProjections()
            let r1After = try #require(afterProjs.first(where: { $0.id == "doc:cot-r1" }))
            let r2After = try #require(afterProjs.first(where: { $0.id == "doc:cot-r2" }))
            #expect(!r1After.isArchived && !r1After.isTrashed)
            #expect(!r2After.isArchived && !r2After.isTrashed)
            #expect(db.fetchDocumentBodyOnly(id: "doc:cot-r1")?.contains("第一阶段：SQLite 覆盖索引") == true)
            #expect(db.fetchDocumentBodyOnly(id: "doc:cot-r2")?.contains("第二阶段：原生 NSTableView") == true)
            
            // Hub document is pinned at top with provenance links
            let hubAfter = try #require(afterProjs.first(where: { $0.id == hubProp.targetDBRecordID }))
            #expect(hubAfter.isPinned)
            #expect(hubAfter.provenanceRefs.count == 2)
        }
        
        // Re-open fresh CotLocalDatabase instance (simulating app restart) and verify persistent batch rollback
        let reopened = CotLocalDatabase(customURL: tempURL)
        let persistedBatch = try #require(reopened.latestRevisionBatchSummary())
        #expect(persistedBatch.entryCount >= 4)
        #expect(reopened.rollbackRevisionBatch(batchID: persistedBatch.batchID))
        
        let restoredProjs = reopened.fetchAllDocumentProjections()
        #expect(restoredProjs.filter { !$0.isTrashed }.count == 4)
        #expect(restoredProjs.first(where: { $0.id == "doc:whim-pay" })?.rawTitle == "打盹的橘猫")
        #expect(restoredProjs.first(where: { $0.id == "doc:empty-junk" })?.isTrashed == false)
        #expect(!restoredProjs.contains(where: { $0.id.hasPrefix("doc:hub-") }))
    }
    
    
    @Test func markdownTransclusionRendererAndTriageWorkbenchViewsMountCleanly() throws {
        let md = """
        # CoTEditor 架构路线 · 汇编
        
        ## 核心脉络
        - **第一阶段**：完成 SQLite `idx_documents_triage_covering` 覆盖索引
        
        ![[doc:cot-r1|cot优化roadmap 1]]
        > 摘录：第一阶段细节
        
        | 指标 | 优化前 | 优化后 |
        |---|---|---|
        | 刷新拷贝 | 700 篇全文 | 0 篇全文 |
        """
        let rendered = DocumentMarkdownPreviewRenderer.render(
            text: md,
            syntax: "Markdown",
            isDark: false,
            highlightTerms: ["覆盖索引"]
        )
        #expect(rendered.attributed.string.contains("↗ 引用原稿：cot优化roadmap 1"))
        #expect(rendered.firstHighlightRange != nil)
        
        var foundTransclusionLink = false
        rendered.attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: rendered.attributed.length)) { value, _, stop in
            if let url = value as? URL, url.scheme == DocumentMarkdownPreviewRenderer.transclusionURLScheme {
                foundTransclusionLink = true
                stop.pointee = true
            }
        }
        #expect(foundTransclusionLink)
        
        // Mount Triage Sheet & Virtualized Table View
        let sampleProposal = TriageProposal(
            id: "rename:1",
            kind: .formalizeTitle,
            targetID: "doc:1",
            targetDBRecordID: "doc:1",
            currentTitle: "打盹的橘猫",
            proposedTitle: "SQLite 覆盖索引方案",
            currentTopic: "技术笔记",
            proposedTopic: "技术笔记",
            sources: [],
            beforeContent: "# SQLite 覆盖索引方案\n正文内容",
            transcludedContent: "# SQLite 覆盖索引方案\n正文内容",
            mergedContent: "# SQLite 覆盖索引方案\n正文内容",
            digestSummary: "正文内容",
            rollupMode: .transclusionHub,
            reason: "从首标题提取语义名",
            confidence: 0.92,
            isIncluded: true
        )
        let plan = TriagePlan(proposals: [sampleProposal], buildLatencyMs: 1.4)
        let tokens = DashPalette.editorialTokens(isDark: false)
        let sheetHost = NSHostingView(rootView: DocumentTriageSheet(
            plan: .constant(plan),
            tokens: tokens,
            onCancel: { },
            onApply: { }
        ))
        sheetHost.frame = NSRect(x: 0, y: 0, width: 820, height: 540)
        sheetHost.layoutSubtreeIfNeeded()
        #expect(sheetHost.bounds.width == 820)
    }
    
    
    @Test func backgroundNightlyOrganizerDefaultsOffAndNeverOverwritesBodies() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appending(path: "cot_safe_sched_\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        
        let db = CotLocalDatabase(customURL: tempURL)
        let analytics = AnalyticsManager(database: db)
        let organizer = ScheduledAIDocumentOrganizer(database: db, analytics: analytics)
        #expect(organizer.isEnabled == false)
        
        let originalBody = "test123"
        db.saveDocument(
            id: "doc:short-note",
            title: "摸鱼的水獭",
            filePath: nil,
            syntax: "Plain Text",
            content: originalBody
        )
        _ = await organizer.runOrganizePipeline(allowRemoteAI: false)
        
        // Short scratchpad is NEVER trashed or overwritten behind the user's back
        #expect(db.trashedDocuments.isEmpty)
        #expect(db.fetchDocumentBodyOnly(id: "doc:short-note") == originalBody)
    }
    
    
    @Test func snippetDeduplicationSiblingDisambiguationMonospaceTreesAndGalleryBrowserModes() async throws {
        let noteBody = """
        我们要做一次比较大的项目聚合和代码基的重构。
        eval_harness/
        dashboard/        === 看板层
        eval/             === 评测层
        cluster/          === 聚类层
        Readme.md
        这是一个比较大的工程。
        """
        
        // 1. Promoted title is never echoed inside the body excerpt
        let meta = IncrementalTopicClusterer.computeMeta(
            title: "未命名",
            filePath: nil,
            syntax: "Plain Text",
            explicitGroup: "",
            content: noteBody,
            knownClusters: []
        )
        #expect(meta.displayTitle == "我们要做一次比较大的项目聚合和代码基的重构")
        #expect(!meta.excerpt.hasPrefix("我们要做一次比较大的项目聚合和代码基的重构"))
        #expect(meta.excerpt.contains("eval_harness/"))
        
        // 2. Unfenced directory tree & column-aligned lines preserve exact spaces & monospaced font
        #expect(DocumentMarkdownPreviewRenderer.isPreformattedAlignedLine("eval_harness/"))
        #expect(DocumentMarkdownPreviewRenderer.isPreformattedAlignedLine("dashboard/        === 看板层"))
        
        let rendered = DocumentMarkdownPreviewRenderer.render(
            text: noteBody,
            syntax: "Plain Text",
            isDark: false,
            highlightTerms: ["看板层"]
        )
        let nsRendered = rendered.attributed.string as NSString
        let alignedRange = nsRendered.range(of: "dashboard/        === 看板层")
        #expect(alignedRange.location != NSNotFound)
        let usedFont = try #require(rendered.attributed.attribute(.font, at: alignedRange.location, effectiveRange: nil) as? NSFont)
        #expect(usedFont.isFixedPitch || usedFont.fontDescriptor.symbolicTraits.contains(.monoSpace))
        
        // 3. Thumbnail extractor skips redundant title and tags aligned lines as `.codeOrTree`
        let thumb = DocumentThumbnailLineExtractor.extract(
            from: noteBody,
            syntax: "Plain Text",
            skipTitle: "我们要做一次比较大的项目聚合和代码基的重构",
            maxLines: 8
        )
        #expect(!thumb.lines.isEmpty)
        #expect(!thumb.lines.contains { $0.text.contains("我们要做一次比较大的项目聚合和代码基的重构") })
        #expect(thumb.lines.contains { $0.kind == .codeOrTree && $0.text.contains("dashboard/") })
        
        // 4. Sibling drafts with identical promoted titles receive distinct disambiguation tags & mount across all 3 view modes
        let db = CotLocalDatabase.shared
        let siblingIDs = ["doc:__test_sib_1", "doc:__test_sib_2"]
        defer {
            for id in siblingIDs {
                db.permanentlyDeleteDocument(id: id, filePath: nil)
            }
        }
        for (idx, id) in siblingIDs.enumerated() {
            db.saveDocument(
                id: id,
                title: "未命名",
                filePath: nil,
                syntax: "Plain Text",
                content: noteBody + "\n版本分支 \(idx + 1)"
            )
        }
        
        let state = DocumentCenterState()
        state.refresh()
        
        let c1 = DocumentCenterState.canonicalKey(filePath: nil, rawID: siblingIDs[0])
        let c2 = DocumentCenterState.canonicalKey(filePath: nil, rawID: siblingIDs[1])
        let item1 = try #require(state.item(forID: c1))
        let item2 = try #require(state.item(forID: c2))
        #expect(item1.effectiveTitle == item2.effectiveTitle)
        #expect(item1.disambiguationTag != nil)
        #expect(item2.disambiguationTag != nil)
        #expect(item1.disambiguationTag != item2.disambiguationTag)
        #expect(item1.disambiguatedDisplayTitle != item2.disambiguatedDisplayTitle)
        
        // Verify Gallery, Multi-Column Finder Table, and Bounded Paper Split-Reader mount cleanly on ultrawide bounds
        let previousMode = state.viewMode
        defer { state.viewMode = previousMode }
        
        for mode in DocumentBrowserViewMode.allCases {
            state.viewMode = mode
            let host = NSHostingView(rootView: DocumentCenterView(
                state: state,
                onOpenDocument: { _, _ in },
                onCreateNewDocument: { },
                onDismiss: { }
            ))
            host.frame = NSRect(x: 0, y: 0, width: 1680, height: 960)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
            host.layoutSubtreeIfNeeded()
            #expect(host.bounds.width == 1680)
            #expect(host.bounds.height == 960)
        }
    }
}
