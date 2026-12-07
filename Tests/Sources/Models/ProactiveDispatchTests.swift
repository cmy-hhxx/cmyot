//
//  ProactiveDispatchTests.swift
//
//  Tests
//

import Foundation
import Testing
@testable import CotEditor

@Suite(.serialized)
@MainActor
struct ProactiveDispatchTests {
    
    private func makeThursdayAfternoon() -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 11
        comps.day = 26 // Thursday
        comps.hour = 15
        comps.minute = 0
        comps.second = 0
        return Calendar.current.date(from: comps) ?? Date()
    }
    
    
    @Test func dndWrapAroundAndSameDayIntervals() {
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 23, start: 23, end: 8) == true)
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 0, start: 23, end: 8) == true)
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 7, start: 23, end: 8) == true)
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 8, start: 23, end: 8) == false)
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 15, start: 23, end: 8) == false)
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 22, start: 23, end: 8) == false)
        
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 13, start: 13, end: 15) == true)
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 15, start: 13, end: 15) == false)
        #expect(ProactiveDispatchPlanner.isWithinDND(hour: 12, start: 12, end: 12) == false)
    }
    
    
    @Test func levelLimitsAndLedgerRollover() {
        #expect(ProactiveDispatchPlanner.limits(for: .off) == (0, 0))
        #expect(ProactiveDispatchPlanner.limits(for: .restrained) == (1, 4 * 3600))
        #expect(ProactiveDispatchPlanner.limits(for: .active) == (3, 90 * 60))
        
        let day1 = self.makeThursdayAfternoon()
        let day2 = Calendar.current.date(byAdding: .day, value: 1, to: day1)!
        
        var ledger = ProactiveCooldownLedger()
        #expect(ProactiveDispatchPlanner.canSend(botID: "butler", level: .restrained, ledger: ledger, now: day1))
        ledger = ProactiveDispatchPlanner.recordingSend(ledger, botID: "butler", now: day1)
        
        // Same day restrained -> blocked (1/day cap & 4h cooldown)
        #expect(!ProactiveDispatchPlanner.canSend(botID: "butler", level: .restrained, ledger: ledger, now: day1.addingTimeInterval(3600)))
        // Next day after 4h -> allowed via rollover
        #expect(ProactiveDispatchPlanner.canSend(botID: "butler", level: .restrained, ledger: ledger, now: day2))
    }
    
    
    @Test func customBotDefaultsToOffAndDoesNotDispatch() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotProactiveCustom-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        
        let db = CotLocalDatabase(customURL: dir.appending(path: "custom.sqlite3"))
        let botStore = AIBotStore(database: db)
        let custom = botStore.createCustomBot(name: "研究猿", personaPrompt: "帮我读论文")
        #expect(custom.proactiveLevel == .off)
        
        let butler = CotButlerManager(database: db)
        let journal = ProactiveDailyJournalService(database: db)
        let service = CotProactiveDispatchService(
            database: db,
            butler: butler,
            botStore: botStore,
            journalService: journal,
            now: { self.makeThursdayAfternoon() }
        )
        let delivered = await service.tick(manual: false, onlyBotID: custom.id)
        #expect(delivered.isEmpty)
    }
    
    
    @Test func weeklyReportSignalDeliversDMWithUnreadAndRespectsCooldownAndToggle() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotProactiveDispatch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        
        let db = CotLocalDatabase(customURL: dir.appending(path: "dispatch.sqlite3"))
        db.appendWeeklyReportFragment("完成设置精简与迁移归档模块")
        
        let butler = CotButlerManager(database: db)
        let botStore = AIBotStore(database: db)
        let journal = ProactiveDailyJournalService(database: db)
        var currentNow = self.makeThursdayAfternoon()
        
        let service = CotProactiveDispatchService(
            database: db,
            butler: butler,
            botStore: botStore,
            journalService: journal,
            now: { currentNow }
        )
        
        let firstRun = await service.tick(manual: false, onlyBotID: AIBotID.weeklyReport.rawValue)
        #expect(firstRun == [AIBotID.weeklyReport.rawValue])
        
        let weeklyDM = butler.sessions.first(where: { $0.botID == AIBotID.weeklyReport.rawValue })
        #expect(weeklyDM != nil)
        #expect(weeklyDM?.unreadCount == 1)
        
        // Immediate second tick blocked by cooldown/daily cap
        currentNow = currentNow.addingTimeInterval(600)
        let secondRun = await service.tick(manual: false, onlyBotID: AIBotID.weeklyReport.rawValue)
        #expect(secondRun.isEmpty)
        
        // Global disabled blocks automatic tick, but manual bypasses and sends to Butler
        db.set("false", forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled)
        let disabledRun = await service.tick(manual: false)
        #expect(disabledRun.isEmpty)
        
        let manualRun = await service.tick(manual: true, onlyBotID: AIBotID.butler.rawValue)
        #expect(manualRun == [AIBotID.butler.rawValue])
    }
    
    
    @MainActor
    @Test func autonomousAgentPatrolExecutesConcreteWorkAndDeliversReport() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutonomousPatrol-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        
        let db = CotLocalDatabase(customURL: dir.appending(path: "autonomous.sqlite3"))
        db.appendWeeklyReportFragment("完成了导出体积压缩与主动智能体架构升级")
        let butler = CotButlerManager(database: db)
        let botStore = AIBotStore(database: db)
        let engine = CotAutonomousAgentEngine(database: db)
        
        let missions = AutonomousMissionPlanner.selectMissions(
            eligibleBotIDs: [AIBotID.butler.rawValue, AIBotID.weeklyReport.rawValue],
            weeklyFragmentCount: 1,
            ungroupedDocCount: 0,
            unextractedTurnCount: 0,
            unreadNewsCount: 0,
            manual: false
        )
        #expect(missions.contains(where: { $0.botID == AIBotID.weeklyReport.rawValue }))
        #expect(missions.contains(where: { $0.botID == AIBotID.butler.rawValue }))
        
        let reports = await engine.runProactivePatrol(
            manual: true,
            onlyBotID: AIBotID.weeklyReport.rawValue,
            botStore: botStore,
            butlerManager: butler
        )
        #expect(reports.count == 1)
        #expect(!reports[0].deliverables.isEmpty)
        #expect(!db.fetchRecentAutonomousTasks(limit: 10).isEmpty)
        
        let weeklyDM = butler.sessions.first(where: { $0.botID == AIBotID.weeklyReport.rawValue })
        #expect(weeklyDM != nil)
        let msgs = db.fetchButlerMessages(sessionID: weeklyDM?.id ?? "")
        let lastMeta = CotButlerManager.decodeMetadata(from: msgs.last?.actionsJSON ?? "")
        #expect(lastMeta.workReport?.deliverables.count == reports[0].deliverables.count)
    }
    
    
    @MainActor
    @Test func subordinateBotsLogToBotBoardWithoutDirectUserDMInterruption() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotSubordinateHierarchy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        
        let db = CotLocalDatabase(customURL: dir.appending(path: "hierarchy.sqlite3"))
        let butler = CotButlerManager(database: db)
        let botStore = AIBotStore(database: db)
        let engine = CotAutonomousAgentEngine(database: db)
        
        let reports = await engine.runProactivePatrol(
            manual: true,
            onlyBotID: AIBotID.organizeAndMerge.rawValue,
            botStore: botStore,
            butlerManager: butler
        )
        #expect(reports.count == 1)
        // Logged to Bot 看板 (`autonomous_agent_tasks`), but never pushes unsolicited DM into user's inbox.
        #expect(db.fetchRecentAutonomousTasks(limit: 10).contains(where: { $0.botID == AIBotID.organizeAndMerge.rawValue }))
        #expect(!butler.sessions.contains(where: { $0.botID == AIBotID.organizeAndMerge.rawValue }))
    }


    // MARK: - M1 Briefing Cards


    @Test func synthesizedTipsCarryStructuredBriefingCards() throws {
        let now = self.makeThursdayAfternoon()

        let actionSignals = ProactiveJournalSignals(
            butlerName: "曜",
            todayChars: 1280,
            writingStreakDays: 3,
            activeDocTitle: "架构方案.md",
            watchlist: [],
            quotes: [:],
            unreadPodcasts: [],
            recentNews: [],
            memories: [],
            pendingActions: [
                DocumentActionPrediction(
                    id: "act-1",
                    action: "**整理本周发布清单**",
                    reason: "发布前要确认清单",
                    sourceDocumentTitle: "架构方案.md",
                    sourceDocumentID: "doc-1",
                    urgency: "高"
                ),
            ]
        )
        let actionTip = try #require(ProactiveJournalComposer.synthesizeNextTip(signals: actionSignals, seenKeys: [], now: now))
        #expect(actionTip.category == "待办提醒")
        let actionCard = try #require(actionTip.briefing)
        #expect(actionCard.headline == "整理本周发布清单")
        #expect(actionCard.urgency == "high")
        #expect(actionCard.sourceTitle == "架构方案.md")
        #expect(actionCard.sourceDocumentID == "doc-1")
        #expect(actionCard.body.contains("发布前要确认清单"))
        #expect(actionCard.actions.map(\.kind) == ["follow", "later", "done"])
        #expect(actionCard.dedupKey == actionTip.dedupKey)
        // The journal entry itself stays plain text; only the IM card carries structure.
        #expect(!actionTip.entryText.contains("#"))
        #expect(!actionTip.entryText.contains("*"))

        let marketSignals = ProactiveJournalSignals(
            butlerName: "曜",
            todayChars: 0,
            writingStreakDays: 0,
            activeDocTitle: nil,
            watchlist: [
                WatchlistStockRecord(
                    instrumentID: "600519",
                    namespace: "cn",
                    symbol: "600519",
                    name: "贵州茅台",
                    eastmoneySecID: "1.600519",
                    tencentCode: "sh600519",
                    sortOrder: 0,
                    thesisNote: "",
                    alertUpPrice: nil,
                    alertDownPrice: nil,
                    lastPrice: 1712.5,
                    lastChangePct: 2.31,
                    addedBy: "user",
                    createdAt: now,
                    updatedAt: now
                ),
            ],
            quotes: [:],
            unreadPodcasts: [],
            recentNews: [],
            memories: [],
            pendingActions: []
        )
        let marketTip = try #require(ProactiveJournalComposer.synthesizeNextTip(signals: marketSignals, seenKeys: [], now: now))
        #expect(marketTip.category == "行情速览")
        let marketCard = try #require(marketTip.briefing)
        #expect(marketCard.headline.isEmpty)
        #expect(marketCard.quotes.count == 1)
        #expect(marketCard.quotes[0].price == "1,712.50")
        #expect(marketCard.quotes[0].change == "+2.31%")
        #expect(marketCard.quotes[0].isUp)
        #expect(marketCard.actions.map(\.kind) == ["board", "note"])

        let checkInSignals = ProactiveJournalSignals(
            butlerName: "曜",
            todayChars: 0,
            writingStreakDays: 0,
            activeDocTitle: nil,
            watchlist: [],
            quotes: [:],
            unreadPodcasts: [],
            recentNews: [],
            memories: [],
            pendingActions: []
        )
        let checkInTip = try #require(ProactiveJournalComposer.synthesizeNextTip(signals: checkInSignals, seenKeys: [], now: now))
        #expect(checkInTip.category == "总管随记")
        let checkInCard = try #require(checkInTip.briefing)
        #expect(checkInCard.dedupKey?.hasPrefix("checkin:") == true)
        #expect(checkInCard.actions.map(\.kind) == ["report", "note"])
    }


    @Test func dailyReportBriefingSplitsLeadSentenceAndCountsProgress() {
        let briefing = ButlerDailyReportComposer.briefing(
            digest: "今天推进了一大步，但有一个结论要先收回。内部评测接口已经跑通。",
            botReports: [("评测 bot", "跑通了内部评测接口")],
            pendingActions: [
                DocumentActionPrediction(
                    id: "act-1",
                    action: "重写配对方式",
                    reason: "",
                    sourceDocumentTitle: "bench筛选",
                    sourceDocumentID: nil,
                    urgency: "高"
                ),
            ],
            now: Date(),
            dayKey: "2026-12-06"
        )
        #expect(briefing.headline == "今天推进了一大步，但有一个结论要先收回。")
        #expect(briefing.body == "内部评测接口已经跑通。")
        #expect(briefing.checklist.count == 2)
        #expect(briefing.progress?.done == 1)
        #expect(briefing.progress?.total == 2)
        #expect(briefing.dedupKey == "daily-report:2026-12-06")
        #expect(briefing.actions.map(\.kind) == ["report", "note"])
    }


    @Test func briefingMetadataRoundTripsAndLegacyJSONStillDecodes() {
        let briefing = ButlerBriefingPayload(
            category: "待办提醒",
            headline: "抽检 LLM 拦截样本",
            body: "建议先用 15 分钟跑完 dry-run 抽检。",
            urgency: "high",
            sourceTitle: "bench筛选",
            sourceDocumentID: "doc-1",
            actions: [ButlerBriefingAction(id: "done", title: "完成", kind: "done")],
            createdAtMs: 1_700_000_000_000,
            dedupKey: "action:抽检 LLM 拦截样本"
        )
        let encoded = CotButlerManager.encodeMetadata(ButlerMessageMetadata(briefing: briefing))
        let decoded = CotButlerManager.decodeMetadata(from: encoded)
        #expect(decoded.briefing == briefing)

        // Legacy `[AppliedActionReceipt]` arrays must keep decoding without a briefing.
        let legacy = CotButlerManager.encodeMetadata(ButlerMessageMetadata(
            receipts: [AppliedActionReceipt(symbolName: "doc.text", summary: "新建文档")]
        ))
        #expect(CotButlerManager.decodeMetadata(from: legacy).briefing == nil)
        #expect(CotButlerManager.decodeMetadata(from: "[]").briefing == nil)
    }


    @Test func briefingTriagePersistsAndSuppressesReproposal() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotBriefingTriage-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "triage.sqlite3"))
        let service = ProactiveDailyJournalService(database: db)
        let now = Date()
        let signals = ProactiveJournalSignals(
            butlerName: "曜",
            todayChars: 0,
            writingStreakDays: 0,
            activeDocTitle: nil,
            watchlist: [],
            quotes: [:],
            unreadPodcasts: [],
            recentNews: [],
            memories: [],
            pendingActions: [
                DocumentActionPrediction(
                    id: "act-1",
                    action: "整理本周发布清单",
                    reason: "",
                    sourceDocumentTitle: "架构方案.md",
                    sourceDocumentID: nil,
                    urgency: "高"
                ),
            ]
        )

        let first = try #require(await service.recordProactiveNote(
            signals: signals,
            now: now,
            allowRemoteAI: false,
            showFloatingTip: false
        ))
        #expect(first.category == "待办提醒")
        #expect(service.resolveTip(dedupKey: first.dedupKey, resolution: "done", now: now))
        #expect(service.triage(forDedupKey: first.dedupKey)?.resolution == "done")
        #expect(!service.resolveTip(dedupKey: first.dedupKey, resolution: "unknown", now: now))

        // Triage lives in the database, so a fresh service instance still sees the resolved state.
        let reloaded = ProactiveDailyJournalService(database: db)
        #expect(reloaded.triage(forDedupKey: first.dedupKey)?.resolution == "done")

        // A resolved follow-up is not proposed again.
        let second = try #require(await service.recordProactiveNote(
            signals: signals,
            now: now.addingTimeInterval(600),
            allowRemoteAI: false,
            showFloatingTip: false
        ))
        #expect(second.dedupKey != first.dedupKey)
        #expect(second.category != "待办提醒")
    }


    private func butlerBriefings(butler: CotButlerManager, db: CotLocalDatabase) -> [ButlerBriefingPayload] {
        guard let session = butler.sessions.first(where: { $0.botID == AIBotID.butler.rawValue }) else { return [] }
        return db.fetchButlerMessages(sessionID: session.id)
            .compactMap { CotButlerManager.decodeMetadata(from: $0.actionsJSON).briefing }
    }


    @Test func signalDrivenTickDeliversButlerBriefingCardWithinFiveSeconds() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotBriefingSignal-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "signal.sqlite3"))
        let butler = CotButlerManager(database: db)
        let botStore = AIBotStore(database: db)
        let journal = ProactiveDailyJournalService(database: db)
        let service = CotProactiveDispatchService(
            database: db,
            butler: butler,
            botStore: botStore,
            journalService: journal,
            now: { self.makeThursdayAfternoon() }
        )
        service.installSignalObservers()
        defer { service.stop() }

        // The Butler DM session may already exist, so wait for a card-carrying message instead of the session.
        #expect(self.butlerBriefings(butler: butler, db: db).isEmpty)

        let clock = ContinuousClock()
        let started = clock.now
        NotificationCenter.default.post(name: Document.DidUpdateChangeMessage.name, object: nil)

        var cards: [ButlerBriefingPayload] = []
        while cards.isEmpty, started.duration(to: clock.now) < .seconds(5) {
            cards = self.butlerBriefings(butler: butler, db: db)
            if cards.isEmpty {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        let elapsed = started.duration(to: clock.now)
        let briefing = try #require(cards.last)
        #expect(elapsed <= .seconds(5))
        #expect(briefing.category == "总管随记")
        #expect(briefing.dedupKey?.hasPrefix("checkin:") == true)
    }


    @Test func webUIBundleShipsBriefingCardAndKeepsLegacyGuards() {
        let webHTML = BeautifulAgentUIBundle.htmlDocument()
        #expect(webHTML.contains("briefingAction"))
        #expect(webHTML.contains("bf-card"))
        #expect(!webHTML.contains("dismissProactiveCard"))
    }


    // MARK: - M3 Needs you


    @Test func generatedPiExtensionRegistersBlockingAskUserTool() {
        let source = PiCotToolsExtension.source
        #expect(source.contains(#"name: "ask_user""#))
        // Scope the assertions to the `ask_user` block; other tools legitimately use timeouts.
        let askUserBlock = source.components(separatedBy: #"name: "ask_user""#).last ?? ""
        #expect(askUserBlock.contains("ctx.ui.select"))
        #expect(askUserBlock.contains("ctx.ui.input"))
        // No agent-side timeout: the question must stay pending until the user answers or skips.
        #expect(!askUserBlock.contains("timeout:"))
    }


    @Test func needsYouMetadataRoundTripsAndLegacyJSONStillDecodes() {
        let payload = ButlerNeedsYouPayload(
            requestID: "req-1",
            question: "保留锋利感还是改克制？",
            options: ["保留锋利感", "改克制"],
            method: "select",
            createdAtMs: 1_700_000_000_000
        )
        let encoded = CotButlerManager.encodeMetadata(ButlerMessageMetadata(needsYou: payload))
        let decoded = CotButlerManager.decodeMetadata(from: encoded)
        #expect(decoded.needsYou == payload)
        #expect(CotButlerManager.decodeMetadata(from: "[]").needsYou == nil)
    }


    @Test func needsYouCardIsRecordedAndExpiresWhenAnswerCannotBeDelivered() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotNeedsYou-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "needsyou.sqlite3"))
        let butler = CotButlerManager(database: db)
        butler.startNewSession()
        let sessionID = butler.activeSessionID
        #expect(!sessionID.isEmpty)

        let request = PiExtensionUIRequest(
            id: "req-1",
            channel: .butler,
            method: "select",
            question: "保留锋利感还是改克制？",
            options: ["保留锋利感", "改克制"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_000_000
        )
        butler.recordNeedsYouRequest(request, sessionID: sessionID)
        #expect(butler.needsYouState(for: "req-1")?.status == "pending")
        #expect(butler.pendingNeedsYouPayloads().map(\.requestID) == ["req-1"])

        let messages = db.fetchButlerMessages(sessionID: sessionID)
        let meta = CotButlerManager.decodeMetadata(from: messages.last?.actionsJSON ?? "")
        #expect(meta.needsYou?.question == "保留锋利感还是改克制？")
        #expect(meta.needsYou?.options == ["保留锋利感", "改克制"])

        // No Pi daemon in tests, so the answer cannot be delivered: the card must expire instead of hanging.
        await butler.answerNeedsYou(requestID: "req-1", value: "改克制", cancelled: false)
        #expect(butler.needsYouState(for: "req-1")?.status == "expired")
        #expect(butler.pendingNeedsYouPayloads().isEmpty)

        // A resolved question ignores further answers.
        await butler.answerNeedsYou(requestID: "req-1", value: "保留锋利感", cancelled: false)
        #expect(butler.needsYouState(for: "req-1")?.status == "expired")
    }


    @Test func slotQualifiedNeedsYouQuestionJoinsTheSameQueueAndExpiresWhenUndeliverable() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotNeedsYouSlot-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "needsyou-slot.sqlite3"))
        let butler = CotButlerManager(database: db)
        butler.startNewSession()
        let sessionID = butler.activeSessionID
        #expect(!sessionID.isEmpty)

        // Two daemons may assign the same raw dialog id; the slot-qualified host id keeps them apart in one queue.
        let mainRequest = PiExtensionUIRequest(
            id: "ext-1",
            channel: .butler,
            method: "select",
            question: "主内核的提问？",
            options: ["A", "B"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_000_000
        )
        let slotRequest = PiExtensionUIRequest(
            id: "ext-1#slot2",
            channel: .butler,
            method: "select",
            question: "槽位内核的提问？",
            options: ["C", "D"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_001_000
        )
        butler.recordNeedsYouRequest(mainRequest, sessionID: sessionID)
        butler.recordNeedsYouRequest(slotRequest, sessionID: sessionID)

        #expect(butler.needsYouState(for: "ext-1")?.status == "pending")
        #expect(butler.needsYouState(for: "ext-1#slot2")?.status == "pending")
        #expect(Set(butler.pendingNeedsYouPayloads().map(\.requestID)) == ["ext-1", "ext-1#slot2"])

        // Both cards are persisted into the same session, each under its own request id.
        let messages = db.fetchButlerMessages(sessionID: sessionID)
        let ids = messages.compactMap { CotButlerManager.decodeMetadata(from: $0.actionsJSON ?? "").needsYou?.requestID }
        #expect(ids.contains("ext-1"))
        #expect(ids.contains("ext-1#slot2"))

        // Answering the slot question resolves only that card; an undeliverable answer expires it instead of hanging.
        await butler.answerNeedsYou(requestID: "ext-1#slot2", value: "C", cancelled: false)
        #expect(butler.needsYouState(for: "ext-1#slot2")?.status == "expired")
        #expect(butler.needsYouState(for: "ext-1")?.status == "pending")
        #expect(butler.pendingNeedsYouPayloads().map(\.requestID) == ["ext-1"])

        await butler.answerNeedsYou(requestID: "ext-1", value: "A", cancelled: false)
        #expect(butler.needsYouState(for: "ext-1")?.status == "expired")
        #expect(butler.pendingNeedsYouPayloads().isEmpty)
    }


    @Test func needsYouAskerRoundTripsAndLegacyPayloadWithoutItStillDecodes() {
        let payload = ButlerNeedsYouPayload(
            requestID: "req-asker",
            question: "要不要我直接改文档？",
            options: ["改", "先别"],
            method: "select",
            createdAtMs: 1_700_000_000_000,
            askerBotID: AIBotID.weeklyReport.rawValue,
            askerName: "周报搭档",
            askerSlot: 2
        )
        let encoded = CotButlerManager.encodeMetadata(ButlerMessageMetadata(needsYou: payload))
        let decoded = CotButlerManager.decodeMetadata(from: encoded)
        #expect(decoded.needsYou == payload)
        #expect(decoded.needsYou?.askerBotID == AIBotID.weeklyReport.rawValue)
        #expect(decoded.needsYou?.askerName == "周报搭档")
        #expect(decoded.needsYou?.askerSlot == 2)

        // A card persisted before the asker fields existed still decodes, and simply carries no asker.
        let legacy = #"{"needsYou":{"requestID":"req-legacy","question":"旧卡片","options":["A","B"],"method":"select","createdAtMs":1}}"#
        let legacyDecoded = CotButlerManager.decodeMetadata(from: legacy)
        #expect(legacyDecoded.needsYou?.requestID == "req-legacy")
        #expect(legacyDecoded.needsYou?.options == ["A", "B"])
        #expect(legacyDecoded.needsYou?.askerBotID == nil)
        #expect(legacyDecoded.needsYou?.askerName == nil)
        #expect(legacyDecoded.needsYou?.askerSlot == nil)
        #expect(CotButlerManager.decodeMetadata(from: "[]").needsYou == nil)
    }


    @Test func needsYouCardCarriesItsAskerIntoTheQueueAndPersistsIt() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotNeedsYouAsker-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "needsyou-asker.sqlite3"))
        let butler = CotButlerManager(database: db)
        butler.startNewSession()
        let sessionID = butler.activeSessionID
        #expect(!sessionID.isEmpty)

        let meetingRequest = PiExtensionUIRequest(
            id: "ext-2#slot2",
            channel: .butler,
            method: "select",
            question: "要不要我直接改文档？",
            options: ["改", "先别"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_002_000
        )
        butler.recordNeedsYouRequest(
            meetingRequest,
            sessionID: sessionID,
            askerBotID: AIBotID.weeklyReport.rawValue,
            askerName: "周报搭档",
            askerSlot: 2
        )
        let butlerRequest = PiExtensionUIRequest(
            id: "ext-3",
            channel: .butler,
            method: "select",
            question: "总管自己的提问？",
            options: ["A", "B"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_001_000
        )
        butler.recordNeedsYouRequest(butlerRequest, sessionID: sessionID)

        let pending = butler.pendingNeedsYouPayloads()
        let meetingCard = pending.first { $0.requestID == "ext-2#slot2" }
        #expect(meetingCard?.askerName == "周报搭档")
        #expect(meetingCard?.askerBotID == AIBotID.weeklyReport.rawValue)
        #expect(meetingCard?.askerSlot == 2)
        // The butler's own question stays untagged, so its card shows no asker.
        #expect(pending.first { $0.requestID == "ext-3" }?.askerName == nil)

        let messages = db.fetchButlerMessages(sessionID: sessionID)
        let persisted = messages.compactMap { CotButlerManager.decodeMetadata(from: $0.actionsJSON ?? "").needsYou }
        #expect(persisted.first { $0.requestID == "ext-2#slot2" }?.askerName == "周报搭档")
        #expect(persisted.first { $0.requestID == "ext-2#slot2" }?.askerSlot == 2)
    }


    @Test func webUIBundleRendersTheNeedsYouAskerAndKeepsForbiddenItemsOut() {
        let webHTML = BeautifulAgentUIBundle.htmlDocument()
        #expect(webHTML.contains("bf-ask-by"))
        #expect(webHTML.contains("askerName"))
        #expect(webHTML.contains("askerSlot"))

        // Hard bundle constraints must survive the rebuild.
        #expect(!webHTML.contains("dismissProactiveCard"))
        #expect(!webHTML.contains("已连接 Pi 内核"))
        #expect(!webHTML.contains("M12 2l2.4 7.2"))
        for emoji in ["✨", "🚀", "🎉", "🤖"] {
            #expect(!webHTML.contains(emoji))
        }
        #expect(webHTML.contains("requestAnimationFrame"))
        #expect(webHTML.contains("backgroundWorkers"))
        #expect(webHTML.contains("showEffort:!1"))
    }


    @Test func webUIBundleShipsNeedsYouCardAndButlerHome() {
        let webHTML = BeautifulAgentUIBundle.htmlDocument()
        #expect(webHTML.contains("needsYouAnswer"))
        #expect(webHTML.contains("bf-ask-q"))
        #expect(webHTML.contains("homeNeedsYou"))
        #expect(webHTML.contains("bf-lede"))
    }


    @Test func butlerTabRequestReachesPanelsThatAppearLater() {
        BeautifulAgentWebController.resetButlerTabRouting()
        defer { BeautifulAgentWebController.resetButlerTabRouting() }

        let now = Date()
        BeautifulAgentWebController.requestButlerTab("home", now: now)
        let panel = BeautifulAgentWebController()
        panel.registerAsButlerPanel(now: now.addingTimeInterval(0.5))
        #expect(panel.queuedTabSelection == "home")
    }


    @Test func staleButlerTabRequestIsDropped() {
        BeautifulAgentWebController.resetButlerTabRouting()
        defer { BeautifulAgentWebController.resetButlerTabRouting() }

        let now = Date()
        BeautifulAgentWebController.requestButlerTab("home", now: now)
        let panel = BeautifulAgentWebController()
        panel.registerAsButlerPanel(now: now.addingTimeInterval(30))
        #expect(panel.queuedTabSelection == nil)
    }


    @Test func liveButlerPanelsReceiveTabRequestImmediately() {
        BeautifulAgentWebController.resetButlerTabRouting()
        defer { BeautifulAgentWebController.resetButlerTabRouting() }

        let docked = BeautifulAgentWebController()
        let floating = BeautifulAgentWebController()
        docked.registerAsButlerPanel()
        floating.registerAsButlerPanel()
        BeautifulAgentWebController.requestButlerTab("board")
        #expect(docked.queuedTabSelection == "board")
        #expect(floating.queuedTabSelection == "board")
    }


    @Test func webUIBundleShipsSidebarTabBridge() {
        let webHTML = BeautifulAgentUIBundle.htmlDocument()
        #expect(webHTML.contains("selectTab"))
    }


    // MARK: Needs-you answers go through the injected harness handle

    /// Records the dialog answers one stub session received; never spawns a process.
    private actor RecordingHarnessSession: AgentHarnessSession {

        struct Answer: Sendable {
            var requestID: String
            var value: String?
            var cancelled: Bool
        }

        private var stored: [Answer] = []
        private let delivers: Bool

        init(delivers: Bool) {
            self.delivers = delivers
        }

        var answers: [Answer] { self.stored }

        func runTurn(
            _ request: PiRPCTurnRequest,
            onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
        ) async throws -> PiAgentRunResult {
            PiAgentRunResult(text: "", thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }

        func abort(channel: PiAgentChannel) async {}
        func abort(channel: PiAgentChannel, slot: Int) async {}
        func resetSession(channel: PiAgentChannel, forceAbort: Bool) async {}
        func resetSession(channel: PiAgentChannel, slot: Int, forceAbort: Bool) async {}
        func shutdownAll() async {}
        func hasWarmDaemon(channel: PiAgentChannel) async -> Bool { false }
        func hasWarmDaemon(channel: PiAgentChannel, slot: Int) async -> Bool { false }

        func respondToExtensionUI(
            requestID: String,
            value: String?,
            confirmed: Bool?,
            cancelled: Bool
        ) async -> Bool {
            self.stored.append(Answer(requestID: requestID, value: value, cancelled: cancelled))
            return self.delivers
        }
    }


    @Test func answerNeedsYouRoutesThroughTheInjectedHarnessHandle() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotNeedsYouHandle-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "needsyou-handle.sqlite3"))
        let butler = CotButlerManager(database: db)
        butler.startNewSession()
        let sessionID = butler.activeSessionID

        let request = PiExtensionUIRequest(
            id: "handle-1",
            channel: .butler,
            method: "select",
            question: "走句柄吗？",
            options: ["是", "否"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_000_000
        )
        butler.recordNeedsYouRequest(request, sessionID: sessionID)

        // A handle that delivers: the card resolves as answered and keeps the trimmed answer.
        let delivering = RecordingHarnessSession(delivers: true)
        butler.harnessSession = delivering
        await butler.answerNeedsYou(requestID: "handle-1", value: "  是  ", cancelled: false)
        let delivered = await delivering.answers
        #expect(delivered.map(\.requestID) == ["handle-1"])
        #expect(delivered.first?.value == "是")
        #expect(delivered.first?.cancelled == false)
        #expect(butler.needsYouState(for: "handle-1")?.status == "answered")
        #expect(butler.needsYouState(for: "handle-1")?.answer == "是")

        // A handle that cannot deliver expires the card instead of leaving it pending.
        let request2 = PiExtensionUIRequest(
            id: "handle-2",
            channel: .butler,
            method: "input",
            question: "再问一次？",
            options: [],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_001_000
        )
        butler.recordNeedsYouRequest(request2, sessionID: sessionID)
        let refusing = RecordingHarnessSession(delivers: false)
        butler.harnessSession = refusing
        await butler.answerNeedsYou(requestID: "handle-2", value: "好", cancelled: false)
        #expect(await refusing.answers.map(\.requestID) == ["handle-2"])
        #expect(butler.needsYouState(for: "handle-2")?.status == "expired")

        // An empty answer reaches the harness as a cancellation (the tool call must unblock).
        let request3 = PiExtensionUIRequest(
            id: "handle-3",
            channel: .butler,
            method: "select",
            question: "跳过？",
            options: ["A"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_002_000
        )
        butler.recordNeedsYouRequest(request3, sessionID: sessionID)
        let skipping = RecordingHarnessSession(delivers: true)
        butler.harnessSession = skipping
        await butler.answerNeedsYou(requestID: "handle-3", value: "   ", cancelled: false)
        #expect(await skipping.answers.first?.cancelled == true)
        #expect(butler.needsYouState(for: "handle-3")?.status == "answered")
    }


    // MARK: - Bot Automations (schedules & triggers)


    /// 2026-12-07 is a Monday, so weekday `2` in `Calendar`'s 1 = Sunday scheme.
    private func makeAutomationDate(day: Int = 7, hour: Int, minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return Calendar.current.date(from: comps) ?? Date()
    }


    private func makeScheduleAutomation(
        schedule: BotAutomationScheduleKind,
        hour: Int = 9,
        minute: Int = 0,
        weekday: Int = 2,
        cron: String = "",
        botID: String = AIBotID.butler.rawValue
    ) throws -> BotAutomationRecord {
        try #require(BotAutomationPlanner.makeRecord(
            botID: botID,
            title: "例行巡检",
            prompt: "看看工作区有什么要处理的",
            trigger: .schedule,
            schedule: schedule,
            hour: hour,
            minute: minute,
            weekday: weekday,
            cron: cron,
            now: self.makeAutomationDate(hour: 8, minute: 0)
        ))
    }


    @Test func automationScheduleSlotsFireOncePerSlot() throws {
        let daily = try self.makeScheduleAutomation(schedule: .daily, hour: 9, minute: 0)
        #expect(BotAutomationPlanner.isScheduleDue(daily, now: self.makeAutomationDate(hour: 9, minute: 0)))
        #expect(BotAutomationPlanner.isScheduleDue(daily, now: self.makeAutomationDate(hour: 9, minute: 5)))
        #expect(!BotAutomationPlanner.isScheduleDue(daily, now: self.makeAutomationDate(hour: 8, minute: 59)))

        var ranDaily = daily
        ranDaily.lastRunKey = "2026-12-07"
        #expect(!BotAutomationPlanner.isScheduleDue(ranDaily, now: self.makeAutomationDate(hour: 9, minute: 5)))
        #expect(BotAutomationPlanner.isScheduleDue(ranDaily, now: self.makeAutomationDate(day: 8, hour: 9, minute: 0)))

        let hourly = try self.makeScheduleAutomation(schedule: .hourly, minute: 30)
        #expect(!BotAutomationPlanner.isScheduleDue(hourly, now: self.makeAutomationDate(hour: 9, minute: 5)))
        #expect(BotAutomationPlanner.isScheduleDue(hourly, now: self.makeAutomationDate(hour: 9, minute: 30)))
        var ranHourly = hourly
        ranHourly.lastRunKey = "2026-12-07T09"
        #expect(!BotAutomationPlanner.isScheduleDue(ranHourly, now: self.makeAutomationDate(hour: 9, minute: 45)))
        #expect(BotAutomationPlanner.isScheduleDue(ranHourly, now: self.makeAutomationDate(hour: 10, minute: 30)))

        let weekdays = try self.makeScheduleAutomation(schedule: .weekdays, hour: 9, minute: 0)
        #expect(BotAutomationPlanner.isScheduleDue(weekdays, now: self.makeAutomationDate(hour: 9, minute: 5)))
        // 2026-12-12 is a Saturday.
        #expect(!BotAutomationPlanner.isScheduleDue(weekdays, now: self.makeAutomationDate(day: 12, hour: 9, minute: 5)))

        let weekly = try self.makeScheduleAutomation(schedule: .weekly, hour: 9, minute: 0, weekday: 2)
        #expect(BotAutomationPlanner.isScheduleDue(weekly, now: self.makeAutomationDate(hour: 9, minute: 5)))
        #expect(!BotAutomationPlanner.isScheduleDue(weekly, now: self.makeAutomationDate(day: 8, hour: 9, minute: 5)))

        // An event-triggered automation never occupies a schedule slot.
        let event = try #require(BotAutomationPlanner.makeRecord(
            botID: AIBotID.butler.rawValue,
            title: "保存后复盘",
            prompt: "看看刚保存的文档",
            trigger: .event,
            event: .documentSaved,
            now: self.makeAutomationDate(hour: 8, minute: 0)
        ))
        #expect(!BotAutomationPlanner.isScheduleDue(event, now: self.makeAutomationDate(hour: 9, minute: 5)))
    }


    @Test func automationCronSpecParsesTheSupportedDialectOnly() throws {
        let quarter = try #require(BotAutomationCronSpec.parse("*/15 * * * *"))
        #expect(quarter.minutes == [0, 15, 30, 45])
        #expect(quarter.hours.count == 24)

        let morning = try #require(BotAutomationCronSpec.parse("0 9 * * *"))
        #expect(morning.minutes == [0])
        #expect(morning.hours == [9])
        #expect(morning.matches(self.makeAutomationDate(hour: 9, minute: 0)))
        #expect(!morning.matches(self.makeAutomationDate(hour: 9, minute: 1)))

        let office = try #require(BotAutomationCronSpec.parse("0 9-18 * * *"))
        #expect(office.hours == Set(9...18))
        let twice = try #require(BotAutomationCronSpec.parse("0 9,18 * * *"))
        #expect(twice.hours == [9, 18])

        // A wider dialect (day-of-month / month / day-of-week) stays unsupported instead of firing on wrong days.
        #expect(BotAutomationCronSpec.parse("0 9 * * 1") == nil)
        #expect(BotAutomationCronSpec.parse("0 9 1 * *") == nil)
        #expect(BotAutomationCronSpec.parse("0 9") == nil)
        #expect(BotAutomationCronSpec.parse("60 9 * * *") == nil)
        #expect(BotAutomationCronSpec.parse("0 24 * * *") == nil)
        #expect(BotAutomationCronSpec.parse("*/0 * * * *") == nil)
        #expect(BotAutomationCronSpec.parse("") == nil)

        let cronAutomation = try self.makeScheduleAutomation(schedule: .cron, cron: "0 9 * * *")
        #expect(BotAutomationPlanner.isScheduleDue(cronAutomation, now: self.makeAutomationDate(hour: 9, minute: 0)))
        // A poll that lands a few seconds into the next minute still catches the slot it just passed.
        #expect(BotAutomationPlanner.isScheduleDue(
            cronAutomation,
            now: self.makeAutomationDate(hour: 9, minute: 0).addingTimeInterval(20)
        ))
        #expect(!BotAutomationPlanner.isScheduleDue(cronAutomation, now: self.makeAutomationDate(hour: 10, minute: 0)))
    }


    @Test func automationEventMatchingCooldownAndValidation() throws {
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let saved = try #require(BotAutomationPlanner.makeRecord(
            botID: AIBotID.weeklyReport.rawValue,
            title: "保存后复盘",
            prompt: "看看刚保存的文档",
            trigger: .event,
            event: .documentSaved,
            now: now
        ))
        #expect(BotAutomationPlanner.matchesEvent(saved, kind: .documentSaved))
        #expect(!BotAutomationPlanner.matchesEvent(saved, kind: .marketRefreshed))
        #expect(!BotAutomationPlanner.matchesEvent(try self.makeScheduleAutomation(schedule: .daily), kind: .documentSaved))

        #expect(BotAutomationPlanner.isEventCooledDown(saved, now: now))
        var ran = saved
        ran.lastRunAt = now
        #expect(!BotAutomationPlanner.isEventCooledDown(ran, now: now.addingTimeInterval(60)))
        #expect(BotAutomationPlanner.isEventCooledDown(ran, now: now.addingTimeInterval(600)))

        // A request that cannot be honored is rejected instead of stored.
        #expect(BotAutomationPlanner.makeRecord(
            botID: AIBotID.butler.rawValue, title: "缺事件", prompt: "跑一轮", trigger: .event, now: now
        ) == nil)
        #expect(BotAutomationPlanner.makeRecord(
            botID: AIBotID.butler.rawValue, title: "坏 cron", prompt: "跑一轮",
            trigger: .schedule, schedule: .cron, cron: "每天九点", now: now
        ) == nil)
        #expect(BotAutomationPlanner.makeRecord(
            botID: "  ", title: "空 bot", prompt: "跑一轮", trigger: .schedule, now: now
        ) == nil)
        #expect(BotAutomationPlanner.makeRecord(
            botID: AIBotID.butler.rawValue, title: " ", prompt: "跑一轮", trigger: .schedule, now: now
        ) == nil)
        #expect(BotAutomationPlanner.makeRecord(
            botID: AIBotID.butler.rawValue, title: "空任务", prompt: "\n", trigger: .schedule, now: now
        ) == nil)

        // Out-of-range clock fields are clamped rather than stored verbatim.
        let clamped = try #require(BotAutomationPlanner.makeRecord(
            botID: AIBotID.butler.rawValue, title: "越界", prompt: "跑一轮",
            trigger: .schedule, schedule: .weekly, hour: 99, minute: -5, weekday: 42, now: now
        ))
        #expect(clamped.hour == 23)
        #expect(clamped.minute == 0)
        #expect(clamped.weekday == 7)
    }


    @Test func automationGatesBlockPausedDNDDisabledBusyAndFrequency() throws {
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let record = try self.makeScheduleAutomation(schedule: .daily, hour: 9, minute: 0)
        let settings = ProactiveDispatchSettings()
        let ledger = ProactiveCooldownLedger()

        func reason(
            _ target: BotAutomationRecord,
            settings: ProactiveDispatchSettings,
            isBotEnabled: Bool,
            isBusy: Bool,
            level: BotProactiveLevel,
            ledger: ProactiveCooldownLedger,
            now: Date
        ) -> BotAutomationBlockReason? {
            BotAutomationPlanner.blockReason(
                record: target,
                now: now,
                settings: settings,
                isBotEnabled: isBotEnabled,
                isBusy: isBusy,
                level: level,
                ledger: ledger
            )
        }

        #expect(reason(
            record, settings: settings, isBotEnabled: true, isBusy: false, level: .active, ledger: ledger, now: now
        ) == nil)

        var paused = record
        paused.isPaused = true
        #expect(reason(
            paused, settings: settings, isBotEnabled: true, isBusy: false, level: .active, ledger: ledger, now: now
        ) == .paused)

        var disabled = settings
        disabled.enabled = false
        #expect(reason(
            record, settings: disabled, isBotEnabled: true, isBusy: false, level: .active, ledger: ledger, now: now
        ) == .proactiveDisabled)

        // Do-Not-Disturb is never bypassed, not even for a due schedule.
        #expect(reason(
            record, settings: settings, isBotEnabled: true, isBusy: false, level: .active, ledger: ledger,
            now: self.makeAutomationDate(hour: 23, minute: 30)
        ) == .doNotDisturb)
        #expect(reason(
            record, settings: settings, isBotEnabled: true, isBusy: false, level: .active, ledger: ledger,
            now: self.makeAutomationDate(hour: 3, minute: 0)
        ) == .doNotDisturb)

        #expect(reason(
            record, settings: settings, isBotEnabled: false, isBusy: false, level: .active, ledger: ledger, now: now
        ) == .botDisabled)
        #expect(reason(
            record, settings: settings, isBotEnabled: true, isBusy: true, level: .active, ledger: ledger, now: now
        ) == .busy)

        // A bot that already sent its proactive budget cannot spend it again on an automation.
        let spent = ProactiveDispatchPlanner.recordingSend(ledger, botID: AIBotID.butler.rawValue, now: now)
        #expect(reason(
            record, settings: settings, isBotEnabled: true, isBusy: false, level: .restrained, ledger: spent, now: now
        ) == .frequency)
        #expect(reason(
            record, settings: settings, isBotEnabled: true, isBusy: false, level: .off, ledger: ledger, now: now
        ) == .frequency)

        // Hierarchy: only the Chief Butler and the Weekly Report Bot may reach the user.
        #expect(BotAutomationPlanner.canMessageUserDirectly(botID: AIBotID.butler.rawValue))
        #expect(BotAutomationPlanner.canMessageUserDirectly(botID: AIBotID.weeklyReport.rawValue))
        #expect(!BotAutomationPlanner.canMessageUserDirectly(botID: AIBotID.organizeAndMerge.rawValue))
        #expect(!BotAutomationPlanner.canMessageUserDirectly(botID: "custom-bot"))

        // A board-only round never interrupts, so it neither spends nor is blocked by the proactive budget.
        let subordinate = try self.makeScheduleAutomation(
            schedule: .daily,
            hour: 9,
            minute: 0,
            botID: AIBotID.organizeAndMerge.rawValue
        )
        #expect(reason(
            subordinate, settings: settings, isBotEnabled: true, isBusy: false, level: .off, ledger: spent, now: now
        ) == nil)
    }


    @Test func automationCRUDPersistsAcrossServiceInstances() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationsCRUD-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "automations.sqlite3"))
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let service = BotAutomationService(
            database: db,
            butler: CotButlerManager(database: db),
            botStore: AIBotStore(database: db),
            now: { now }
        )
        #expect(service.automations.isEmpty)

        let created = try #require(service.create(
            botID: AIBotID.weeklyReport.rawValue,
            title: "周报素材巡检",
            prompt: "把本周片段整理成草稿",
            trigger: .schedule,
            schedule: .weekdays,
            hour: 18,
            minute: 30,
            now: now
        ))
        #expect(service.automations.map(\.id) == [created.id])
        #expect(!created.isPaused)

        // A second instance over the same database sees the same row, so pausing survives a relaunch.
        let reloaded = BotAutomationService(
            database: db,
            butler: CotButlerManager(database: db),
            botStore: AIBotStore(database: db),
            now: { now }
        )
        #expect(reloaded.automations.first?.title == "周报素材巡检")
        #expect(reloaded.automations.first?.scheduleKind == BotAutomationScheduleKind.weekdays.rawValue)
        #expect(reloaded.automations.first?.hour == 18)
        #expect(reloaded.automations.first?.minute == 30)

        #expect(service.setPaused(true, id: created.id))
        reloaded.reload()
        #expect(reloaded.automations.first?.isPaused == true)
        #expect(service.setPaused(false, id: created.id))
        reloaded.reload()
        #expect(reloaded.automations.first?.isPaused == false)

        #expect(!service.setPaused(true, id: "missing"))
        #expect(!service.delete(id: "missing"))
        #expect(service.delete(id: created.id))
        #expect(service.automations.isEmpty)
        #expect(db.fetchBotAutomations().isEmpty)
    }


    @Test func butlerAutomationDeliversIntoItsSessionAndSharesTheProactiveBudget() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationsButler-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "butler-automation.sqlite3"))
        let butler = CotButlerManager(database: db)
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let service = BotAutomationService(
            database: db,
            butler: butler,
            botStore: AIBotStore(database: db),
            now: { now }
        )
        service.turnRunner = { _ in "已巡检完毕，没有待办。" }

        let first = try #require(service.create(
            botID: AIBotID.butler.rawValue,
            title: "下午巡检",
            prompt: "看看工作区",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: now
        ))
        let second = try #require(service.create(
            botID: AIBotID.butler.rawValue,
            title: "第二次巡检",
            prompt: "再看看工作区",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: now
        ))

        #expect(await service.runDue(now: now) == [first.id])
        let dm = butler.sessions.first(where: { $0.botID == AIBotID.butler.rawValue })
        #expect(dm != nil)
        #expect(db.fetchButlerMessages(sessionID: dm?.id ?? "").last?.content == "已巡检完毕，没有待办。")

        // The slot is spent, and the shared ledger no longer allows another proactive message today.
        #expect(await service.runDue(now: now) == [])
        #expect(service.automations.first(where: { $0.id == first.id })?.runCount == 1)
        #expect(service.automations.first(where: { $0.id == second.id })?.runCount == 0)
        #expect(!ProactiveDispatchPlanner.canSend(
            botID: AIBotID.butler.rawValue,
            level: .restrained,
            ledger: ProactiveDispatchPlanner.decodeLedger(
                db.string(forKey: CotLocalDatabase.ConfigKey.proactiveCooldownStateJSON)
            ),
            now: now
        ))
    }


    @Test func subordinateAutomationRunsWithoutOpeningADirectMessage() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationsHierarchy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "hierarchy-automation.sqlite3"))
        let butler = CotButlerManager(database: db)
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let service = BotAutomationService(
            database: db,
            butler: butler,
            botStore: AIBotStore(database: db),
            now: { now }
        )
        service.turnRunner = { _ in "归档了 3 篇未分类文档。" }

        let created = try #require(service.create(
            botID: AIBotID.organizeAndMerge.rawValue,
            title: "归档巡检",
            prompt: "把未分类文档归档",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: now
        ))

        #expect(await service.runDue(now: now) == [created.id])
        // Logged on the Bot board, but never pushed into the user's inbox.
        let board = db.fetchRecentAutonomousTasks(limit: 10)
        #expect(board.contains { $0.botID == AIBotID.organizeAndMerge.rawValue && $0.missionKey == "automation" })
        #expect(!butler.sessions.contains { $0.botID == AIBotID.organizeAndMerge.rawValue })
        // The butler's own DM session exists from launch, so "no interruption" means no message landed in it.
        #expect(butler.sessions.allSatisfy { db.fetchButlerMessages(sessionID: $0.id).isEmpty })
    }


    @Test func automationRunStopsForDoNotDisturbPauseAndGlobalSwitch() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationsGates-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "gates-automation.sqlite3"))
        let butler = CotButlerManager(database: db)
        let daytime = self.makeAutomationDate(hour: 15, minute: 0)
        let service = BotAutomationService(
            database: db,
            butler: butler,
            botStore: AIBotStore(database: db),
            now: { daytime }
        )
        service.turnRunner = { _ in "已完成。" }

        let created = try #require(service.create(
            botID: AIBotID.butler.rawValue,
            title: "全天巡检",
            prompt: "看看工作区",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: daytime
        ))

        // The butler's DM session exists from launch, so "nothing was delivered" is measured by its messages.
        func deliveredMessages() -> Int {
            butler.sessions.reduce(0) { $0 + db.fetchButlerMessages(sessionID: $1.id).count }
        }

        // Do-Not-Disturb: the same due slot at 23:30 must not run.
        #expect(await service.runDue(now: self.makeAutomationDate(hour: 23, minute: 30)).isEmpty)
        #expect(deliveredMessages() == 0)

        // Paused: nothing runs even though the slot is due.
        #expect(service.setPaused(true, id: created.id))
        #expect(await service.runDue(now: daytime).isEmpty)
        #expect(deliveredMessages() == 0)

        // Resumed, but the global proactive switch is off.
        #expect(service.setPaused(false, id: created.id))
        db.set("false", forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled)
        #expect(await service.runDue(now: daytime).isEmpty)
        #expect(deliveredMessages() == 0)

        // Switch back on: the round finally runs.
        db.set("true", forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled)
        #expect(await service.runDue(now: daytime) == [created.id])
        #expect(deliveredMessages() == 1)
    }


    @Test func automationEventRoundRunsOncePerCooldownWindow() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationsEvent-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "event-automation.sqlite3"))
        let butler = CotButlerManager(database: db)
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let service = BotAutomationService(
            database: db,
            butler: butler,
            botStore: AIBotStore(database: db),
            now: { now }
        )
        service.turnRunner = { _ in "文档已复盘。" }

        let created = try #require(service.create(
            botID: AIBotID.organizeAndMerge.rawValue,
            title: "保存后复盘",
            prompt: "看看刚保存的文档",
            trigger: .event,
            event: .documentSaved,
            now: now
        ))

        #expect(await service.runEvent(.documentSaved, now: now) == [created.id])
        // A burst of saves inside the cooldown window must not run again.
        #expect(await service.runEvent(.documentSaved, now: now.addingTimeInterval(30)).isEmpty)
        // An unrelated signal never triggers it.
        #expect(await service.runEvent(.marketRefreshed, now: now.addingTimeInterval(700)).isEmpty)
        // Past the cooldown the next save runs another round.
        #expect(await service.runEvent(.documentSaved, now: now.addingTimeInterval(700)) == [created.id])
        #expect(service.automations.first?.runCount == 2)
    }


    @Test func homeAutomationPayloadRoundTripsAndStaysAbsentWhenEmpty() throws {
        func makePayload(_ automations: [BeautifulAgentHomeAutomationPayload]?) -> BeautifulAgentHostStatePayload {
            BeautifulAgentHostStatePayload(
                mode: "butler",
                isDark: false,
                locale: "zh",
                botName: "曜",
                botNickname: "总管",
                botAvatarDataURL: nil,
                piAvailable: false,
                piStatusLabel: nil,
                isPinnedPanel: nil,
                isDockedPane: nil,
                showSidebar: true,
                homeNeedsYou: nil,
                homeHistory: nil,
                homeAutomations: automations,
                sessions: [],
                activeSessionID: "",
                messages: [],
                isStreaming: false,
                streamingStatusLabel: nil,
                errorMessage: nil,
                placeholder: "",
                greetingName: nil,
                greetingSubtitle: nil,
                articleTitle: nil,
                articleSource: nil,
                quotedExcerpt: nil,
                availableModels: [],
                selectedModelID: "",
                selectedModelTitle: "",
                effort: nil,
                suggestions: [],
                contextSources: [],
                slashCommands: []
            )
        }

        // No automation: the column stays absent instead of rendering an empty box.
        let empty = try #require(String(data: JSONEncoder().encode(makePayload(nil)), encoding: .utf8))
        #expect(!empty.contains("homeAutomations"))
        #expect(try JSONDecoder().decode(BeautifulAgentHostStatePayload.self, from: Data(empty.utf8)).homeAutomations == nil)

        let row = BeautifulAgentHomeAutomationPayload(
            id: "auto-1",
            botID: AIBotID.butler.rawValue,
            botName: "曜",
            title: "下午巡检",
            when: BotAutomationPlanner.triggerLabel(
                for: try self.makeScheduleAutomation(schedule: .daily, hour: 9, minute: 0)
            ),
            isPaused: false,
            runCount: 3,
            lastRunAtMs: 1_700_000_000_000
        )
        let filled = try #require(String(data: JSONEncoder().encode(makePayload([row])), encoding: .utf8))
        let decoded = try JSONDecoder().decode(BeautifulAgentHostStatePayload.self, from: Data(filled.utf8))
        #expect(decoded.homeAutomations == [row])
    }


    @Test func automationMetadataStaysBackwardCompatible() {
        // Automation rounds deliver plain text, so the persisted metadata keeps decoding both shapes.
        #expect(CotButlerManager.decodeMetadata(from: CotButlerManager.encodeMetadata(ButlerMessageMetadata())).receipts.isEmpty)
        #expect(CotButlerManager.decodeMetadata(from: "[]").briefing == nil)
        #expect(CotButlerManager.decodeMetadata(from: "[]").needsYou == nil)
        let legacy = CotButlerManager.encodeMetadata(ButlerMessageMetadata(
            receipts: [AppliedActionReceipt(symbolName: "doc.text", summary: "新建文档")]
        ))
        #expect(CotButlerManager.decodeMetadata(from: legacy).receipts.count == 1)
    }


    @Test func webUIBundleShipsTheAutomationColumnAndKeepsForbiddenItemsOut() {
        let webHTML = BeautifulAgentUIBundle.htmlDocument()
        #expect(webHTML.contains("homeAutomations"))
        #expect(webHTML.contains("自动化"))
        #expect(webHTML.contains("Automations"))

        // Hard bundle constraints must survive the rebuild.
        #expect(!webHTML.contains("dismissProactiveCard"))
        #expect(!webHTML.contains("已连接 Pi 内核"))
        #expect(!webHTML.contains("M12 2l2.4 7.2"))
        for emoji in ["✨", "🚀", "🎉", "🤖"] {
            #expect(!webHTML.contains(emoji))
        }
        #expect(webHTML.contains("requestAnimationFrame"))
        #expect(webHTML.contains("backgroundWorkers"))
        #expect(webHTML.contains("showEffort:!1"))
    }


    @Test func generatedPiExtensionExposesAutomationActionsOnTheExistingTool() {
        let source = PiCotToolsExtension.source
        // No new tool was introduced, so the two tool-name lists stay in sync by construction.
        #expect(PiCotToolsExtension.toolNames.contains("editor_action"))
        for action in ["create_automation", "pause_automation", "resume_automation", "delete_automation"] {
            #expect(source.contains(action))
        }
        #expect(source.contains("documentSaved"))
        #expect(source.contains("*/15 * * * *"))
    }


    // MARK: - Delegated Task Loop (Chief Butler → worker → Chief Butler)


    /// Captures what the worker was asked to do and what it answered, without ever spawning a harness.
    @MainActor
    final class DelegationCallLog {

        var requests: [DelegatedWorkerTurnRequest] = []
        var outcome: DelegatedWorkerOutcome = .delivered("")


        func run(_ request: DelegatedWorkerTurnRequest) -> DelegatedWorkerOutcome {
            self.requests.append(request)
            return self.outcome
        }
    }


    private func makeDelegationFixture(
        _ name: String
    ) throws -> (dir: URL, db: CotLocalDatabase, butler: CotButlerManager, botStore: AIBotStore, engine: CotAutonomousAgentEngine, log: DelegationCallLog) {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotDelegation-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let db = CotLocalDatabase(customURL: dir.appending(path: "delegation.sqlite3"))
        let botStore = AIBotStore(database: db)
        let butler = CotButlerManager(database: db)
        let engine = CotAutonomousAgentEngine(database: db)
        let log = DelegationCallLog()
        engine.workerTurnRunner = { log.run($0) }
        return (dir, db, butler, botStore, engine, log)
    }


    private func butlerMessages(_ db: CotLocalDatabase, _ butler: CotButlerManager) -> [ButlerChatMessage] {
        guard let session = butler.sessions.first(where: { $0.botID == AIBotID.butler.rawValue }) else { return [] }
        return db.fetchButlerMessages(sessionID: session.id)
    }


    @Test func delegatedTaskStateMachineKeepsTransitionsAttemptCapAndFailureClassification() throws {
        let now: Double = 1_700_000_000_000
        let queued = DelegatedTaskStateMachine.queued(
            id: "delegation:translate:1",
            botID: AIBotID.translate.rawValue,
            title: "翻译发布说明",
            goal: "翻成英文",
            workspacePath: "/tmp/ws",
            nowMs: now
        )
        #expect(queued.phase == .queued)
        #expect(queued.attempt == 0)
        #expect(DelegatedTaskStateMachine.canTransition(from: .queued, to: .running))
        #expect(DelegatedTaskStateMachine.canTransition(from: .running, to: .completed))
        #expect(DelegatedTaskStateMachine.canTransition(from: .running, to: .failed))
        #expect(DelegatedTaskStateMachine.canTransition(from: .failed, to: .queued))
        #expect(!DelegatedTaskStateMachine.canTransition(from: .queued, to: .completed))
        #expect(!DelegatedTaskStateMachine.canTransition(from: .completed, to: .queued))
        #expect(!DelegatedTaskStateMachine.canTransition(from: .failed, to: .completed))

        // Illegal transitions refuse instead of mutating.
        #expect(DelegatedTaskStateMachine.complete(queued, summary: "x", nowMs: now) == nil)
        #expect(DelegatedTaskStateMachine.fail(queued, kind: .unknown, detail: "x", nowMs: now) == nil)
        #expect(DelegatedTaskStateMachine.requeue(queued, nowMs: now) == nil)
        #expect(DelegatedTaskStateMachine.markReported(queued, nowMs: now) == nil)

        // A retryable failure keeps retrying until the attempt budget is spent.
        var record = try #require(DelegatedTaskStateMachine.begin(queued, nowMs: now))
        #expect(record.phase == .running)
        #expect(record.attempt == 1)
        record = try #require(DelegatedTaskStateMachine.fail(record, kind: .emptyResult, detail: "空", nowMs: now))
        #expect(DelegatedTaskStateMachine.shouldAutoRetry(record))
        record = try #require(DelegatedTaskStateMachine.requeue(record, nowMs: now))
        #expect(record.phase == .queued)
        #expect(record.attempt == 1)
        #expect(record.failureKind == .emptyResult)   // the trace survives a requeue
        record = try #require(DelegatedTaskStateMachine.begin(record, nowMs: now))
        #expect(record.attempt == 2)
        record = try #require(DelegatedTaskStateMachine.fail(record, kind: .unknown, detail: "boom", nowMs: now))
        record = try #require(DelegatedTaskStateMachine.requeue(record, nowMs: now))
        record = try #require(DelegatedTaskStateMachine.begin(record, nowMs: now))
        #expect(record.attempt == 3)
        record = try #require(DelegatedTaskStateMachine.fail(record, kind: .unknown, detail: "boom", nowMs: now))

        #expect(record.attempt == DelegatedTaskStateMachine.maxAttempts)
        #expect(!DelegatedTaskStateMachine.shouldAutoRetry(record))
        #expect(!DelegatedTaskStateMachine.canRetry(record))
        #expect(DelegatedTaskStateMachine.requeue(record, nowMs: now) == nil)
        #expect(DelegatedTaskStateMachine.begin(record, nowMs: now) == nil)

        // A non-retryable failure stops at once, yet stays manually retryable.
        let blocked = try #require(DelegatedTaskStateMachine.begin(queued, nowMs: now))
        let blockedFailed = try #require(DelegatedTaskStateMachine.fail(blocked, kind: .botUnavailable, detail: "关着", nowMs: now))
        #expect(!DelegatedTaskStateMachine.shouldAutoRetry(blockedFailed))
        #expect(DelegatedTaskStateMachine.canRetry(blockedFailed))

        // One attempt reports at most once, and every attempt owns its own marker.
        let done = try #require(DelegatedTaskStateMachine.complete(blocked, summary: "完成", nowMs: now))
        #expect(done.failureKind == nil)
        let reported = try #require(DelegatedTaskStateMachine.markReported(done, nowMs: now))
        #expect(DelegatedTaskStateMachine.markReported(reported, nowMs: now) == nil)
        #expect(DelegatedTaskStateMachine.reportMarker(for: done) != DelegatedTaskStateMachine.reportMarker(for: record))

        // Board mapping, row detail, and failure classification stay pure.
        #expect(DelegatedTaskStateMachine.boardStatus(forRowStatus: "queued") == "running")
        #expect(DelegatedTaskStateMachine.boardStatus(forRowStatus: "running") == "running")
        #expect(DelegatedTaskStateMachine.boardStatus(forRowStatus: "completed") == "done")
        #expect(DelegatedTaskStateMachine.boardStatus(forRowStatus: "failed") == "error")
        #expect(DelegatedTaskStateMachine.boardStatus(forRowStatus: "error") == "error")
        #expect(DelegatedTaskStateMachine.boardStatus(forRowStatus: "legacy") == "done")
        #expect(DelegatedTaskStateMachine.rowDetail(for: queued).isEmpty == false)
        #expect(DelegatedTaskStateMachine.classify(message: "并发内核数量已达上限") == .workerUnavailable)
        #expect(DelegatedTaskStateMachine.classify(message: "未找到 pi 可执行文件") == .workerUnavailable)
        #expect(DelegatedTaskStateMachine.classify(message: "The operation was cancelled") == .cancelled)
        #expect(DelegatedTaskStateMachine.classify(message: "something odd") == .unknown)
        #expect(DelegatedTaskFailureKind.workerUnavailable.isAutoRetryable)
        #expect(!DelegatedTaskFailureKind.botUnavailable.isAutoRetryable)
        #expect(!DelegatedTaskFailureKind.workspaceViolation.isAutoRetryable)
    }


    @Test func botWorkspaceSandboxRefusesEveryPathThatLeavesTheBotWorkspace() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotSandbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let workspace = dir.appending(path: "BotWorkspaces/translate", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

        #expect(BotWorkspaceSandbox.resolve(relativePath: "delegation/task-1.md", workspace: workspace) != nil)
        #expect(BotWorkspaceSandbox.resolve(relativePath: "notes/deep/note.md", workspace: workspace) != nil)

        // Escapes are refused, never normalized back into the workspace.
        #expect(BotWorkspaceSandbox.resolve(relativePath: "../outside.md", workspace: workspace) == nil)
        #expect(BotWorkspaceSandbox.resolve(relativePath: "notes/../../outside.md", workspace: workspace) == nil)
        #expect(BotWorkspaceSandbox.resolve(relativePath: "/etc/passwd", workspace: workspace) == nil)
        #expect(BotWorkspaceSandbox.resolve(relativePath: "~/outside.md", workspace: workspace) == nil)
        #expect(BotWorkspaceSandbox.resolve(relativePath: "   ", workspace: workspace) == nil)

        // A refused write leaves nothing behind outside the workspace.
        #expect(BotWorkspaceSandbox.write("boom", to: "../outside.md", workspace: workspace) == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "outside.md").path(percentEncoded: false)))

        let written = try #require(BotWorkspaceSandbox.write("结果", to: "delegation/task-1.md", workspace: workspace))
        #expect(BotWorkspaceSandbox.isInside(written, root: workspace))
        let body = try String(contentsOf: written, encoding: .utf8)
        #expect(body == "结果")
    }


    @MainActor
    @Test func delegatedWorkerRunsInItsOwnWorkspaceReportsOnceAndNeverDMsTheUser() async throws {
        let fixture = try self.makeDelegationFixture("happy")
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let (db, butler, botStore, engine, log) = (fixture.db, fixture.butler, fixture.botStore, fixture.engine, fixture.log)
        log.outcome = .delivered("已完成发布说明的英文版")
        let ledgerBefore = db.string(forKey: CotLocalDatabase.ConfigKey.proactiveCooldownStateJSON)

        let report = await engine.runDelegatedTask(
            botID: AIBotID.organizeAndMerge.rawValue,
            title: "整理发布说明",
            goal: "把发布说明整理成一页",
            reportToButler: true,
            botStore: botStore,
            butlerManager: butler
        )
        let taskID = try #require(report?.missionID)
        let row = try #require(db.fetchAutonomousTask(id: taskID))
        #expect(row.status == "completed")
        #expect(row.attempt == 1)
        #expect(row.failureKind.isEmpty)
        #expect(row.goal == "把发布说明整理成一页")
        #expect(row.reportedAt != nil)

        // The worker ran in that Bot's own workspace, and its artifact stayed inside it.
        #expect(log.requests.count == 1)
        #expect(log.requests.first?.workspacePath == row.workspacePath)
        #expect(row.workspacePath.contains("BotWorkspaces/\(AIBotID.organizeAndMerge.rawValue)"))
        let record = try #require(DelegatedTaskStateMachine.record(from: row))
        let workspaceURL = URL(filePath: row.workspacePath)
        let artifact = workspaceURL.appending(path: DelegatedWorkerPrompt.artifactFileName(for: record))
        #expect(BotWorkspaceSandbox.isInside(artifact, root: workspaceURL))
        #expect(FileManager.default.fileExists(atPath: artifact.path(percentEncoded: false)))

        // Hierarchy: a subordinate worker never opens a DM of its own, and the report lands in the Butler session.
        #expect(!butler.sessions.contains { $0.botID == AIBotID.organizeAndMerge.rawValue })
        let messages = self.butlerMessages(db, butler)
        let markers = messages.compactMap { CotButlerManager.decodeMetadata(from: $0.actionsJSON).delegationTaskID }
        #expect(markers == [DelegatedTaskStateMachine.reportMarker(for: record)])
        #expect(engine.hasReported(marker: markers.first ?? "", butlerManager: butler))

        // Report-back never spends the proactive budget and never marks the session unread.
        #expect(db.string(forKey: CotLocalDatabase.ConfigKey.proactiveCooldownStateJSON) == ledgerBefore)
        #expect(butler.sessions.first { $0.botID == AIBotID.butler.rawValue }?.unreadCount == 0)

        // A finished task cannot be retried, so it can never report a second time.
        #expect(await engine.retryDelegatedTask(id: taskID, botStore: botStore, butlerManager: butler) == nil)
        #expect(self.butlerMessages(db, butler).count == messages.count)
        #expect(log.requests.count == 1)
    }


    @MainActor
    @Test func delegationToAUserFacingBotStillNeverDMsTheUser() async throws {
        let fixture = try self.makeDelegationFixture("weekly")
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let (db, butler, botStore, engine, log) = (fixture.db, fixture.butler, fixture.botStore, fixture.engine, fixture.log)
        log.outcome = .delivered("周报草稿已整理")

        let report = await engine.runDelegatedTask(
            botID: AIBotID.weeklyReport.rawValue,
            title: "整理本周周报",
            goal: "整理本周周报",
            reportToButler: true,
            botStore: botStore,
            butlerManager: butler
        )
        #expect(report != nil)
        // Even a Bot that may message the user directly stays silent while working for the Chief Butler.
        #expect(!butler.sessions.contains { $0.botID == AIBotID.weeklyReport.rawValue })
        #expect(self.butlerMessages(db, butler).count == 1)
    }


    @MainActor
    @Test func delegatedFailureRetriesLeaveATraceAndStopAtTheAttemptCap() async throws {
        let fixture = try self.makeDelegationFixture("cap")
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let (db, butler, botStore, engine, log) = (fixture.db, fixture.butler, fixture.botStore, fixture.engine, fixture.log)
        log.outcome = .failed(kind: .unknown, detail: "内核超时")

        let report = await engine.runDelegatedTask(
            botID: AIBotID.translate.rawValue,
            title: "翻译发布说明",
            goal: "翻成英文",
            reportToButler: true,
            botStore: botStore,
            butlerManager: butler
        )
        #expect(report == nil)
        let row = try #require(db.fetchRecentAutonomousTasks(limit: 5).first { $0.missionKey == "delegated" })
        #expect(row.status == "failed")
        #expect(row.attempt == DelegatedTaskStateMachine.maxAttempts)
        #expect(row.failureKind == DelegatedTaskFailureKind.unknown.rawValue)
        #expect(row.failureDetail == "内核超时")
        #expect(row.reportedAt != nil)
        #expect(log.requests.count == DelegatedTaskStateMachine.maxAttempts)

        // Only the terminal outcome reports, exactly once.
        let messages = self.butlerMessages(db, butler)
        let markers = messages.compactMap { CotButlerManager.decodeMetadata(from: $0.actionsJSON).delegationTaskID }
        #expect(markers.count == 1)
        #expect(markers.first?.hasSuffix("#\(DelegatedTaskStateMachine.maxAttempts)") == true)
        #expect(!butler.sessions.contains { $0.botID == AIBotID.translate.rawValue })

        // The attempt budget is spent, so a manual retry is refused and nothing new is reported.
        #expect(await engine.retryDelegatedTask(id: row.id, botStore: botStore, butlerManager: butler) == nil)
        #expect(self.butlerMessages(db, butler).count == messages.count)
        #expect(log.requests.count == DelegatedTaskStateMachine.maxAttempts)
    }


    @MainActor
    @Test func delegatedNonRetryableFailureStopsAtOnceAndManualRetryCanStillFinishTheTask() async throws {
        let fixture = try self.makeDelegationFixture("manual")
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let (db, butler, botStore, engine, log) = (fixture.db, fixture.butler, fixture.botStore, fixture.engine, fixture.log)
        log.outcome = .failed(kind: .botUnavailable, detail: "执行 Bot 不可用")

        #expect(await engine.runDelegatedTask(
            botID: AIBotID.translate.rawValue,
            title: "翻译发布说明",
            goal: "翻成英文",
            reportToButler: true,
            botStore: botStore,
            butlerManager: butler
        ) == nil)
        let failedRow = try #require(db.fetchRecentAutonomousTasks(limit: 5).first { $0.missionKey == "delegated" })
        #expect(failedRow.status == "failed")
        #expect(failedRow.attempt == 1)
        #expect(failedRow.failureKind == DelegatedTaskFailureKind.botUnavailable.rawValue)
        #expect(log.requests.count == 1)

        // The user fixes the cause and retries by hand: the second attempt succeeds and reports on its own marker.
        log.outcome = .delivered("第二次成了")
        let retried = await engine.retryDelegatedTask(id: failedRow.id, botStore: botStore, butlerManager: butler)
        #expect(retried != nil)
        let completedRow = try #require(db.fetchAutonomousTask(id: failedRow.id))
        #expect(completedRow.status == "completed")
        #expect(completedRow.attempt == 2)
        #expect(log.requests.count == 2)

        let markers = self.butlerMessages(db, butler)
            .compactMap { CotButlerManager.decodeMetadata(from: $0.actionsJSON).delegationTaskID }
        #expect(markers == ["\(failedRow.id)#1", "\(failedRow.id)#2"])
    }
}
