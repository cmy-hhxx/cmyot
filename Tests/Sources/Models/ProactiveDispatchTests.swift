//
//  ProactiveDispatchTests.swift
//
//  Tests
//

import AppKit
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


extension ProactiveDispatchTests {

    // MARK: - Automation Master Switch & New-Automation Form


    @Test func automationDraftMapsFormFieldsAndRejectsIncompleteInput() throws {
        let now = self.makeAutomationDate(hour: 8, minute: 0)
        let schedule = try #require(BotAutomationDraft(
            botID: AIBotID.butler.rawValue,
            title: "早间巡检",
            prompt: "看看工作区"
        ).makeRecord(now: now))
        #expect(schedule.triggerKind == BotAutomationTriggerKind.schedule.rawValue)
        #expect(schedule.scheduleKind == BotAutomationScheduleKind.daily.rawValue)
        #expect(schedule.hour == 9)
        #expect(schedule.minute == 0)
        #expect(schedule.eventKind.isEmpty)
        #expect(!schedule.isPaused)

        let weekly = try #require(BotAutomationDraft(
            botID: AIBotID.butler.rawValue,
            title: "周会素材",
            prompt: "整理片段",
            schedule: .weekly,
            hour: 18,
            minute: 30,
            weekday: 4
        ).makeRecord(now: now))
        #expect(weekly.scheduleKind == BotAutomationScheduleKind.weekly.rawValue)
        #expect(weekly.weekday == 4)
        #expect(weekly.hour == 18)
        #expect(weekly.minute == 30)

        // The event field of a schedule draft is never persisted, and vice versa.
        let event = try #require(BotAutomationDraft(
            botID: AIBotID.organizeAndMerge.rawValue,
            title: "保存后复盘",
            prompt: "看看刚保存的文档",
            trigger: .event,
            event: .marketRefreshed
        ).makeRecord(now: now))
        #expect(event.triggerKind == BotAutomationTriggerKind.event.rawValue)
        #expect(event.eventKind == ProactiveSignalKind.marketRefreshed.rawValue)

        let cron = try #require(BotAutomationDraft(
            botID: AIBotID.butler.rawValue,
            title: "刻钟巡检",
            prompt: "看看工作区",
            schedule: .cron,
            cron: " */15 * * * * "
        ).makeRecord(now: now))
        #expect(cron.cron == "*/15 * * * *")

        // Out-of-range picker values are clamped rather than rejected.
        let clamped = try #require(BotAutomationDraft(
            botID: AIBotID.butler.rawValue,
            title: "越界",
            prompt: "看看",
            schedule: .weekly,
            hour: 99,
            minute: 99,
            weekday: 9
        ).makeRecord(now: now))
        #expect(clamped.hour == 23)
        #expect(clamped.minute == 59)
        #expect(clamped.weekday == 7)

        // An incomplete form writes nothing.
        #expect(BotAutomationDraft(botID: "", title: "巡检", prompt: "看看").makeRecord(now: now) == nil)
        #expect(BotAutomationDraft(botID: AIBotID.butler.rawValue, title: "   ", prompt: "看看").makeRecord(now: now) == nil)
        #expect(BotAutomationDraft(botID: AIBotID.butler.rawValue, title: "巡检", prompt: "\n").makeRecord(now: now) == nil)
        #expect(BotAutomationDraft(
            botID: AIBotID.butler.rawValue,
            title: "巡检",
            prompt: "看看",
            schedule: .cron,
            cron: "0 9 * * 1"
        ).makeRecord(now: now) == nil)
    }


    @Test func automationDraftCreatesThroughTheServiceAndRejectsWithoutWriting() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationsDraft-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "draft-automation.sqlite3"))
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let service = BotAutomationService(
            database: db,
            butler: CotButlerManager(database: db),
            botStore: AIBotStore(database: db),
            now: { now }
        )

        let created = try #require(service.create(draft: BotAutomationDraft(
            botID: AIBotID.weeklyReport.rawValue,
            title: "周报素材巡检",
            prompt: "把本周片段整理成草稿",
            schedule: .weekdays,
            hour: 18,
            minute: 30
        )))
        #expect(service.automations.map(\.id) == [created.id])
        #expect(db.fetchBotAutomations().first?.title == "周报素材巡检")
        #expect(db.fetchBotAutomations().first?.scheduleKind == BotAutomationScheduleKind.weekdays.rawValue)

        #expect(service.create(draft: BotAutomationDraft(
            botID: AIBotID.weeklyReport.rawValue,
            title: "",
            prompt: "把本周片段整理成草稿"
        )) == nil)
        #expect(service.automations.count == 1)
    }


    @Test func automationMasterSwitchIsIndependentOfTheProactiveSwitch() async throws {
        let now = self.makeAutomationDate(hour: 15, minute: 0)
        let record = try self.makeScheduleAutomation(schedule: .daily, hour: 9, minute: 0)
        let subordinate = try self.makeScheduleAutomation(
            schedule: .daily,
            hour: 9,
            minute: 0,
            botID: AIBotID.organizeAndMerge.rawValue
        )

        // The master switch wins over every other gate, including a paused record.
        #expect(BotAutomationPlanner.blockReason(
            record: record,
            now: now,
            settings: ProactiveDispatchSettings(),
            isBotEnabled: true,
            isBusy: false,
            level: .active,
            ledger: ProactiveCooldownLedger(),
            isAutomationEnabled: false
        ) == .automationsDisabled)
        var paused = record
        paused.isPaused = true
        #expect(BotAutomationPlanner.blockReason(
            record: paused,
            now: now,
            settings: ProactiveDispatchSettings(),
            isBotEnabled: true,
            isBusy: false,
            level: .active,
            ledger: ProactiveCooldownLedger(),
            isAutomationEnabled: false
        ) == .automationsDisabled)

        // Proactive messaging off only stops a round that would reach the user.
        var disabled = ProactiveDispatchSettings()
        disabled.enabled = false
        #expect(BotAutomationPlanner.blockReason(
            record: record,
            now: now,
            settings: disabled,
            isBotEnabled: true,
            isBusy: false,
            level: .active,
            ledger: ProactiveCooldownLedger()
        ) == .proactiveDisabled)
        #expect(BotAutomationPlanner.blockReason(
            record: subordinate,
            now: now,
            settings: disabled,
            isBotEnabled: true,
            isBusy: false,
            level: .off,
            ledger: ProactiveCooldownLedger()
        ) == nil)

        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationsMasterSwitch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "master-switch.sqlite3"))
        let butler = CotButlerManager(database: db)
        let service = BotAutomationService(
            database: db,
            butler: butler,
            botStore: AIBotStore(database: db),
            now: { now }
        )
        service.turnRunner = { _ in "已完成。" }

        // On unless the owner turns it off.
        #expect(service.isEnabled)

        let boardOnly = try #require(service.create(
            botID: AIBotID.organizeAndMerge.rawValue,
            title: "归档巡检",
            prompt: "把未分类文档归档",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: now
        ))
        let chief = try #require(service.create(
            botID: AIBotID.butler.rawValue,
            title: "下午巡检",
            prompt: "看看工作区",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: now
        ))

        // Proactive messaging off: the board-only round still runs, the round that would DM the user does not.
        db.set("false", forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled)
        #expect(await service.runDue(now: now) == [boardOnly.id])
        #expect(service.automations.first(where: { $0.id == chief.id })?.runCount == 0)
        #expect(butler.sessions.allSatisfy { db.fetchButlerMessages(sessionID: $0.id).isEmpty })

        // Master switch off: nothing runs, and the switch survives a relaunch.
        service.isEnabled = false
        let later = try #require(service.create(
            botID: AIBotID.organizeAndMerge.rawValue,
            title: "归档巡检二",
            prompt: "把未分类文档归档",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: now
        ))
        let reloaded = BotAutomationService(
            database: db,
            butler: butler,
            botStore: AIBotStore(database: db),
            now: { now }
        )
        #expect(!reloaded.isEnabled)
        #expect(await service.runDue(now: now).isEmpty)
        #expect(await reloaded.runDue(now: now).isEmpty)
        #expect(service.automations.first(where: { $0.id == later.id })?.runCount == 0)

        // Back on: the round that was waiting finally runs.
        service.isEnabled = true
        #expect(service.isEnabled)
        #expect(await service.runDue(now: now) == [later.id])
    }
}


