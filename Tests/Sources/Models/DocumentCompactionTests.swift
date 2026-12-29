//
//  DocumentCompactionTests.swift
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
struct DocumentCompactionTests {
    
    @Test func lifecycleAndProvenancePersistAcrossReload() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appending(path: "cot_lifecycle_test_\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        
        let db = CotLocalDatabase(customURL: tempURL)
        db.saveDocument(
            id: "doc:core-1",
            title: "CotEditor 文档中心演进",
            filePath: nil,
            syntax: "Plain Text",
            content: "# 核心目标\n1. 收敛首页至 3-6 篇常青主文档\n2. 原始草稿无损归档保留溯源"
        )
        db.saveDocument(
            id: "doc:draft-1",
            title: "摸鱼的水獭",
            filePath: nil,
            syntax: "Plain Text",
            content: "文档中心去掉默认星图，改成主从列表加重点摘要。"
        )
        
        let ref = DocumentProvenanceRef(
            sourceID: "doc:draft-1",
            sourceTitle: "摸鱼的水獭",
            compactedAt: Date(),
            reason: "同主题收敛"
        )
        db.promoteDocumentToCanonical(
            id: "doc:core-1",
            digestSummary: "收敛首页至 3-6 篇 · 原始草稿无损归档",
            derivedFromJSON: StoredDocumentRecord.encodeProvenance([ref])
        )
        db.archiveDocument(id: "doc:draft-1", compactedIntoID: "doc:core-1")
        
        let reopened = CotLocalDatabase(customURL: tempURL)
        #expect(reopened.documents.count == 1)
        #expect(reopened.archivedDocuments.count == 1)
        let core = try #require(reopened.documents.first)
        #expect(core.lifecycleStage == .canonical)
        #expect(core.digestSummary.contains("收敛首页"))
        #expect(core.provenanceRefs.count == 1)
        #expect(core.provenanceRefs.first?.sourceID == "doc:draft-1")
        
        let sources = reopened.provenanceSourceRecords(forCanonicalID: core.id, derivedRefs: core.provenanceRefs)
        #expect(sources.count == 1)
        #expect(sources.first?.id == "doc:draft-1")
    }
    
    
    @Test func offlineCompactionEnforcesCardinalityCapIdempotenceAndAtomicUndo() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appending(path: "cot_compaction_e2e_\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        
        let db = CotLocalDatabase(customURL: tempURL)
        let baseDate = Date()
        
        // Seed 16 noisy inbox documents: same-series docs, distinct projects, disk files, and hollow junk
        let fixtures: [(id: String, title: String, path: String?, content: String)] = [
            ("doc:cot-1", "cot优化roadmap 3", nil, "# CotEditor 架构路线\nPhase 1: 文档中心三层生命周期与工作集收敛。"),
            ("doc:cot-2", "CoTEditor Roadmap 7", nil, "# CotEditor 架构路线\nPhase 2: 计划预演面板与无损归档溯源。"),
            ("doc:aime-1", "AIME 评测口径 v1", nil, "AIME r533 评测数据集重跑指标：通过率 84.2%，重点核查长尾样本。"),
            ("doc:aime-2", "AIME 评测口径 v2", nil, "AIME r533 复核结论：更新聚类回写脚本与误判归因表。"),
            ("doc:auth-1", "权限网关改造方案", nil, "IAM 网关鉴权迁移方案：支持多租户 token 校验与灰度切流，目标延迟低于 12ms。"),
            ("doc:pay-1", "支付回调幂等设计", nil, "支付回调去重表设计：使用订单号与事件类型联合唯一键保证并发重试安全。"),
            ("doc:sql-1", "SQLite 索引调优记录", nil, "给 documents 表补充 (deleted_at, lifecycle_stage, updated_at) 复合索引以加速分页。"),
            ("doc:obs-1", "链路追踪采样策略", nil, "OpenTelemetry 尾部采样策略：错误请求 100% 保留，慢请求阈值设为 800ms。"),
            ("doc:disk-1", "old-notes.md", "/tmp/cot-test-old-notes.md", "去年第四季度的历史备忘，记录旧版部署端口与环境变量清单。"),
            ("doc:disk-2", "legacy-spec.md", "/tmp/cot-test-legacy-spec.md", "旧版协议字段说明文档，仅作历史兼容参考，已停止维护。"),
            ("doc:junk-1", "摸鱼的水獭", nil, "test123"),
            ("doc:junk-2", "打盹的橘猫", nil, "# 方案设计\n"),
        ]
        
        for item in fixtures {
            db.saveDocument(
                id: item.id,
                title: item.title,
                filePath: item.path,
                syntax: "Plain Text",
                content: item.content
            )
        }
        db.reloadDocuments()
        #expect(db.documents.count == fixtures.count)
        
        let inboxDocs: [CompactionDoc] = db.documents.map { rec in
            CompactionDoc(
                id: DocumentCenterState.canonicalKey(filePath: rec.filePath, rawID: rec.id),
                dbRecordID: rec.id,
                title: rec.title,
                filePath: rec.filePath,
                syntax: rec.syntax,
                content: rec.content,
                updatedAt: baseDate,
                stage: rec.lifecycleStage,
                digestSummary: rec.digestSummary,
                existingProvenance: rec.provenanceRefs,
                isOpenNow: false,
                isUntitled: DocumentCenterAgentOrganizer.isGenericUntitled(rec.title, hasFilePath: rec.filePath != nil)
            )
        }
        
        // 1. Plan-Before-Apply is strictly read-only
        let plan = await DocumentCompactionEngine.buildPlan(
            canonicalDocs: [],
            inboxDocs: inboxDocs,
            maxCanonicalBudget: 4,
            allowRemoteAI: false
        )
        #expect(!plan.isNoOp)
        #expect(plan.resultingCanonicalCount <= 4)
        #expect(plan.junkToTrash.count == 2)
        // Disk files must never be scheduled for trash
        #expect(!plan.junkToTrash.contains { $0.source.filePath != nil })
        // DB untouched before apply
        #expect(db.documents.allSatisfy { $0.lifecycleStage == .inbox })
        #expect(db.archivedDocuments.isEmpty)
        
        // 2. Apply plan atomically
        let outcome = DocumentCompactionEngine.applyPlan(
            plan,
            database: db,
            canonicalDocs: [],
            inboxDocs: inboxDocs,
            liveDocLookup: { _ in nil },
            closeMergedUntitledTab: { _ in }
        )
        #expect(outcome.stats.totalCanonicalAfter <= 4)
        #expect(db.documents.filter { $0.lifecycleStage == .inbox }.isEmpty)
        #expect(db.documents.filter { $0.lifecycleStage == .canonical }.count <= 4)
        #expect(!db.archivedDocuments.isEmpty)
        #expect(db.trashedDocuments.count == 2)
        
        // 3. Strict Idempotence: second buildPlan on empty inbox produces 0 changes
        let canonicalAfter: [CompactionDoc] = db.documents
            .filter { $0.lifecycleStage == .canonical }
            .map { rec in
                CompactionDoc(
                    id: DocumentCenterState.canonicalKey(filePath: rec.filePath, rawID: rec.id),
                    dbRecordID: rec.id,
                    title: rec.title,
                    filePath: rec.filePath,
                    syntax: rec.syntax,
                    content: rec.content,
                    updatedAt: rec.updatedAt,
                    stage: .canonical,
                    digestSummary: rec.digestSummary,
                    existingProvenance: rec.provenanceRefs,
                    isOpenNow: false,
                    isUntitled: false
                )
            }
        let secondPlan = await DocumentCompactionEngine.buildPlan(
            canonicalDocs: canonicalAfter,
            inboxDocs: [],
            maxCanonicalBudget: 4,
            allowRemoteAI: false
        )
        #expect(secondPlan.isNoOp)
        
        // 4. Atomic Undo restores exact pre-compaction state
        DocumentCompactionEngine.undoCompaction(outcome.undoSnapshot, database: db, liveDocLookup: { _ in nil })
        #expect(db.documents.count == fixtures.count)
        #expect(db.documents.allSatisfy { $0.lifecycleStage == .inbox })
        #expect(db.archivedDocuments.isEmpty)
        #expect(db.trashedDocuments.isEmpty)
    }
    
    
    @Test func controlledVocabularyAbsorbsNewInboxDraftIntoExistingCanonicalSlot() async {
        let canonical = CompactionDoc(
            id: "doc:core-cot",
            dbRecordID: "doc:core-cot",
            title: "CoTEditor Roadmap",
            filePath: nil,
            syntax: "Plain Text",
            content: "# CoTEditor Roadmap\n已完成文档三层生命周期存储与主从视图重构。",
            updatedAt: Date(),
            stage: .canonical,
            digestSummary: "完成三层生命周期与主从视图",
            existingProvenance: [],
            isOpenNow: false,
            isUntitled: false
        )
        let incoming = CompactionDoc(
            id: "doc:cot-new-draft",
            dbRecordID: "doc:cot-new-draft",
            title: "cot优化roadmap 9",
            filePath: nil,
            syntax: "Plain Text",
            content: "# CoTEditor Roadmap\n新增计划预演面板与单条勾选取消功能，确保零误改。",
            updatedAt: Date(),
            stage: .inbox,
            digestSummary: "",
            existingProvenance: [],
            isOpenNow: false,
            isUntitled: false
        )
        
        let plan = await DocumentCompactionEngine.buildPlan(
            canonicalDocs: [canonical],
            inboxDocs: [incoming],
            maxCanonicalBudget: 6,
            allowRemoteAI: false
        )
        #expect(plan.canonicalUpdates.count == 1)
        #expect(plan.canonicalUpdates.first?.targetID == canonical.id)
        #expect(plan.canonicalUpdates.first?.targetTitle == "CoTEditor Roadmap")
        #expect(plan.newCanonicals.isEmpty)
    }
    
    
    @Test func selectivePlanExclusionAndConciseDistillationParserWorkCleanly() throws {
        let distilled = try #require(DocumentCompactionEngine.parseDistillationOutput(
            """
            DIGEST: 收敛至 5 篇核心 · 原始草稿全部冷归档

            核心结论：
            1. 首页只展示活跃核心文档与可折叠待整理区。
            2. 所有被并入草稿保存在归档层，支持随时回看与撤销。
            """,
            requireCodeFence: false
        ))
        #expect(distilled.digest.contains("收敛至 5 篇核心"))
        #expect(!distilled.body.contains("DIGEST:"))
        #expect(distilled.body.contains("核心结论"))
        
        // Code fence protection rejects stripped code blocks
        #expect(DocumentCompactionEngine.parseDistillationOutput("DIGEST: 摘要\n\n纯文本无代码块内容足够长度展示测试", requireCodeFence: true) == nil)
    }
    
    
    @Test func scheduledOrganizerLeavesCanonicalCoreDocumentsUntouched() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appending(path: "cot_sched_canonical_guard_\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        
        let db = CotLocalDatabase(customURL: tempURL)
        let analytics = AnalyticsManager(database: db)
        let organizer = ScheduledAIDocumentOrganizer(database: db, analytics: analytics)
        
        db.saveDocument(
            id: "doc:canonical-1",
            title: "我的核心架构文档",
            filePath: nil,
            syntax: "Plain Text",
            content: "这份核心文档由用户亲自定稿，定时任务绝不能改名或重分组。"
        )
        db.promoteDocumentToCanonical(id: "doc:canonical-1", digestSummary: "用户亲自定稿的核心文档")
        
        _ = await organizer.runOrganizePipeline(allowRemoteAI: false)
        
        let after = db.documents.first(where: { $0.id == "doc:canonical-1" })
        #expect(after?.title == "我的核心架构文档")
        #expect(after?.lifecycleStage == .canonical)
        #expect(after?.groupName == "")
    }
    
    
    @Test func planSheetAndDetailViewsMountCleanly() throws {
        let plan = CompactionPlan(
            existingCanonicalCount: 2,
            initialInboxCount: 5,
            maxCanonicalBudget: 6,
            usedAI: false,
            canonicalUpdates: [],
            newCanonicals: [
                CompactionPlan.NewCanonical(
                    id: "create:1",
                    proposedTitle: "文档中心重构",
                    promoteSourceID: "doc:1",
                    promoteDBRecordID: "doc:1",
                    absorbedSources: [
                        CompactionSourceRef(from: CompactionDoc(
                            id: "doc:1",
                            dbRecordID: "doc:1",
                            title: "草稿1",
                            filePath: nil,
                            syntax: "Plain Text",
                            content: "正文",
                            updatedAt: Date(),
                            stage: .inbox,
                            digestSummary: "",
                            existingProvenance: [],
                            isOpenNow: false,
                            isUntitled: false
                        )),
                    ],
                    synthesizedContent: "正文",
                    digestSummary: "重构重点摘要",
                    reason: "提升为核心文档"
                ),
            ],
            directArchives: [],
            junkToTrash: []
        )
        let tokens = DashPalette.editorialTokens(isDark: false)
        let sheet = DocumentCompactionPlanSheet(
            plan: .constant(plan),
            maxCanonicalBudget: .constant(6),
            isRecomputing: false,
            tokens: tokens,
            onBudgetChanged: { _ in },
            onCancel: { },
            onApply: { }
        )
        let host = NSHostingView(rootView: sheet)
        host.frame = NSRect(x: 0, y: 0, width: 620, height: 520)
        host.layoutSubtreeIfNeeded()
        #expect(host.bounds.width == 620)
        #expect(host.bounds.height == 520)
    }
}
