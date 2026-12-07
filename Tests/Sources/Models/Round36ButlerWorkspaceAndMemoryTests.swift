//
//  Round36ButlerWorkspaceAndMemoryTests.swift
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
import Testing
@testable import CotEditor

@Suite(.serialized)
@MainActor
struct Round36ButlerWorkspaceAndMemoryTests {
    
    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "coteditor-round36-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    
    // MARK: 1. Logical Workspaces (Zero Forced Filesystem Path) & CRUD
    
    @Test func logicalWorkspacesWorkWithoutDiskFoldersAndPersistAcrossReload() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "logical-ws.sqlite3"))
        let mem = CotMemoryStore(database: db)
        let manager = CotButlerManager(database: db, memoryStore: mem)
        
        // Initially zero workspaces — never auto-pollutes with OS Desktop/Documents folders
        #expect(manager.availableWorkspaces().isEmpty)
        
        let wsResearch = try #require(manager.createWorkspace(name: "AI 行业研究", startSession: true))
        #expect(wsResearch.isFolderBacked == false)
        #expect(wsResearch.folderPath == nil)
        #expect(manager.activeWorkspaceID == wsResearch.id)
        #expect(manager.activeSession?.workspaceName == "AI 行业研究")
        #expect(manager.activeWorkspacePath == nil)
        
        // Verify prompt acknowledges logical workspace without inventing filesystem paths
        let prompt = manager.buildButlerSystemPrompt(workspacePath: nil, workspaceName: "AI 行业研究")
        #expect(prompt.contains("AI 行业研究"))
        #expect(prompt.contains("逻辑主题工作区"))
        
        // Add a user turn so creating a second workspace spawns a separate session
        db.appendButlerMessage(ButlerChatMessage(
            id: UUID().uuidString,
            sessionID: manager.activeSessionID,
            role: "user",
            content: "梳理一下端侧推理芯片趋势",
            actionsJSON: "[]",
            createdAt: Date()
        ))
        manager.reloadFromDatabase()
        
        let wsLife = try #require(manager.createWorkspace(name: "日常随想", startSession: true))
        #expect(manager.availableWorkspaces().map(\.name) == ["AI 行业研究", "日常随想"])
        #expect(manager.availableWorkspaces().allSatisfy { !$0.isFolderBacked })
        
        // Rename & reorder workspaces
        manager.renameWorkspace(wsResearch.id, to: "深度投研")
        manager.reorderWorkspaces([wsLife.id, wsResearch.id])
        
        let reloaded = CotButlerManager(database: db, memoryStore: mem)
        #expect(reloaded.availableWorkspaces().map(\.name) == ["日常随想", "深度投研"])
        
        // Optional folder link + unlink
        let folder = tempDir.appending(path: "LinkedDocs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reloaded.updateWorkspaceFolder(wsResearch.id, folderPath: folder.path(percentEncoded: false))
        let linkedWS = try #require(reloaded.availableWorkspaces().first(where: { $0.id == wsResearch.id }))
        #expect(linkedWS.isFolderBacked == true)
        #expect(linkedWS.folderPath == folder.standardizedFileURL.path(percentEncoded: false))
        
        reloaded.updateWorkspaceFolder(wsResearch.id, folderPath: nil)
        let unlinkedWS = try #require(reloaded.availableWorkspaces().first(where: { $0.id == wsResearch.id }))
        #expect(unlinkedWS.isFolderBacked == false)
        #expect(unlinkedWS.folderPath == nil)
        
        // Deleting a workspace preserves its sessions safely in General
        let sessionCountBeforeDelete = reloaded.sessions.count
        reloaded.deleteWorkspace(wsResearch.id)
        #expect(reloaded.sessions.count == sessionCountBeforeDelete)
        #expect(reloaded.availableWorkspaces().map(\.id) == [wsLife.id])
    }
    
    
    // MARK: 2. Session Drag-Reordering & Cross-Workspace Grouping
    
    @Test func sessionMoveReordersWithinGroupAndMovesAcrossGroups() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "reorder.sqlite3"))
        let mem = CotMemoryStore(database: db)
        let manager = CotButlerManager(database: db, memoryStore: mem)
        
        let s1 = manager.activeSessionID
        db.appendButlerMessage(ButlerChatMessage(id: UUID().uuidString, sessionID: s1, role: "user", content: "第一条会话", actionsJSON: "[]", createdAt: Date()))
        manager.reloadFromDatabase()
        manager.renameSession(s1, to: "会话 A")
        
        manager.startNewSession()
        let s2 = manager.activeSessionID
        db.appendButlerMessage(ButlerChatMessage(id: UUID().uuidString, sessionID: s2, role: "user", content: "第二条会话", actionsJSON: "[]", createdAt: Date()))
        manager.reloadFromDatabase()
        manager.renameSession(s2, to: "会话 B")
        
        manager.startNewSession()
        let s3 = manager.activeSessionID
        db.appendButlerMessage(ButlerChatMessage(id: UUID().uuidString, sessionID: s3, role: "user", content: "第三条会话", actionsJSON: "[]", createdAt: Date()))
        manager.reloadFromDatabase()
        manager.renameSession(s3, to: "会话 C")
        
        let ws = try #require(manager.createWorkspace(name: "工作项目", startSession: false))
        
        // Reorder within General: [s1, s3, s2]
        manager.moveSession(s1, toWorkspaceID: nil, orderedSessionIDs: [s1, s3, s2], isPinned: false)
        #expect(manager.sessions.map(\.id) == [s1, s3, s2])
        
        // Move s2 into workspace `ws`
        manager.moveSession(s2, toWorkspaceID: ws.id, orderedSessionIDs: [s2], isPinned: false)
        let generalAfterMove = manager.sessions.filter { $0.workspaceID == nil }.map(\.id)
        let wsAfterMove = manager.sessions.filter { $0.workspaceID == ws.id }.map(\.id)
        #expect(generalAfterMove == [s1, s3])
        #expect(wsAfterMove == [s2])
        
        // Move s2 back to General at index 0 as pinned, verify persistence in fresh manager
        manager.moveSession(s2, toWorkspaceID: nil, orderedSessionIDs: [s2, s1, s3], isPinned: true)
        
        let reloaded = CotButlerManager(database: db, memoryStore: mem)
        #expect(reloaded.sessions.map(\.id) == [s2, s1, s3])
        #expect(reloaded.sessions.first?.isPinned == true)
        #expect(reloaded.sessions.first?.workspaceID == nil)
    }
    
    
    // MARK: 3. Unified AI Conversation Logs & Memory Extraction Agent
    
    @Test func aiConversationLogsArchiveAllChannelsAndHydrateNewsHistory() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "logs.sqlite3"))
        let now = Date()
        
        db.appendAIConversationLog(AIConversationLogRecord(
            id: "butler:1",
            channel: "butler",
            sessionID: "sess-1",
            workspaceName: "逻辑工作区",
            botID: "butler",
            role: "user",
            content: "以后请直接给结论，不要客套话",
            createdAt: now,
            memoryExtracted: false
        ))
        db.appendAIConversationLog(AIConversationLogRecord(
            id: "news:1",
            channel: "news",
            sessionID: "news-item-42",
            workspaceName: "NVIDIA 财报简报",
            botID: "readingCompanion",
            role: "user",
            content: "我重点关注算力芯片和港股科技板块",
            createdAt: now.addingTimeInterval(1),
            memoryExtracted: false
        ))
        db.appendAIConversationLog(AIConversationLogRecord(
            id: "news:2",
            channel: "news",
            sessionID: "news-item-42",
            workspaceName: "NVIDIA 财报简报",
            botID: "readingCompanion",
            role: "assistant",
            content: "已为你梳理算力链路的核心指标。",
            createdAt: now.addingTimeInterval(2),
            memoryExtracted: false
        ))
        db.appendAIConversationLog(AIConversationLogRecord(
            id: "action:1",
            channel: "editor_action",
            sessionID: "act-9",
            workspaceName: "周报草稿.md",
            botID: "summarize",
            role: "user",
            content: "总结本周项目推进",
            createdAt: now.addingTimeInterval(3),
            memoryExtracted: false
        ))
        
        #expect(db.countUnextractedAIConversationUserTurns() == 3)
        #expect(db.fetchAIConversationLogs(onlyUnextracted: true, limit: 20).count == 4)
        
        // Verify AIHotNewsService hydrates archived NEWS chat turns on a fresh instance
        let newsService = AIHotNewsService(
            database: db,
            cacheRootDirectory: tempDir.appending(path: "NewsCache", directoryHint: .isDirectory)
        )
        let item = AIHotNewsItem(
            id: "news-item-42",
            title: "NVIDIA 财报简报",
            source: "Tech",
            urlString: "https://example.com/nvda"
        )
        let hydrated = newsService.chatMessages(for: item)
        #expect(hydrated.count == 2)
        #expect(hydrated.first?.role == .user)
        #expect(hydrated.last?.text.contains("算力链路") == true)
    }
    
    
    @Test func memoryExtractionAgentDistillsQualifiedFactsAndMarksLogsExtracted() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "mem-agent.sqlite3"))
        let memStore = CotMemoryStore(database: db)
        let now = Date()
        
        db.appendAIConversationLog(AIConversationLogRecord(
            id: "u1",
            channel: "butler",
            sessionID: "s1",
            workspaceName: "投资研究",
            botID: "butler",
            role: "user",
            content: "记住：我平时主要用 Swift 做 macOS 原生开发，回复尽量直接给关键结论。",
            createdAt: now,
            memoryExtracted: false
        ))
        db.appendAIConversationLog(AIConversationLogRecord(
            id: "u2",
            channel: "news",
            sessionID: "n1",
            workspaceName: "市场观察",
            botID: "readingCompanion",
            role: "user",
            content: "我长期关注半导体与光通信板块，不喜欢看长篇空话。",
            createdAt: now.addingTimeInterval(1),
            memoryExtracted: false
        ))
        
        // Verify heuristic fallback extracts explicit declarations
        let heuristics = CotMemoryExtractionAgent.extractLocalHeuristicMemories(
            from: db.fetchAIConversationLogs(onlyUnextracted: true)
        )
        #expect(!heuristics.isEmpty)
        
        // Verify LLM-backed extraction pipeline parses fenced JSON, filters low confidence, and marks logs extracted
        let agent = CotMemoryExtractionAgent(
            database: db,
            memoryStore: memStore,
            llmRunner: { _, prompt in
                #expect(prompt.contains("Swift"))
                return """
                ```json
                {
                  "memories": [
                    {
                      "dimension": "workflow",
                      "fact_key": "primary_stack_macos_swift",
                      "title": "主力使用 Swift 开发 macOS",
                      "detail": "日常从事 macOS 原生客户端研发",
                      "confidence": 0.91
                    },
                    {
                      "dimension": "writingStyle",
                      "fact_key": "prefer_direct_conclusions",
                      "title": "偏好直接给关键结论",
                      "detail": "不喜欢铺垫和长篇客套话",
                      "confidence": 0.88
                    },
                    {
                      "dimension": "finance",
                      "fact_key": "uncertain_noise",
                      "title": "低置信噪音",
                      "detail": "不应入库",
                      "confidence": 0.42
                    }
                  ]
                }
                ```
                """
            }
        )
        
        let inserted = await agent.analyzePendingConversations(force: true)
        #expect(inserted == 2)
        #expect(memStore.memories.contains(where: { $0.factKey == "primary_stack_macos_swift" && $0.source == "memory_agent" }))
        #expect(memStore.memories.contains(where: { $0.factKey == "prefer_direct_conclusions" }))
        #expect(!memStore.memories.contains(where: { $0.factKey == "uncertain_noise" }))
        #expect(memStore.journal.contains(where: { $0.actorBot == "MemoryAgent" }))
        #expect(db.countUnextractedAIConversationUserTurns() == 0)
        
        // Second run has no pending logs -> returns 0
        let secondRun = await agent.analyzePendingConversations(force: true)
        #expect(secondRun == 0)
    }
    
    
    // MARK: 4. WebUI Bundle Contains Updated Workspace & Drag Handlers
    
    @Test func rebuiltWebUIBundleIncludesLogicalWorkspaceAndMoveSessionHandlers() {
        let html = BeautifulAgentUIBundle.htmlDocument()
        #expect(html.contains("createWorkspace"))
        #expect(html.contains("moveSession"))
        #expect(html.contains("reorderWorkspaces"))
        #expect(html.contains("themePageHex"))
    }


    // MARK: 5. Bot Folder Documents (SOUL.md / MEMORY.md)

    @Test func memoryLinesParseFactsDatesAndSourcesAndSkipNonFacts() {
        let text = """
        # Memory

        One line per fact, newest first. Longer notes go in memory/<topic>.md.

        - 2026-12-07 喜欢短句 · from: butler
        - 独立开发者
        * 常用 Swift
        ## 标题不是事实
        | 表格 | 行 |
        ---
        ```
        - 围栏里的不是事实
        ```
        """
        let facts = BotMemoryLines.parseFacts(text)
        #expect(facts.map(\.text) == ["喜欢短句", "独立开发者", "常用 Swift"])
        #expect(facts[0].date == "2026-12-07")
        #expect(facts[0].source == "butler")
        #expect(facts[1].date == nil)
        #expect(facts[1].source == nil)
        #expect(BotMemoryLines.factKey(" 喜欢   短句 ") == "喜欢 短句")
    }


    @Test func memoryLinesAddEditForgetAndTagKeepEverythingElse() throws {
        let base = "# Memory\n\nOne line per fact, newest first. Longer notes go in memory/<topic>.md.\n\n- 旧事实\n"
        let added = BotMemoryLines.add(fact: "新事实", date: "2026-12-07", to: base)
        #expect(added.contains("- 2026-12-07 新事实"))
        #expect(added.contains("- 旧事实"))

        let addedIndex = try #require(added.range(of: "新事实")?.lowerBound)
        let oldIndex = try #require(added.range(of: "旧事实")?.lowerBound)
        #expect(addedIndex < oldIndex)
        #expect(BotMemoryLines.add(fact: "新事实", date: "2026-12-08", to: added) == added)

        let tagged = BotMemoryLines.tag(before: base, after: added, label: "butler")
        #expect(tagged.contains("- 2026-12-07 新事实 · from: butler"))
        #expect(!tagged.contains("旧事实 · from:"))

        let fact = try #require(BotMemoryLines.parseFacts(tagged).first { $0.text == "新事实" })
        let edited = BotMemoryLines.edit(fact: fact, nextText: "改过的事实", in: tagged)
        #expect(edited.contains("- 2026-12-07 改过的事实 · from: butler"))
        #expect(edited.contains("- 旧事实"))

        let forgotten = BotMemoryLines.forget(fact: fact, in: tagged)
        #expect(!forgotten.contains("新事实"))
        #expect(forgotten.contains("- 旧事实"))
    }


    @Test func memoryLinesChangeApplyAndPutBackRestoreLostFacts() {
        let before = "# Memory\n\n- 甲\n- 乙\n"
        let after = "# Memory\n\n- 甲\n- 丙\n"
        let change = BotMemoryLines.change(before: before, after: after)
        #expect(change.added.map(\.line) == ["- 丙"])
        #expect(change.removed.map(\.line) == ["- 乙"])
        #expect(BotMemoryLines.apply(change, to: before) == after)

        let lost = BotMemoryLines.change(before: after, after: before).added
        let restored = BotMemoryLines.apply(BotMemoryLines.Change(added: lost, removed: []), to: after)
        #expect(BotMemoryLines.factKeys(before).isSubset(of: BotMemoryLines.factKeys(restored)))
        #expect(BotMemoryLines.factKeys(restored).contains("乙"))
        #expect(BotMemoryLines.merge(change, change).added.count == 1)
    }


    @Test func memoryLinesLoadOnlyTheSessionCap() {
        let lines = (1...250).map { "- 事实\($0)" }.joined(separator: "\n")
        let loaded = BotMemoryLines.loadedLines(lines)
        #expect(loaded.lines.count == BotMemoryLines.indexLineCap)
        #expect(loaded.omitted == 50)
        #expect(BotMemoryLines.countLines(lines) == 250)
        #expect(BotMemoryLines.countLines("") == 0)
    }


    @Test func soulStarterHasNoDescriptionUntilTheOwnerWritesOne() {
        #expect(BotSoul.description(BotSoul.starter(name: "总管")) == nil)
        let written = "# 总管\n\n说话直接，先给结论。\n\n## 边界\n- 不替用户发邮件\n"
        #expect(BotSoul.description(written) == "说话直接，先给结论。")
    }


    @Test func memoryStoreSeedsBotFolderAndAdoptsHandEdits() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "bot-docs.sqlite3"))
        let seedStore = CotMemoryStore(database: db)
        seedStore.upsertMemory(dimension: .writingStyle, factKey: "short_sentences", title: "喜欢短句", detail: "正文不超过三行")

        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        let memoryURL = try #require(store.memoryURL(.butler))
        let seeded = try String(contentsOf: memoryURL, encoding: .utf8)
        #expect(seeded.contains(BotMemoryLines.seedIntro))
        #expect(seeded.contains("喜欢短句：正文不超过三行"))
        #expect(seeded.contains(" · from: user_explicit"))
        #expect(store.memories.contains { $0.factKey == "short_sentences" })

        let handWritten = "# Memory\n\nOne line per fact, newest first. Longer notes go in memory/<topic>.md.\n\n- 手写的新事实\n"
        try handWritten.write(to: memoryURL, atomically: true, encoding: .utf8)
        store.reloadBotMemory(.butler)
        #expect(store.memories.contains { $0.title == "手写的新事实" })
        #expect(!store.memories.contains { $0.factKey == "short_sentences" })
    }


    @Test func memoryStoreWritesFactsToFileStampsSourceAndUndoes() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "bot-writes.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        let memoryURL = try #require(store.memoryURL(.butler))

        #expect(store.addFact("第一件事", author: "butler"))
        let text = try String(contentsOf: memoryURL, encoding: .utf8)
        #expect(text.contains("- \(BotMemoryLines.date(Date())) 第一件事 · from: butler"))
        #expect(store.memories.contains { $0.title == "第一件事" && $0.source == "butler" })

        #expect(store.forgetFact("第一件事"))
        #expect(!store.memories.contains { $0.title == "第一件事" })

        #expect(store.undoLastMemoryChange(for: .butler))
        #expect(store.memories.contains { $0.title == "第一件事" })
    }


    @Test func memoryStorePutsBackFactsALostWriteDropped() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "bot-putback.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        let memoryURL = try #require(store.memoryURL(.butler))
        #expect(store.addFact("甲"))
        #expect(store.addFact("乙"))

        let lost = BotMemoryLines.drop(fact: "乙", from: try String(contentsOf: memoryURL, encoding: .utf8)).text
        try lost.write(to: memoryURL, atomically: true, encoding: .utf8)

        #expect(store.putBackLostFacts(for: .butler))
        let restored = try String(contentsOf: memoryURL, encoding: .utf8)
        #expect(BotMemoryLines.factKeys(restored).contains("乙"))
    }


    @Test func memoryStoreSoulSeedsFromPersonaAndSettingsWritesLandInTheFile() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "bot-soul.sqlite3"))
        db.aiPersona = "说话直接，先给结论。"
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))

        #expect(store.soulDescription(.butler) == "说话直接，先给结论。")

        store.writeSoul("改成：先讲风险再给方案。", for: .butler)
        #expect(store.soulDescription(.butler) == "改成：先讲风险再给方案。")
        #expect(try #require(store.soul(.butler)).hasPrefix("# "))
    }


    @Test func memoryPromptLoadsOnlyTheSessionCapAndNotesTheRest() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "bot-cap.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        let memoryURL = try #require(store.memoryURL(.butler))
        let lines = (1...250).map { "- 事实\($0)" }.joined(separator: "\n")
        try lines.write(to: memoryURL, atomically: true, encoding: .utf8)

        let prompt = try #require(store.memoryPrompt(.butler))
        #expect(prompt.contains("- 事实200"))
        #expect(!prompt.contains("- 事实201"))
        #expect(prompt.contains("50 more lines stay in MEMORY.md."))
    }


    // MARK: 6. Every Bot Owns Its SOUL.md / MEMORY.md

    @Test func everyBotSeedsItsOwnSoulAndMemoryFromItsCurrentPersona() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "per-bot.sqlite3"))
        db.aiPersona = "全局人设：先给结论。"
        let botStore = AIBotStore(database: db)
        var translate = botStore.config(for: .translate)
        translate.customPersona = "翻译官自己的口吻。"
        botStore.updateConfig(translate, for: .translate)

        let store = CotMemoryStore(
            database: db,
            agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory),
            botStore: botStore
        )
        store.upsertMemory(dimension: .writingStyle, factKey: "butler_fact", title: "总管的事实", detail: "")

        store.ensureBotWorkspace(.translate)
        store.ensureBotWorkspace(.summarize)

        #expect(store.soulDescription(.translate) == "翻译官自己的口吻。")
        #expect(store.soulDescription(.summarize) == "全局人设：先给结论。")

        // A bot's own MEMORY.md starts from the seed document: another bot's SQLite facts never leak into it.
        let translateMemory = try String(contentsOf: try #require(store.memoryURL(.translate)), encoding: .utf8)
        #expect(translateMemory == BotMemoryLines.seedDocument)
        let butlerMemory = try String(contentsOf: try #require(store.memoryURL(.butler)), encoding: .utf8)
        #expect(butlerMemory.contains("总管的事实"))

        let notesDir = try #require(store.topicNotesDirectoryURL(.translate)).path(percentEncoded: false)
        #expect(FileManager.default.fileExists(atPath: notesDir))
    }


    @Test func eachBotPromptUsesItsOwnSoulAndMemoryFile() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "per-bot-prompt.sqlite3"))
        db.aiPersona = "全局人设：先给结论。"
        let botStore = AIBotStore(database: db)
        var translate = botStore.config(for: .translate)
        translate.customPersona = "翻译官自己的口吻。"
        botStore.updateConfig(translate, for: .translate)

        let store = CotMemoryStore(
            database: db,
            agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory),
            botStore: botStore
        )
        store.ensureBotWorkspace(.translate)
        store.ensureBotWorkspace(.summarize)
        #expect(store.addFact("翻译官的私事", for: .translate, author: "translate"))
        #expect(store.addFact("提炼师的私事", for: .summarize, author: "summarize"))

        let translateContext = store.compiledKYCContext(botID: .translate)
        #expect(translateContext.contains("翻译官的私事"))
        #expect(!translateContext.contains("提炼师的私事"))

        let manager = CotButlerManager(database: db, memoryStore: store)
        let prompt = manager.buildDelegatedBotSystemPrompt(for: .translate, workspacePath: nil)
        #expect(prompt.contains("翻译官自己的口吻。"))
        #expect(prompt.contains("翻译官的私事"))
        #expect(!prompt.contains("提炼师的私事"))
        #expect(!prompt.contains("全局人设：先给结论。"))
    }


    @Test func globalPersonaChangeOnlyCoversBotsWithoutTheirOwnPersona() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "global-persona.sqlite3"))
        db.aiPersona = "旧全局人设。"
        let botStore = AIBotStore(database: db)
        var translate = botStore.config(for: .translate)
        translate.customPersona = "翻译官自己的口吻。"
        botStore.updateConfig(translate, for: .translate)

        let store = CotMemoryStore(
            database: db,
            agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory),
            botStore: botStore
        )
        store.ensureBotWorkspace(.translate)
        store.ensureBotWorkspace(.summarize)
        store.writeSoul("总管手写的 soul。", for: .butler)

        let manager = CotButlerManager(database: db, memoryStore: store)
        manager.applyGlobalPersonaToAllBots("新全局人设。", clearPerBotOverrides: true, botStore: botStore)

        #expect(db.aiPersona == "新全局人设。")
        #expect(store.soulDescription(.summarize) == "新全局人设。")
        // A bot with a persona of its own keeps its soul, and clearing the override never erases the file.
        #expect(botStore.config(for: .translate).customPersona.isEmpty)
        #expect(store.soulDescription(.translate) == "翻译官自己的口吻。")
        // Butler's file keeps its existing global-persona path.
        #expect(store.soulDescription(.butler) == "总管手写的 soul。")
    }


    @Test func topicNotesStayInsideTheBotsOwnMemoryFolder() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let notesDir = tempDir.appending(path: "agents/translate/memory", directoryHint: .isDirectory)
        let plain = try #require(BotTopicNotes.fileURL(topic: " 投资框架 ", in: notesDir))
        #expect(plain.lastPathComponent == "投资框架.md")
        #expect(plain.path.hasPrefix(notesDir.standardizedFileURL.path + "/"))

        let nested = try #require(BotTopicNotes.fileURL(topic: "projects/alpha.md", in: notesDir))
        #expect(nested.lastPathComponent == "alpha.md")
        #expect(nested.path.hasPrefix(notesDir.standardizedFileURL.path + "/"))

        for refused in ["../escape.md", "a/../../escape.md", "/etc/passwd", "~/notes.md", "", "   ", "..", "./x.md", "a\\b.md", "a//b.md"] {
            #expect(BotTopicNotes.fileURL(topic: refused, in: notesDir) == nil)
        }
        #expect(BotTopicNotes.maxFileBytes == 256 * 1024)

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "notes.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        store.ensureBotWorkspace(.translate)

        let noteURL = try #require(store.topicNoteURL(.translate, topic: "投资框架"))
        try "框架笔记".write(to: noteURL, atomically: true, encoding: .utf8)
        #expect(try String(contentsOf: noteURL, encoding: .utf8) == "框架笔记")
        #expect(store.topicNoteURL(.translate, topic: "../../butler/MEMORY.md") == nil)
        #expect(store.topicNoteURL(.butler, topic: "投资框架")?.path != noteURL.path)
    }


    @Test func onlyButlersMemoryEntersTheSqliteIndex() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "index.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        store.ensureBotWorkspace(.translate)
        store.ensureBotWorkspace(.summarize)

        #expect(store.addFact("翻译官的私事", for: .translate, author: "translate"))
        #expect(!store.memories.contains { $0.title == "翻译官的私事" })
        let translateMemory = try String(contentsOf: try #require(store.memoryURL(.translate)), encoding: .utf8)
        #expect(translateMemory.contains("翻译官的私事"))

        let handWritten = "# Memory\n\nOne line per fact, newest first. Longer notes go in memory/<topic>.md.\n\n- 提炼师手写的私事\n"
        try handWritten.write(to: try #require(store.memoryURL(.summarize)), atomically: true, encoding: .utf8)
        store.reloadBotMemory(.summarize)
        #expect(!store.memories.contains { $0.title == "提炼师手写的私事" })

        // Butler keeps its SQLite index, history and undo.
        #expect(store.addFact("总管的公事", author: "butler"))
        #expect(store.memories.contains { $0.title == "总管的公事" })
        #expect(store.undoLastMemoryChange(for: .butler))
        #expect(!store.memories.contains { $0.title == "总管的公事" })
    }


    @Test func cotToolsExposeTopicNoteToolsConfinedToTheBotsFolder() {
        #expect(PiCotToolsExtension.toolNames.contains("read_topic_note"))
        #expect(PiCotToolsExtension.toolNames.contains("write_topic_note"))

        let source = PiCotToolsExtension.source
        #expect(source.contains("name: \"read_topic_note\""))
        #expect(source.contains("name: \"write_topic_note\""))
        #expect(source.contains("TOPIC_NOTE_MAX_BYTES"))
        #expect(source.contains("-bot.txt"))
        #expect(source.contains("已拒绝"))
        // `--tools` narrowing must keep listing every registered tool.
        #expect(source.components(separatedBy: "pi.registerTool({").count - 1 == PiCotToolsExtension.toolNames.count)
    }


    // MARK: 7. Memory History List & Handwritten SOUL.md

    @Test func memoryHistoryListsNewestFirstAndFlagsOnlyTheUndoableRow() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "history-list.sqlite3"))
        db.appendBotMemoryHistory(botID: "butler", author: "owner", beforeText: "a", afterText: "b", addedCount: 1, removedCount: 0)
        db.appendBotMemoryHistory(botID: "translate", author: "translate", beforeText: "x", afterText: "y", addedCount: 1, removedCount: 0)
        db.appendBotMemoryHistory(botID: "butler", author: "butler", beforeText: "b", afterText: "c", addedCount: 2, removedCount: 1)

        // Newest first, one bot only, and the limit takes the newest rows.
        let rows = db.botMemoryHistory(botID: "butler")
        #expect(rows.map(\.author) == ["butler", "owner"])
        #expect(rows.map(\.addedCount) == [2, 1])
        #expect(db.botMemoryHistory(botID: "butler", limit: 1).map(\.author) == ["butler"])
        #expect(db.botMemoryHistory(botID: "summarize").isEmpty)

        // Any input order comes back newest first; only the newest open row whose result is on disk can be undone.
        let listed = BotMemoryHistory.rows(Array(rows.reversed()), currentText: "c")
        #expect(listed.map(\.id) == rows.map(\.id))
        #expect(listed.map(\.canUndo) == [true, false])
        #expect(BotMemoryHistory.rows(rows, currentText: "b").map(\.canUndo) == [false, false])
        #expect(BotMemoryHistory.rows(rows, currentText: nil).map(\.canUndo) == [false, false])

        // No recorded change, no row: the list never draws a placeholder one.
        #expect(BotMemoryHistory.rows([], currentText: "c").isEmpty)

        // An undone row stays in the list, marked, and the next older open row becomes the undoable one.
        db.markBotMemoryHistoryUndone(id: rows[0].id)
        let afterUndo = db.botMemoryHistory(botID: "butler")
        #expect(afterUndo.first?.undoneAt != nil)
        #expect(BotMemoryHistory.rows(afterUndo, currentText: "b").map(\.canUndo) == [false, true])
        #expect(BotMemoryHistory.rows(afterUndo, currentText: "c").map(\.canUndo) == [false, false])
    }


    @Test func memoryStoreHistoryRowsFollowTheFileAndUndoMarksTheRow() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "history-store.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        let memoryURL = try #require(store.memoryURL(.butler))

        // Nothing recorded yet: no rows at all.
        #expect(store.memoryHistoryRows(for: .butler).isEmpty)
        #expect(store.memoryHistoryRows(for: .translate).isEmpty)

        #expect(store.addFact("第一件事", author: "butler"))
        #expect(store.addFact("第二件事", author: "owner"))

        let rows = store.memoryHistoryRows(for: .butler)
        #expect(rows.count == 2)
        #expect(rows.map(\.author) == ["owner", "butler"])
        #expect(rows.map(\.addedCount) == [1, 1])
        #expect(rows.map(\.canUndo) == [true, false])
        #expect(rows.allSatisfy({ $0.undoneAt == nil }))

        // Undo marks the row it restored; the undo itself is the newest row and is the next one undoable.
        #expect(store.undoLastMemoryChange(for: .butler))
        let afterFirstUndo = try String(contentsOf: memoryURL, encoding: .utf8)
        #expect(!afterFirstUndo.contains("第二件事"))
        let undone = store.memoryHistoryRows(for: .butler)
        #expect(undone.count == 3)
        #expect(undone.map(\.author) == ["undo", "owner", "butler"])
        #expect(undone.map(\.canUndo) == [true, false, false])
        #expect(undone[1].undoneAt != nil)
        #expect(undone[2].undoneAt == nil)

        // Undoing again flips that undo back and marks it too: an undone row is never undone twice.
        #expect(store.undoLastMemoryChange(for: .butler))
        let afterSecondUndo = try String(contentsOf: memoryURL, encoding: .utf8)
        #expect(afterSecondUndo.contains("第二件事"))
        let twice = store.memoryHistoryRows(for: .butler)
        #expect(twice.map(\.author) == ["undo", "undo", "owner", "butler"])
        #expect(twice.map { $0.undoneAt != nil } == [false, true, true, false])
        #expect(twice.map(\.canUndo) == [true, false, false, false])

        // A change the file has moved past cannot be undone, and stays un-marked.
        try "# Memory\n\n- 手写覆盖\n".write(to: memoryURL, atomically: true, encoding: .utf8)
        #expect(!store.undoLastMemoryChange(for: .butler))
        #expect(db.latestBotMemoryHistory(botID: "butler")?.undoneAt == nil)
    }


    @Test func handwrittenSoulSurvivesGlobalPersonaChange() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "handwritten-soul.sqlite3"))
        db.aiPersona = "旧全局人设。"
        let botStore = AIBotStore(database: db)
        let store = CotMemoryStore(
            database: db,
            agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory),
            botStore: botStore
        )
        store.ensureBotWorkspace(.summarize)
        #expect(!store.hasHandwrittenSoul(.summarize))

        // No custom persona in settings, but the owner rewrote the seeded file by hand.
        let soulURL = try #require(store.soulURL(.summarize))
        try "# 提炼师\n\n我手写的口吻。\n".write(to: soulURL, atomically: true, encoding: .utf8)
        #expect(store.hasHandwrittenSoul(.summarize))
        #expect(botStore.config(for: .summarize).customPersona.isEmpty)

        let manager = CotButlerManager(database: db, memoryStore: store)
        manager.applyGlobalPersonaToAllBots("新全局人设。", clearPerBotOverrides: true, botStore: botStore)

        #expect(db.aiPersona == "新全局人设。")
        #expect(store.soulDescription(.summarize) == "我手写的口吻。")
    }


    @Test func appWrittenSoulStaysOverwritableAndUnrecordedSoulIsProtected() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "app-soul.sqlite3"))
        db.aiPersona = "旧全局人设。"
        let botStore = AIBotStore(database: db)
        let agents = tempDir.appending(path: "agents", directoryHint: .isDirectory)
        let store = CotMemoryStore(database: db, agentsDirectoryURL: agents, botStore: botStore)
        store.ensureBotWorkspace(.summarize)

        // A file the app never recorded (an older version's soul) counts as the bot's own and is kept.
        let unrecorded = agents.appending(path: "explain/SOUL.md")
        try FileManager.default.createDirectory(at: unrecorded.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# 讲解师\n\n老版本留下的 soul。\n".write(to: unrecorded, atomically: true, encoding: .utf8)
        #expect(store.hasHandwrittenSoul(.explain))

        // Two app writes in a row: the second still overwrites the first, because the app wrote both.
        store.writeSoul("第一次写入。", for: .summarize)
        store.writeSoul("第二次写入。", for: .summarize)
        #expect(store.soulDescription(.summarize) == "第二次写入。")
        #expect(!store.hasHandwrittenSoul(.summarize))

        store.applyGlobalPersonaToBots("新全局人设。")
        #expect(store.soulDescription(.summarize) == "新全局人设。")
        #expect(store.soulDescription(.explain) == "老版本留下的 soul。")

        store.applyGlobalPersonaToBots("再改一次。")
        #expect(store.soulDescription(.summarize) == "再改一次。")
        #expect(store.soulDescription(.explain) == "老版本留下的 soul。")
    }


    // MARK: 8. Conservative Nightly MEMORY.md Tidy-up

    @Test func memoryTidyDropsOnlyProvablyDuplicateFactLines() throws {
        // Nothing redundant: an untouched file comes back as `nil`.
        #expect(BotMemoryTidy.tidied("# Memory\n\n- 喜欢短句\n- 独立开发者\n") == nil)
        #expect(BotMemoryTidy.tidied("") == nil)
        #expect(BotMemoryTidy.tidied("   \n\n") == nil)
        #expect(BotMemoryTidy.tidied(BotMemoryLines.seedDocument) == nil)

        // The very same line twice keeps one copy, in place.
        let exact = "# Memory\n\n- 喜欢短句\n- 独立开发者\n- 喜欢短句\n"
        #expect(BotMemoryTidy.tidied(exact) == "# Memory\n\n- 喜欢短句\n- 独立开发者\n")

        // Same words once case, spacing and one trailing full stop are set aside: the newest date survives.
        let similar = "# Memory\n\n- 2026-12-01 喜欢短句\n- 2026-12-05 喜欢短句。\n"
        #expect(BotMemoryTidy.tidied(similar) == "# Memory\n\n- 2026-12-05 喜欢短句。\n")
        #expect(BotMemoryTidy.tidied("# Memory\n\n- Prefers Swift\n- prefers  swift.\n") == "# Memory\n\n- Prefers Swift\n")

        // Headings, table rows and everything inside a code fence stay byte for byte.
        let mixed = """
        # Memory

        - 喜欢短句
        - 喜欢短句。
        - 独立开发者

        ## 重复的标题
        ## 重复的标题

        ```
        - 独立开发者
        ```

        | 表格 | 行 |
        | 表格 | 行 |
        """
        let tidied = try #require(BotMemoryTidy.tidied(mixed))
        #expect(tidied.components(separatedBy: "喜欢短句").count - 1 == 1)
        #expect(tidied.components(separatedBy: "独立开发者").count - 1 == 2)
        #expect(tidied.components(separatedBy: "重复的标题").count - 1 == 2)
        #expect(tidied.components(separatedBy: "| 表格 | 行 |").count - 1 == 2)

        // Not provably the same fact: the whole file is left alone.
        let conflicting = "# Memory\n\n- 喜欢短句 · from: butler\n- 喜欢短句 · from: memory_agent\n"
        #expect(BotMemoryTidy.tidied(conflicting) == nil)
        #expect(BotMemoryTidy.tidied("# Memory\n\n- 喜欢短句\n- 不喜欢短句\n") == nil)
        #expect(BotMemoryTidy.tidied("# Memory\n\n- 喜欢 短句\n- 喜欢短句\n") == nil)
    }


    @Test func memoryTidyPlannerRunsOnlyAtNightWhenIdle() throws {
        let calendar = Calendar.current
        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 3, minute: 30)))
        let before = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 2, minute: 30)))
        #expect(BotMemoryTidyPlanner.dayKey(for: night, calendar: calendar) == "2026-12-07")

        var signals = BotMemoryTidyPlanner.Signals(
            isEnabled: true,
            hasNewConversation: true,
            isBusy: false,
            lastRunDayKey: nil,
            memoryModifiedAt: nil
        )
        #expect(BotMemoryTidyPlanner.shouldRun(now: night, signals: signals, calendar: calendar))

        // Before 3 a.m.
        #expect(!BotMemoryTidyPlanner.shouldRun(now: before, signals: signals, calendar: calendar))

        // The switch is off.
        signals.isEnabled = false
        #expect(!BotMemoryTidyPlanner.shouldRun(now: night, signals: signals, calendar: calendar))
        signals.isEnabled = true

        // No new conversation since the last tidy-up.
        signals.hasNewConversation = false
        #expect(!BotMemoryTidyPlanner.shouldRun(now: night, signals: signals, calendar: calendar))
        signals.hasNewConversation = true

        // A turn in flight or a question still waiting for an answer.
        signals.isBusy = true
        #expect(!BotMemoryTidyPlanner.shouldRun(now: night, signals: signals, calendar: calendar))
        signals.isBusy = false

        // Already ran tonight.
        signals.lastRunDayKey = BotMemoryTidyPlanner.dayKey(for: night, calendar: calendar)
        #expect(!BotMemoryTidyPlanner.shouldRun(now: night, signals: signals, calendar: calendar))
        signals.lastRunDayKey = nil

        // The file was written a minute ago.
        signals.memoryModifiedAt = night.addingTimeInterval(-60)
        #expect(!BotMemoryTidyPlanner.shouldRun(now: night, signals: signals, calendar: calendar))
        signals.memoryModifiedAt = night.addingTimeInterval(-3600)
        #expect(BotMemoryTidyPlanner.shouldRun(now: night, signals: signals, calendar: calendar))
    }


    @Test func memoryStoreTidyRecordsAnUndoableStepAndKeepsTheRecord() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "tidy-store.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        let memoryURL = try #require(store.memoryURL(.butler))

        let duplicated = "# Memory\n\n- 2026-12-01 喜欢短句 · from: butler\n- 2026-12-05 喜欢短句 · from: butler\n- 独立开发者\n"
        try duplicated.write(to: memoryURL, atomically: true, encoding: .utf8)
        store.reloadBotMemory(.butler)

        #expect(store.tidyBotMemory(for: .butler))
        let tidied = try String(contentsOf: memoryURL, encoding: .utf8)
        #expect(tidied == "# Memory\n\n- 2026-12-05 喜欢短句 · from: butler\n- 独立开发者\n")
        // A second pass has nothing left to prove redundant.
        #expect(!store.tidyBotMemory(for: .butler))

        // The step is recorded under the tidy-up's own author and is the one the list can undo.
        let rows = store.memoryHistoryRows(for: .butler)
        #expect(rows.map(\.author) == [BotMemoryTidy.author])
        #expect(rows.map(\.canUndo) == [true])
        #expect(rows.map(\.addedCount) == [0])
        #expect(rows.map(\.removedCount) == [0])

        // The tidy-up went through the record, so nothing counts as a lost write.
        #expect(!store.putBackLostFacts(for: .butler))

        #expect(store.undoLastMemoryChange(for: .butler))
        #expect(try String(contentsOf: memoryURL, encoding: .utf8) == duplicated)
    }


    @Test func memoryTidyServiceRunsOnceANightAndItsSwitchPersists() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "tidy-service.sqlite3"))
        let store = CotMemoryStore(database: db, agentsDirectoryURL: tempDir.appending(path: "agents", directoryHint: .isDirectory))
        let butler = CotButlerManager(database: db, memoryStore: store)
        let memoryURL = try #require(store.memoryURL(.butler))

        let duplicated = "# Memory\n\n- 喜欢短句\n- 喜欢短句\n"
        try duplicated.write(to: memoryURL, atomically: true, encoding: .utf8)
        store.reloadBotMemory(.butler)

        let calendar = Calendar.current
        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 3, minute: 30)))
        db.appendAIConversationLog(AIConversationLogRecord(
            id: "u1",
            channel: "butler",
            sessionID: "s1",
            workspaceName: "投资研究",
            botID: "butler",
            role: "user",
            content: "记住：我喜欢短句",
            createdAt: night,
            memoryExtracted: false
        ))
        try FileManager.default.setAttributes(
            [.modificationDate: night.addingTimeInterval(-3600)],
            ofItemAtPath: memoryURL.path
        )

        // On by default, and off persists across instances.
        let service = BotMemoryTidyService(database: db, memoryStore: store, butler: butler, busy: { false })
        #expect(service.isEnabled)
        service.isEnabled = false
        #expect(!BotMemoryTidyService(database: db, memoryStore: store, butler: butler).isEnabled)
        #expect(service.runIfDue(now: night).isEmpty)
        #expect(try String(contentsOf: memoryURL, encoding: .utf8) == duplicated)

        // A busy app leaves the file alone.
        service.isEnabled = true
        let busy = BotMemoryTidyService(database: db, memoryStore: store, butler: butler, busy: { true })
        #expect(busy.isEnabled)
        #expect(busy.runIfDue(now: night).isEmpty)
        #expect(try String(contentsOf: memoryURL, encoding: .utf8) == duplicated)

        // Idle at night: butler's file is tidied, a bot without a `MEMORY.md` is skipped, and tonight is done.
        #expect(service.runIfDue(now: night) == [.butler])
        #expect(try String(contentsOf: memoryURL, encoding: .utf8) == "# Memory\n\n- 喜欢短句\n")
        #expect(db.string(forKey: CotLocalDatabase.ConfigKey.memoryTidyUpLastDayKey) == "2026-12-07")
        #expect(service.runIfDue(now: night).isEmpty)
    }
}