extension ProactiveDispatchTests {

    // MARK: - Delegated Worktree Isolation & Inline Diff Notes


    @Test func delegatedWorktreePlanStaysBesideTheWorkspaceAndKeepsRefsValid() {
        let workspace = URL(filePath: "/tmp/cot/BotWorkspaces/translate", directoryHint: .isDirectory)
        let plan = DelegatedWorktreePlan.make(taskID: "delegation:translate:8F1B-..x", attempt: 2, workspace: workspace)

        // The worktree never lives inside the workspace it is isolated from.
        #expect(!BotWorkspaceSandbox.isInside(URL(filePath: plan.worktreePath), root: workspace))
        #expect(plan.worktreePath.contains(".cot-worktrees/translate/"))
        #expect(plan.branch == "delegation/delegation-translate-8F1B-x-a2")
        #expect(plan.branch.range(of: #"^[A-Za-z0-9/_-]+$"#, options: .regularExpression) != nil)

        // Every attempt owns its own branch and directory, so a retry never inherits the previous attempt's mess.
        #expect(DelegatedWorktreePlan.make(taskID: "t", attempt: 1, workspace: workspace)
            != DelegatedWorktreePlan.make(taskID: "t", attempt: 2, workspace: workspace))
        #expect(DelegatedWorktreePlan.make(taskID: "t", attempt: 1, workspace: workspace).branch.hasSuffix("-a1"))
        // An attempt below 1 still yields a usable name.
        #expect(DelegatedWorktreePlan.make(taskID: "t", attempt: 0, workspace: workspace).branch.hasSuffix("-a1"))
        // Nothing but separators and non-ASCII still produces a non-empty slug.
        #expect(!DelegatedWorktreePlan.slug("///···///").isEmpty)
        #expect(DelegatedWorktreePlan.slug("///···///").range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil)
    }


    @Test func delegatedDiffAnnotationParsesUnifiedDiffAndRaisesDeterministicNotes() throws {
        let diff = """
        diff --git a/notes/plan.md b/notes/plan.md
        index 1111111..2222222 100644
        --- a/notes/plan.md
        +++ b/notes/plan.md
        @@ -1,3 +1,4 @@
         标题
        -旧的一行
        +新的一行
        +api_key = sk-abcdefghijklmnop1234
        diff --git a/old.md b/old.md
        deleted file mode 100644
        --- a/old.md
        +++ /dev/null
        @@ -1,2 +0,0 @@
        -被删掉
        -第二行
        diff --git a/logo.png b/logo.png
        new file mode 100644
        Binary files /dev/null and b/logo.png differ
        """
        let files = DelegatedDiffAnnotation.parse(diff)
        #expect(files.count == 3)

        let plan = files[0]
        #expect(plan.path == "notes/plan.md")
        #expect(!plan.isDeleted)
        #expect(!plan.isBinary)
        #expect(plan.addedCount == 2)
        #expect(plan.removedCount == 1)
        #expect(plan.lines.map(\.kind) == [.context, .removed, .added, .added])
        #expect(plan.lines[0].oldNumber == 1)
        #expect(plan.lines[0].newNumber == 1)
        #expect(plan.lines[1].oldNumber == 2)
        #expect(plan.lines[1].newNumber == nil)
        #expect(plan.lines[3].newNumber == 3)
        #expect(plan.lines[3].text == "api_key = sk-abcdefghijklmnop1234")

        let deleted = files[1]
        #expect(deleted.path == "old.md")
        #expect(deleted.isDeleted)
        #expect(deleted.removedCount == 2)

        let binary = files[2]
        #expect(binary.path == "logo.png")
        #expect(binary.isNew)
        #expect(binary.isBinary)

        let notes = DelegatedDiffAnnotation.notes(for: files)
        #expect(notes.contains { $0.kind == .secret && $0.path == "notes/plan.md" && $0.line == 3 })
        #expect(notes.contains { $0.kind == .deletedFile && $0.path == "old.md" })
        #expect(notes.contains { $0.kind == .binary && $0.path == "logo.png" })
        #expect(!notes.contains { $0.kind == .pathEscape })

        // A secret note never carries the value it found.
        #expect(notes.allSatisfy { !$0.detail.contains("sk-abcdefghijklmnop1234") })

        // Sandbox escapes and oversized changes are flagged without a model.
        #expect(DelegatedDiffAnnotation.escapesSandbox("../outside.md"))
        #expect(DelegatedDiffAnnotation.escapesSandbox("/etc/passwd"))
        #expect(DelegatedDiffAnnotation.escapesSandbox("~/notes.md"))
        #expect(!DelegatedDiffAnnotation.escapesSandbox("notes/deep/plan.md"))

        let huge = DelegatedDiffFile(
            path: "big.md",
            oldPath: "big.md",
            isNew: false,
            isDeleted: false,
            isBinary: false,
            lines: (0...DelegatedDiffAnnotation.largeChangeThreshold).map {
                DelegatedDiffLine(kind: .added, oldNumber: nil, newNumber: $0 + 1, text: "line \($0)")
            }
        )
        #expect(DelegatedDiffAnnotation.notes(for: [huge]).contains { $0.kind == .largeChange && $0.path == "big.md" })
        #expect(DelegatedDiffAnnotation.looksLikeSecret("password: hunter2hunter2"))
        #expect(!DelegatedDiffAnnotation.looksLikeSecret("把这段翻译成英文"))
        #expect(DelegatedDiffAnnotation.redact("api_key = sk-abcdefghijklmnop1234").contains("••••"))
        #expect(!DelegatedDiffAnnotation.redact("api_key = sk-abcdefghijklmnop1234").contains("sk-abcdefghijklmnop1234"))
    }


    @Test func delegatedDiffReportRendersNotesInlineAndTruncates() {
        #expect(DelegatedDiffAnnotation.report(files: [], notes: []).isEmpty == false)

        let file = DelegatedDiffFile(
            path: "notes/plan.md",
            oldPath: "notes/plan.md",
            isNew: false,
            isDeleted: false,
            isBinary: false,
            lines: [
                DelegatedDiffLine(kind: .context, oldNumber: 1, newNumber: 1, text: "标题"),
                DelegatedDiffLine(kind: .removed, oldNumber: 2, newNumber: nil, text: "旧的一行"),
                DelegatedDiffLine(kind: .added, oldNumber: nil, newNumber: 2, text: "新的一行"),
                DelegatedDiffLine(kind: .added, oldNumber: nil, newNumber: 3, text: "token = abcdefgh12345678"),
            ]
        )
        let notes = [
            DelegatedDiffNote(path: "notes/plan.md", line: 3, kind: .secret, detail: "SECRET-NOTE"),
            DelegatedDiffNote(path: "notes/plan.md", line: nil, kind: .deletedFile, detail: "FILE-NOTE"),
        ]
        let report = DelegatedDiffAnnotation.report(files: [file], notes: notes)
        #expect(report.contains("notes/plan.md"))
        #expect(report.contains("+2 −1"))
        #expect(report.contains("  2 − 旧的一行"))
        #expect(report.contains("  3 + token = "))
        // The value the note points at is masked, never echoed.
        #expect(!report.contains("abcdefgh12345678"))
        // The line note sits right under the line it belongs to; the file note sits under the header.
        let lines = report.split(separator: "\n").map(String.init)
        let secretIndex = try? #require(lines.firstIndex { $0.contains("SECRET-NOTE") })
        let tokenIndex = try? #require(lines.firstIndex { $0.contains("token = ") })
        #expect(secretIndex != nil && tokenIndex != nil && secretIndex == tokenIndex.map { $0 + 1 })
        #expect(lines.firstIndex { $0.contains("FILE-NOTE") } == 2)

        // A long file is capped, and the cap is stated instead of silently dropping lines.
        let long = DelegatedDiffFile(
            path: "long.md",
            oldPath: "long.md",
            isNew: false,
            isDeleted: false,
            isBinary: false,
            lines: (0...(DelegatedDiffAnnotation.maxReportedLinesPerFile + 5)).map {
                DelegatedDiffLine(kind: .added, oldNumber: nil, newNumber: $0 + 1, text: "line \($0)")
            }
        )
        let longReport = DelegatedDiffAnnotation.report(files: [long], notes: [])
        #expect(longReport.contains("…"))
        #expect(longReport.components(separatedBy: "line ").count - 1 == DelegatedDiffAnnotation.maxReportedLinesPerFile)

        // Only the first files are expanded, and the rest are counted.
        let many = (0...(DelegatedDiffAnnotation.maxReportedFiles + 2)).map { index in
            DelegatedDiffFile(
                path: "f\(index).md",
                oldPath: "f\(index).md",
                isNew: true,
                isDeleted: false,
                isBinary: false,
                lines: [DelegatedDiffLine(kind: .added, oldNumber: nil, newNumber: 1, text: "x")]
            )
        }
        let manyReport = DelegatedDiffAnnotation.report(files: many, notes: [])
        #expect(manyReport.contains("f0.md"))
        #expect(!manyReport.contains("f\(DelegatedDiffAnnotation.maxReportedFiles + 2).md"))
    }


    @Test func delegatedWorktreeIsolatesWorkerWritesAndProducesADiff() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotWorktree-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = dir.appending(path: "BotWorkspaces/translate", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data("baseline\n".utf8).write(to: workspace.appending(path: "notes.md"))

        let plan = DelegatedWorktreePlan.make(taskID: "delegation:translate:1", attempt: 1, workspace: workspace)
        let handle = try #require(DelegatedWorktree.add(workspace: workspace, plan: plan))
        #expect(handle.branch == plan.branch)
        #expect(handle.worktreePath == plan.worktreePath)
        #expect(!handle.baseCommit.isEmpty)

        // The worktree starts from the workspace baseline and shares nothing with it afterwards.
        let worktree = URL(filePath: handle.worktreePath)
        #expect(try String(contentsOf: worktree.appending(path: "notes.md"), encoding: .utf8) == "baseline\n")
        try Data("changed\n".utf8).write(to: worktree.appending(path: "notes.md"))
        try Data("brand new\n".utf8).write(to: worktree.appending(path: "added.md"))

        #expect(try String(contentsOf: workspace.appending(path: "notes.md"), encoding: .utf8) == "baseline\n")
        #expect(!FileManager.default.fileExists(atPath: workspace.appending(path: "added.md").path(percentEncoded: false)))

        let diff = try #require(DelegatedWorktree.diff(handle))
        let files = DelegatedDiffAnnotation.parse(diff)
        #expect(files.map(\.path).sorted() == ["added.md", "notes.md"])
        #expect(files.first { $0.path == "notes.md" }?.removedCount == 1)
        #expect(files.first { $0.path == "added.md" }?.isNew == true)

        // A second attempt gets its own branch and its own baseline content.
        let second = try #require(DelegatedWorktree.add(
            workspace: workspace,
            plan: DelegatedWorktreePlan.make(taskID: "delegation:translate:1", attempt: 2, workspace: workspace)
        ))
        #expect(second.branch != handle.branch)
        #expect(try String(contentsOf: URL(filePath: second.worktreePath).appending(path: "notes.md"), encoding: .utf8) == "baseline\n")

        // A path that is not a directory is refused instead of creating anything.
        #expect(DelegatedWorktree.ensureRepository(workspace: dir.appending(path: "missing")) == false)
    }


    @MainActor
    @Test func delegatedWorkerRunsInAWorktreeAndTheAnnotatedDiffComesBack() async throws {
        let fixture = try self.makeDelegationFixture("worktree")
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let (db, butler, botStore, engine, log) = (fixture.db, fixture.butler, fixture.botStore, fixture.engine, fixture.log)
        log.outcome = .delivered("已整理完发布说明")
        // A worker that really writes: one new file plus a line that trips the secret rule.
        engine.workerTurnRunner = { request in
            log.requests.append(request)
            guard !request.worktreePath.isEmpty else { return log.outcome }
            let worktree = URL(filePath: request.worktreePath)
            try? Data("发布说明\n".utf8).write(to: worktree.appending(path: "notes.md"))
            try? Data("api_key = sk-abcdefghijklmnop1234\n".utf8).write(to: worktree.appending(path: "config.md"))
            return log.outcome
        }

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

        // The worker was handed an isolated worktree outside the Bot workspace.
        let request = try #require(log.requests.first)
        #expect(!request.worktreePath.isEmpty)
        #expect(request.workspacePath == row.workspacePath)
        let workspaceURL = URL(filePath: row.workspacePath)
        #expect(!BotWorkspaceSandbox.isInside(URL(filePath: request.worktreePath), root: workspaceURL))

        // Nothing the worker wrote landed in the workspace itself.
        for name in ["notes.md", "config.md"] {
            #expect(!FileManager.default.fileExists(
                atPath: workspaceURL.appending(path: name).path(percentEncoded: false)
            ))
        }

        // The annotated diff reached the Chief Butler session and the delivered document.
        let messages = self.butlerMessages(db, butler)
        #expect(messages.count == 1)
        let text = try #require(messages.first?.content)
        #expect(text.contains("已整理完发布说明"))
        #expect(text.contains("notes.md"))
        #expect(text.contains("config.md"))
        #expect(text.contains("↳"))
        // The secret value is never echoed back.
        #expect(!text.contains("sk-abcdefghijklmnop1234"))
        let document = try #require(db.fetchDocumentRecord(id: taskID, filePath: nil))
        #expect(document.content.contains("## 工作区改动"))
        #expect(document.content.contains("config.md"))
        #expect(report?.steps.count == 3)
    }
}


