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
}