extension ProactiveDispatchTests {

    // MARK: - Tool-approval cards


    @Test func approvalCardAnswersOnlyApproveAndOtherwiseDeny() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotApprovalCards-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "approval-cards.sqlite3"))
        let butler = CotButlerManager(database: db)
        butler.startNewSession()
        let sessionID = butler.activeSessionID

        func makeApproval(_ id: String) -> PiExtensionUIRequest {
            PiExtensionUIRequest(
                id: id,
                channel: .butler,
                method: "select",
                question: "Allow tool: bash\nCommand: ls",
                options: ["Approve", "Approve bash for this session", "Deny"],
                placeholder: nil,
                message: nil,
                createdAtMs: 1_700_000_000_000,
                isToolApproval: true
            )
        }

        // The card is marked as an approval, so the UI can tell it from a question.
        butler.recordNeedsYouRequest(makeApproval("approve-1"), sessionID: sessionID)
        #expect(butler.needsYouState(for: "approve-1")?.payload?.isToolApproval == true)

        // An explicit approval reaches the harness as a value.
        let approving = RecordingHarnessSession(delivers: true)
        butler.harnessSession = approving
        await butler.answerNeedsYou(requestID: "approve-1", value: "  Approve  ", cancelled: false)
        let approved = await approving.answers
        #expect(approved.map(\.requestID) == ["approve-1"])
        #expect(approved.first?.value == "Approve")
        #expect(approved.first?.cancelled == false)
        #expect(butler.needsYouState(for: "approve-1")?.status == "answered")

        // Deny, free text, and an empty answer all reach the harness as a cancellation.
        for (index, answer) in ["Deny", "随便写点什么", "   "].enumerated() {
            let id = "deny-\(index)"
            butler.recordNeedsYouRequest(makeApproval(id), sessionID: sessionID)
            let denying = RecordingHarnessSession(delivers: true)
            butler.harnessSession = denying
            await butler.answerNeedsYou(requestID: id, value: answer, cancelled: false)
            let recorded = await denying.answers
            #expect(recorded.first?.cancelled == true)
            #expect(recorded.first?.value == nil)
            #expect(butler.needsYouState(for: id)?.status == "cancelled")
        }

        // A question card keeps its own semantics: a free-text answer is still an answer.
        let question = PiExtensionUIRequest(
            id: "question-1",
            channel: .butler,
            method: "select",
            question: "走句柄吗？",
            options: ["是", "否"],
            placeholder: nil,
            message: nil,
            createdAtMs: 1_700_000_000_000
        )
        butler.recordNeedsYouRequest(question, sessionID: sessionID)
        #expect(butler.needsYouState(for: "question-1")?.payload?.isToolApproval == nil)
        let answering = RecordingHarnessSession(delivers: true)
        butler.harnessSession = answering
        await butler.answerNeedsYou(requestID: "question-1", value: "是", cancelled: false)
        #expect(await answering.answers.first?.cancelled == false)
        #expect(butler.needsYouState(for: "question-1")?.status == "answered")
    }


    @Test func needsYouPayloadKeepsDecodingLegacyCardsWithoutTheApprovalFlag() throws {
        // A card persisted before approvals existed has no flag and must still decode as a question.
        let legacy = """
        {"requestID":"legacy-1","question":"走句柄吗？","options":["是","否"],"method":"select","createdAtMs":1700000000000}
        """
        let decoded = try JSONDecoder().decode(ButlerNeedsYouPayload.self, from: Data(legacy.utf8))
        #expect(decoded.requestID == "legacy-1")
        #expect(decoded.isToolApproval == nil)

        let approval = ButlerNeedsYouPayload(
            requestID: "approve-1",
            question: "Allow tool: bash",
            options: ["Approve", "Deny"],
            method: "select",
            createdAtMs: 1_700_000_000_000,
            isToolApproval: true
        )
        let roundTrip = try JSONDecoder().decode(
            ButlerNeedsYouPayload.self,
            from: JSONEncoder().encode(approval)
        )
        #expect(roundTrip.isToolApproval == true)

        // A question payload never grows the flag.
        let question = ButlerNeedsYouPayload(requestID: "q", question: "?", createdAtMs: 0)
        let encoded = try #require(String(data: JSONEncoder().encode(question), encoding: .utf8))
        #expect(!encoded.contains("isToolApproval"))
    }
}


extension ProactiveDispatchTests {

    // MARK: - Queued subagent control actions


    @MainActor
    @Test func queuedSubagentActionsRunThroughTheInjectedCommandRunner() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotSubagentActions-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "subagent-actions.sqlite3"))
        let coordinator = CotAgentCoordinator(database: db, memoryStore: CotMemoryStore(database: db))
        var seen: [PiSubagentCommandRequest] = []
        var outcome: PiSubagentCommandOutcome = .cancelled(true)
        coordinator.subagentCommandRunner = { request in
            seen.append(request)
            return outcome
        }

        func run(_ action: CotAgentAction) async -> AppliedActionReceipt? {
            await coordinator.execute([action]).first
        }

        // A running subagent is cancelled and the receipt says so.
        outcome = .cancelled(true)
        let cancelled = await run(CotAgentAction(type: "cancel_subagent", subagentID: " sub-1 "))
        #expect(seen.last == PiSubagentCommandRequest(kind: .cancel, subagentID: "sub-1"))
        #expect(cancelled?.symbolName == "stop.circle")
        #expect(cancelled?.summary.contains("sub-1") == true)

        // A subagent that was not running is reported as such, not as a failure.
        outcome = .cancelled(false)
        let idle = await run(CotAgentAction(type: "cancel_subagent", subagentID: "sub-1"))
        #expect(idle?.symbolName == "circle.dashed")

        // Steering carries the message; an empty one never reaches the runner.
        outcome = .steered
        let steered = await run(CotAgentAction(type: "steer_subagent", subagentID: "sub-1", message: " 先看日志 "))
        #expect(seen.last == PiSubagentCommandRequest(kind: .steer, subagentID: "sub-1", message: "先看日志"))
        #expect(steered?.symbolName == "arrowshape.turn.up.right")
        let before = seen.count
        #expect(await run(CotAgentAction(type: "steer_subagent", subagentID: "sub-1", message: "  ")) == nil)
        #expect(seen.count == before)

        // A transcript read reports how much came back.
        outcome = .transcript(PiSubagentControl.Transcript(
            sessionFile: "/tmp/a.jsonl",
            fromByte: 0,
            nextByte: 10,
            reset: false,
            messages: [PiSubagentControl.Message(role: "user", text: "整理")]
        ))
        let read = await run(CotAgentAction(type: "read_subagent_transcript", subagentID: "sub-1"))
        #expect(seen.last?.kind == .transcript)
        #expect(read?.symbolName == "text.alignleft")

        // A rejection surfaces the harness's own words; nothing to control yields no receipt at all.
        outcome = .rejected("Unknown subagent or session file unavailable: sub-9")
        let rejected = await run(CotAgentAction(type: "cancel_subagent", subagentID: "sub-9"))
        #expect(rejected?.summary.contains("sub-9") == true)
        outcome = .unavailable
        #expect(await run(CotAgentAction(type: "cancel_subagent", subagentID: "sub-1")) == nil)

        // An action without an id is dropped before the runner.
        let seenBefore = seen.count
        #expect(await run(CotAgentAction(type: "cancel_subagent")) == nil)
        #expect(seen.count == seenBefore)
    }
}


extension ProactiveDispatchTests {

    // MARK: - Policy calibration


    @Test func policyKnobFallsBackClampsAndRoundTrips() {
        let range = 0.3...0.95
        #expect(PolicyKnob.double(raw: nil, fallback: 0.6, range: range) == 0.6)
        #expect(PolicyKnob.double(raw: "  ", fallback: 0.6, range: range) == 0.6)
        #expect(PolicyKnob.double(raw: "abc", fallback: 0.6, range: range) == 0.6)
        #expect(PolicyKnob.double(raw: "nan", fallback: 0.6, range: range) == 0.6)
        #expect(PolicyKnob.double(raw: "0.72", fallback: 0.6, range: range) == 0.72)
        #expect(PolicyKnob.double(raw: "0.01", fallback: 0.6, range: range) == 0.3)
        #expect(PolicyKnob.double(raw: "5", fallback: 0.6, range: range) == 0.95)

        #expect(PolicyKnob.int(raw: "4", fallback: 3, range: 1...5) == 4)
        #expect(PolicyKnob.int(raw: "9", fallback: 3, range: 1...5) == 5)
        #expect(PolicyKnob.int(raw: "0", fallback: 3, range: 1...5) == 1)
        #expect(PolicyKnob.int(raw: "3.5", fallback: 3, range: 1...5) == 3)

        #expect(PolicyKnob.text(600) == "600")
        #expect(PolicyKnob.text(0.65) == "0.65")
    }


    @Test func dedupCalibrationGroupsRoundsAndRespectsTheDropBudget() {
        func message(_ id: String, bot: String, text: String, atMs: Double, role: String = "bot") -> MeetingRoomMessage {
            MeetingRoomMessage(
                id: id,
                role: role,
                botID: bot,
                botName: bot,
                botHandle: nil,
                botAccentHex: nil,
                botRoleLabel: nil,
                botMoodLabel: nil,
                botAvatarURL: nil,
                text: text,
                stickerID: nil,
                stickerURL: nil,
                stickerCaption: nil,
                status: "done",
                receipts: [],
                delegatedFromButler: false,
                createdAtMs: atMs
            )
        }

        // Two bots answering within the window form one round; the same bot twice, or a long gap, does not.
        let messages = [
            message("1", bot: "a", text: "进度：已整理完发布说明", atMs: 1_000),
            message("2", bot: "b", text: "进度：发布说明已整理完", atMs: 2_000),
            message("3", bot: "a", text: "补充一句", atMs: 3_000),
            message("4", bot: "b", text: "完全不同的第二件事", atMs: 400_000),
            message("5", bot: "a", text: "第三件事的结论", atMs: 401_000),
            message("6", bot: "user", text: "下一轮", atMs: 402_000, role: "user"),
            message("7", bot: "a", text: "第四件事", atMs: 403_000),
            message("8", bot: "b", text: "第四件事的另一种说法", atMs: 404_000),
        ]
        let rounds = MeetingReplyDeduplication.rounds(from: messages)
        #expect(rounds.count == 3)
        // A third reply from another bot inside the window still belongs to that round.
        #expect(rounds[0].count == 3)
        #expect(rounds[2].count == 2)

        // A thin history recommends nothing.
        #expect(MeetingReplyDeduplication.calibration(rounds: [["a", "b"]]).recommendedThreshold == nil)

        // With the budget blown at every candidate, the calibration backs off to the most conservative one.
        let alwaysRepeating = (0..<5).map { index in
            ["进度：第 \(index) 步已完成", "进度：第 \(index) 步已完成啦"]
        }
        let strict = MeetingReplyDeduplication.calibration(rounds: alwaysRepeating)
        #expect(strict.droppedShare == 0.5)
        #expect(strict.recommendedThreshold == MeetingReplyDeduplication.calibrationCandidates.last)
        #expect(!strict.borderline.isEmpty == false || strict.borderline.allSatisfy { abs($0.similarity - 0.6) <= 0.05 })

        // Distinct replies drop nothing at any candidate, so the lowest candidate is recommended.
        let distinct = (0..<5).map { index in
            ["第 \(index) 件事的结论完全不同", "另一件毫不相干的事 \(index)"]
        }
        let loose = MeetingReplyDeduplication.calibration(rounds: distinct)
        #expect(loose.droppedShare == 0)
        #expect(loose.recommendedThreshold == MeetingReplyDeduplication.calibrationCandidates.first)
    }


    @Test func tidyAndAutomationCalibrationsFollowTheirStatedPolicies() {
        // The quiet window must outlast the longest pause inside a burst, and ignore gaps between bursts.
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let writes = [
            now,
            now.addingTimeInterval(120),
            now.addingTimeInterval(120 + 400),
            now.addingTimeInterval(120 + 400 + 7200),
            now.addingTimeInterval(120 + 400 + 7200 + 30),
        ]
        #expect(BotMemoryTidyPlanner.calibrateQuietInterval(writeTimestamps: writes) == 420)
        #expect(BotMemoryTidyPlanner.calibrateQuietInterval(writeTimestamps: Array(writes.prefix(2))) == nil)
        // A rhythm of only long gaps says nothing about bursts.
        #expect(BotMemoryTidyPlanner.calibrateQuietInterval(writeTimestamps: [
            now, now.addingTimeInterval(7200), now.addingTimeInterval(14_400),
        ]) == nil)
        // The window is rounded up to whole minutes, and clamped so no rhythm can disable it.
        #expect(BotMemoryTidyPlanner.calibrateQuietInterval(writeTimestamps: [
            now, now.addingTimeInterval(3500), now.addingTimeInterval(7000),
        ]) == 3540)
        #expect(BotMemoryTidyPlanner.calibrateQuietInterval(writeTimestamps: [
            now, now.addingTimeInterval(3600), now.addingTimeInterval(7200),
        ]) == 3600)

        // The cooldown swallows the shortest 90% of burst gaps.
        // Ten burst gaps plus one session gap: the 90th percentile of the bursts is the ninth value.
        let gaps: [TimeInterval] = [30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 5000]
        #expect(BotAutomationPlanner.calibrateEventCooldown(gaps: gaps) == 110)
        #expect(BotAutomationPlanner.calibrateEventCooldown(gaps: Array(gaps.prefix(4))) == nil)
        #expect(BotAutomationPlanner.calibrateEventCooldown(gaps: [5, 10, 15, 20, 25]) == 60)
    }


    @Test func delegationAttemptCalibrationStopsWhereExtraAttemptsStopPaying() {
        // Almost everything succeeds on the first attempt, so a second attempt is not worth its cost.
        let mostlyFirst = (0..<20).map { (attempt: 1, completed: $0 < 19) }
        #expect(DelegatedTaskStateMachine.calibrateMaxAttempts(attempts: mostlyFirst) == 1)

        // A third attempt still turns a meaningful share of failures around.
        let needsThird = (0..<20).map { index in
            (attempt: index < 10 ? 1 : (index < 18 ? 2 : 3), completed: index < 19)
        }
        #expect(DelegatedTaskStateMachine.calibrateMaxAttempts(attempts: needsThird) == 3)

        // Nothing finished, or too few tasks: no recommendation.
        #expect(DelegatedTaskStateMachine.calibrateMaxAttempts(attempts: [(attempt: 3, completed: false)]) == nil)
        #expect(DelegatedTaskStateMachine.calibrateMaxAttempts(attempts: Array(repeating: (attempt: 2, completed: false), count: 9)) == nil)
    }


    @Test func calibrationSamplesComeFromTheBoardRows() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        func row(_ id: String, mission: String, status: String, at: TimeInterval, attempt: Int = 0) -> CotLocalDatabase.AutonomousTaskRow {
            CotLocalDatabase.AutonomousTaskRow(
                id: id,
                botID: AIBotID.organizeAndMerge.rawValue,
                missionKey: mission,
                title: "t",
                detail: "",
                deliverableType: "",
                deliverableID: "",
                deliverableTitle: "",
                status: status,
                createdAt: base.addingTimeInterval(at),
                attempt: attempt
            )
        }
        let rows = [
            row("automation:auto-1:100", mission: "automation", status: "completed", at: 0),
            row("automation:auto-1:160", mission: "automation", status: "completed", at: 60),
            row("automation:auto-1:400", mission: "automation", status: "completed", at: 300),
            row("automation:auto-2:100", mission: "automation", status: "completed", at: 10),
            row("delegation:x", mission: "delegated", status: "completed", at: 0, attempt: 2),
            row("delegation:y", mission: "delegated", status: "failed", at: 0, attempt: 3),
            row("delegation:z", mission: "delegated", status: "running", at: 0, attempt: 1),
            row("patrol:p", mission: "patrol", status: "completed", at: 0),
        ]
        let gaps = PolicyCalibrationSamples.automationGaps(from: rows).sorted()
        #expect(gaps == [60, 240])

        let attempts = PolicyCalibrationSamples.delegationAttempts(from: rows)
        #expect(attempts.count == 2)
        #expect(attempts.contains { $0.attempt == 2 && $0.completed })
        #expect(attempts.contains { $0.attempt == 3 && !$0.completed })
    }


    @Test func calibrationReportShowsCurrentSampleAndRecommendationPerKnob() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let rows = PolicyCalibrationReport.rows(
            meetingRounds: (0..<4).map { ["第 \($0) 件事的结论", "第 \($0) 件事的结论"] },
            memoryWrites: [now, now.addingTimeInterval(180), now.addingTimeInterval(420)],
            automationGaps: [30, 40, 50, 60, 70, 80],
            delegationAttempts: (0..<20).map { (attempt: 1, completed: $0 < 19) },
            current: [CotLocalDatabase.ConfigKey.delegationMaxAttempts: "5"]
        )
        #expect(rows.map(\.id) == [
            CotLocalDatabase.ConfigKey.meetingDedupSimilarity,
            CotLocalDatabase.ConfigKey.memoryTidyUpQuietInterval,
            CotLocalDatabase.ConfigKey.botAutomationEventInterval,
            CotLocalDatabase.ConfigKey.delegationMaxAttempts,
        ])
        // The persisted cap shows up as the current value, not the shipped default.
        #expect(rows[3].currentText == "5")
        #expect(rows[3].recommendedRaw == "1")
        #expect(rows[3].defaultRaw == "3")
        // A thin sample recommends nothing and offers no apply action.
        let thin = PolicyCalibrationReport.rows(
            meetingRounds: [],
            memoryWrites: [],
            automationGaps: [],
            delegationAttempts: [],
            current: [:]
        )
        #expect(thin.allSatisfy { $0.recommendedRaw == nil })
        #expect(thin[0].currentText == "60%")
        #expect(thin[1].currentText.contains("15"))
        #expect(thin[2].currentText.contains("10"))
        #expect(thin[3].currentText == "3")
    }
}


extension ProactiveDispatchTests {

    // MARK: - Landing & cleaning up an attempt's worktree


    @Test func delegatedWorktreeLandsItsChangesAndCleansUpAfterwards() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotWorktreeLanding-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = dir.appending(path: "BotWorkspaces/translate", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data("baseline\n".utf8).write(to: workspace.appending(path: "notes.md"))

        let taskID = "delegation:translate:land-1"
        let plan = DelegatedWorktreePlan.make(taskID: taskID, attempt: 1, workspace: workspace)
        let created = try #require(DelegatedWorktree.add(workspace: workspace, plan: plan))

        // The worker changes a file and adds one, all inside its own worktree.
        let worktree = URL(filePath: created.worktreePath)
        try Data("changed by worker\n".utf8).write(to: worktree.appending(path: "notes.md"))
        try Data("brand new\n".utf8).write(to: worktree.appending(path: "added.md"))
        #expect(try String(contentsOf: workspace.appending(path: "notes.md"), encoding: .utf8) == "baseline\n")

        // The handle can be rebuilt from what the board row stores, with no extra persisted state.
        let rebuilt = try #require(DelegatedWorktree.handle(
            taskID: taskID,
            attempt: 1,
            workspacePath: workspace.path(percentEncoded: false)
        ))
        #expect(rebuilt.branch == created.branch)
        #expect(rebuilt.worktreePath == created.worktreePath)
        #expect(rebuilt.baseCommit == created.baseCommit)
        #expect(DelegatedWorktree.handle(taskID: taskID, attempt: 2, workspacePath: workspace.path(percentEncoded: false)) == nil)

        // Landing applies the attempt's changes to the workspace and reports success with `nil`.
        #expect(DelegatedWorktree.land(rebuilt) == nil)
        #expect(try String(contentsOf: workspace.appending(path: "notes.md"), encoding: .utf8) == "changed by worker\n")
        #expect(try String(contentsOf: workspace.appending(path: "added.md"), encoding: .utf8) == "brand new\n")

        // A dirty workspace is refused, and the refusal leaves it exactly as it was.
        try Data("local edit\n".utf8).write(to: workspace.appending(path: "notes.md"))
        let refused = DelegatedWorktree.land(rebuilt)
        #expect(refused != nil)
        #expect(try String(contentsOf: workspace.appending(path: "notes.md"), encoding: .utf8) == "local edit\n")

        // Cleanup removes the worktree directory and its branch.
        #expect(DelegatedWorktree.cleanup(rebuilt))
        #expect(!FileManager.default.fileExists(atPath: rebuilt.worktreePath))
        #expect(DelegatedWorktree.handle(
            taskID: taskID,
            attempt: 1,
            workspacePath: workspace.path(percentEncoded: false)
        ) == nil)
        // Cleaning up twice is refused rather than crashing.
        #expect(!DelegatedWorktree.cleanup(rebuilt))
    }


    @Test func delegatedWorktreeLandingRefusesAPatchThatNoLongerApplies() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotWorktreeConflict-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspace = dir.appending(path: "BotWorkspaces/translate", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data("line one\nline two\nline three\n".utf8).write(to: workspace.appending(path: "notes.md"))

        let plan = DelegatedWorktreePlan.make(taskID: "delegation:translate:conflict", attempt: 1, workspace: workspace)
        let handle = try #require(DelegatedWorktree.add(workspace: workspace, plan: plan))
        try Data("line one\nline two changed\nline three\n".utf8)
            .write(to: URL(filePath: handle.worktreePath).appending(path: "notes.md"))

        // The workspace moves on underneath the attempt: the same line is edited and committed, so the
        // workspace is clean again but the attempt's patch no longer applies.
        try Data("line one\nline two edited locally\nline three\n".utf8).write(to: workspace.appending(path: "notes.md"))
        for arguments in [["add", "-A"], ["commit", "-q", "-m", "local edit"]] {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/git")
            process.arguments = arguments
            process.currentDirectoryURL = workspace
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }

        let reason = DelegatedWorktree.land(handle)
        #expect(reason != nil)
        // A refused landing leaves the workspace byte-identical.
        #expect(try String(contentsOf: workspace.appending(path: "notes.md"), encoding: .utf8)
            == "line one\nline two edited locally\nline three\n")
    }


    @Test func delegatedTaskActionsFollowTheRowAndItsWorktree() {
        let landed = DelegatedTaskActions.availability(
            phase: .completed,
            attempt: 1,
            workspacePath: "/tmp/ws",
            worktreeExists: true
        )
        #expect(landed.canLand)
        #expect(landed.canClean)
        #expect(!landed.canRetry)
        #expect(landed.canReveal)

        // A running task has nothing to land yet, and no worktree means nothing to clean.
        let running = DelegatedTaskActions.availability(
            phase: .running,
            attempt: 1,
            workspacePath: "/tmp/ws",
            worktreeExists: true
        )
        #expect(!running.canLand)
        #expect(running.canClean)

        let gone = DelegatedTaskActions.availability(
            phase: .completed,
            attempt: 1,
            workspacePath: "/tmp/ws",
            worktreeExists: false
        )
        #expect(!gone.canLand)
        #expect(!gone.canClean)

        // A failed task retries until the cap; a spent budget does not.
        #expect(DelegatedTaskActions.availability(
            phase: .failed,
            attempt: 2,
            workspacePath: "/tmp/ws",
            worktreeExists: false
        ).canRetry)
        #expect(!DelegatedTaskActions.availability(
            phase: .failed,
            attempt: DelegatedTaskStateMachine.maxAttempts,
            workspacePath: "/tmp/ws",
            worktreeExists: false
        ).canRetry)
        #expect(!DelegatedTaskActions.availability(
            phase: .failed,
            attempt: 1,
            workspacePath: "",
            worktreeExists: false
        ).canReveal)
    }
}


extension ProactiveDispatchTests {

    // MARK: - Automation editing & delegated-task crash recovery


    @Test func automationEditKeepsIdentityAndHistoryAndRejectsBadDrafts() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "CotAutomationEdit-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = CotLocalDatabase(customURL: dir.appending(path: "automation-edit.sqlite3"))
        let created = self.makeAutomationDate(hour: 8, minute: 0)
        let edited = self.makeAutomationDate(hour: 9, minute: 0)
        let service = BotAutomationService(
            database: db,
            butler: CotButlerManager(database: db),
            botStore: AIBotStore(database: db),
            now: { edited }
        )
        let original = try #require(service.create(
            botID: AIBotID.weeklyReport.rawValue,
            title: "周报素材巡检",
            prompt: "把本周片段整理成草稿",
            trigger: .schedule,
            schedule: .daily,
            hour: 9,
            minute: 0,
            now: created
        ))
        // Give it a history an edit must not throw away.
        var ran = original
        ran.lastRunKey = "2026-12-07"
        ran.lastRunAt = created
        ran.runCount = 4
        db.upsertBotAutomation(ran)
        service.reload()

        let updated = try #require(service.update(
            id: original.id,
            draft: BotAutomationDraft(
                botID: AIBotID.butler.rawValue,
                title: "早间巡检",
                prompt: "看看工作区",
                schedule: .weekdays,
                hour: 7,
                minute: 30
            ),
            now: edited
        ))
        #expect(updated.id == original.id)
        #expect(updated.botID == AIBotID.butler.rawValue)
        #expect(updated.title == "早间巡检")
        #expect(updated.scheduleKind == BotAutomationScheduleKind.weekdays.rawValue)
        #expect(updated.hour == 7)
        #expect(updated.minute == 30)
        #expect(updated.runCount == 4)
        #expect(updated.lastRunKey == "2026-12-07")
        #expect(updated.lastRunAt == created)
        #expect(updated.createdAt == created)
        #expect(updated.updatedAt == edited)
        #expect(service.automations.count == 1)
        #expect(db.fetchBotAutomations().first?.title == "早间巡检")

        // A rejected draft writes nothing, and an unknown id is refused.
        #expect(service.update(id: original.id, draft: BotAutomationDraft(botID: "", title: "x", prompt: "y")) == nil)
        #expect(service.update(id: "missing", draft: BotAutomationDraft(
            botID: AIBotID.butler.rawValue,
            title: "x",
            prompt: "y"
        )) == nil)
        #expect(db.fetchBotAutomations().first?.title == "早间巡检")

        // A paused automation stays paused across an edit.
        #expect(service.setPaused(true, id: original.id))
        #expect(service.update(id: original.id, draft: BotAutomationDraft(
            botID: AIBotID.butler.rawValue,
            title: "早间巡检",
            prompt: "看看工作区"
        ))?.isPaused == true)
    }


    @Test func interruptedDelegatedTasksAreRecoveredOnceAndStayRetryable() async throws {
        // The pure rule only touches rows that were still in flight.
        let nowMs: Double = 1_700_000_000_000
        let queued = DelegatedTaskStateMachine.queued(
            id: "delegation:translate:1",
            botID: AIBotID.translate.rawValue,
            title: "翻译发布说明",
            goal: "翻成英文",
            workspacePath: "/tmp/ws",
            nowMs: nowMs
        )
        let running = try #require(DelegatedTaskStateMachine.begin(queued, nowMs: nowMs))
        let recovered = try #require(DelegatedTaskRecovery.recovered(running, nowMs: nowMs + 1_000))
        #expect(recovered.phase == .failed)
        #expect(recovered.failureKind == .interrupted)
        #expect(!DelegatedTaskFailureKind.interrupted.isAutoRetryable)
        #expect(DelegatedTaskStateMachine.canRetry(recovered))
        #expect(DelegatedTaskRecovery.recovered(queued, nowMs: nowMs + 1_000)?.failureKind == .interrupted)
        #expect(DelegatedTaskRecovery.recovered(recovered, nowMs: nowMs + 2_000) == nil)

        // The engine closes out the rows a relaunch left behind, reports each once, and never touches finished ones.
        let fixture = try self.makeDelegationFixture("recovery")
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let (db, butler, botStore, engine) = (fixture.db, fixture.butler, fixture.botStore, fixture.engine)

        let row = CotLocalDatabase.AutonomousTaskRow(
            id: "delegation:translate:stuck",
            botID: AIBotID.translate.rawValue,
            missionKey: "delegated",
            title: "翻译发布说明",
            detail: "执行中",
            deliverableType: "",
            deliverableID: "",
            deliverableTitle: "",
            status: DelegatedTaskPhase.running.rawValue,
            createdAt: Date(timeIntervalSince1970: nowMs / 1000),
            goal: "翻成英文",
            attempt: 1,
            workspacePath: fixture.dir.appending(path: "recovery-ws").path(percentEncoded: false)
        )
        db.upsertAutonomousTask(row)
        db.upsertAutonomousTask(CotLocalDatabase.AutonomousTaskRow(
            id: "delegation:translate:done",
            botID: AIBotID.translate.rawValue,
            missionKey: "delegated",
            title: "已完成的任务",
            detail: "完成",
            deliverableType: "",
            deliverableID: "",
            deliverableTitle: "",
            status: DelegatedTaskPhase.completed.rawValue,
            createdAt: Date(timeIntervalSince1970: nowMs / 1000),
            goal: "",
            attempt: 1
        ))

        #expect(engine.recoverInterruptedDelegatedTasks(butlerManager: butler, botStore: botStore) == 1)
        let stuck = try #require(db.fetchAutonomousTask(id: "delegation:translate:stuck"))
        #expect(stuck.status == DelegatedTaskPhase.failed.rawValue)
        #expect(stuck.failureKind == DelegatedTaskFailureKind.interrupted.rawValue)
        #expect(stuck.reportedAt != nil)
        #expect(db.fetchAutonomousTask(id: "delegation:translate:done")?.status == DelegatedTaskPhase.completed.rawValue)

        // One report per attempt, and a second recovery pass changes nothing.
        let messages = self.butlerMessages(db, butler)
        #expect(messages.count == 1)
        #expect(engine.recoverInterruptedDelegatedTasks(butlerManager: butler, botStore: botStore) == 0)
        #expect(self.butlerMessages(db, butler).count == messages.count)

        // The recovered task can still be retried by hand.
        fixture.log.outcome = .delivered("第二次成了")
        let retried = await engine.retryDelegatedTask(id: stuck.id, botStore: botStore, butlerManager: butler)
        #expect(retried != nil)
        #expect(db.fetchAutonomousTask(id: stuck.id)?.status == DelegatedTaskPhase.completed.rawValue)
    }


    @Test func webUIBundleUsesCoolNeutralPaletteAndToolbarDisplayIconIsTemplate() {
        let webHTML = BeautifulAgentUIBundle.htmlDocument()
        #expect(!webHTML.contains("#c96442"))
        #expect(!webHTML.contains("#f5f4ed"))
        #expect(!webHTML.contains("#e8e6dc"))
        #expect(!webHTML.contains("stickerPreview"))
        #expect(webHTML.contains("bf-scroll-pill"))
        #expect(webHTML.contains("bf-stats"))
        #expect(webHTML.contains("bf-lede"))

        let displayIcon = WorkspaceCenterIcons.displayOptionsIcon()
        #expect(displayIcon.isTemplate)
        #expect(displayIcon.size.width == 18)
        #expect(displayIcon.size.height == 18)
        #expect(webHTML.contains("bui-msg-turn"))
    }


    @Test func performanceQueriesMetadataCacheAndPrecisionVectorIconsWorkCorrectly() throws {
        let fixture = try self.makeDelegationFixture("perf")
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let db = fixture.db

        let now = Date()
        db.replaceMeetingRoomMessagePayloads(
            sessionID: "room-perf",
            entries: [
                (id: "m1", json: "{\"id\":\"m1\",\"text\":\"first\"}", createdAtMs: 1_000),
                (id: "m2", json: "{\"id\":\"m2\",\"text\":\"latest\"}", createdAtMs: 2_000),
            ]
        )
        #expect(db.fetchLastMeetingRoomMessagePayload(sessionID: "room-perf") == "{\"id\":\"m2\",\"text\":\"latest\"}")
        #expect(db.fetchLastMeetingRoomMessagePayload(sessionID: "missing-room") == nil)

        db.upsertAutonomousTask(CotLocalDatabase.AutonomousTaskRow(
            id: "t-old",
            botID: AIBotID.butler.rawValue,
            missionKey: "m",
            title: "old",
            detail: "",
            deliverableType: "",
            deliverableID: "",
            deliverableTitle: "",
            status: "completed",
            createdAt: now.addingTimeInterval(-14 * 24 * 3600)
        ))
        db.upsertAutonomousTask(CotLocalDatabase.AutonomousTaskRow(
            id: "t-recent",
            botID: AIBotID.butler.rawValue,
            missionKey: "m",
            title: "recent",
            detail: "",
            deliverableType: "",
            deliverableID: "",
            deliverableTitle: "",
            status: "completed",
            createdAt: now.addingTimeInterval(-3600)
        ))
        db.upsertAutonomousTask(CotLocalDatabase.AutonomousTaskRow(
            id: "t-failed",
            botID: AIBotID.butler.rawValue,
            missionKey: "m",
            title: "failed",
            detail: "",
            deliverableType: "",
            deliverableID: "",
            deliverableTitle: "",
            status: "failed",
            createdAt: now.addingTimeInterval(-1800)
        ))
        #expect(db.countCompletedAutonomousTasks(since: now.addingTimeInterval(-7 * 24 * 3600)) == 1)

        let rawMeta = CotButlerManager.encodeMetadata(ButlerMessageMetadata(
            receipts: [AppliedActionReceipt(symbolName: "doc.text", summary: "ok")],
            delegationTaskID: "task-cache-1"
        ))
        let firstDecode = CotButlerManager.decodeMetadata(from: rawMeta)
        let secondDecode = CotButlerManager.decodeMetadata(from: rawMeta)
        #expect(firstDecode == secondDecode)
        #expect(firstDecode.delegationTaskID == "task-cache-1")

        let templateIcons = [
            WorkspaceCenterIcons.documentCenterIcon(isActive: false),
            WorkspaceCenterIcons.weeklyReportIcon(isActive: false),
            WorkspaceCenterIcons.analyticsDashboardIcon(isActive: false),
            WorkspaceCenterIcons.terminalIcon(),
            WorkspaceCenterIcons.settingsIcon(),
            WorkspaceCenterIcons.displayOptionsIcon(),
        ]
        for icon in templateIcons {
            #expect(icon.isTemplate)
            #expect(icon.size == NSSize(width: 18, height: 18))
        }
        let activeIcons = [
            WorkspaceCenterIcons.documentCenterIcon(isActive: true),
            WorkspaceCenterIcons.weeklyReportIcon(isActive: true),
            WorkspaceCenterIcons.analyticsDashboardIcon(isActive: true),
        ]
        for icon in activeIcons {
            #expect(!icon.isTemplate)
            #expect(icon.size == NSSize(width: 18, height: 18))
        }
    }
}
