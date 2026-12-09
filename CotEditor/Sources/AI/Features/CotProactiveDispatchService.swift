//
//  CotProactiveDispatchService.swift
//
//  CotEditor
//  https://coteditor.com
//

import AppKit
import Foundation
import Observation

/// User-configurable global proactive messaging & Do-Not-Disturb preferences.
nonisolated struct ProactiveDispatchSettings: Equatable, Sendable {
    var enabled: Bool = true
    var dndEnabled: Bool = true
    var dndStartHour: Int = 23
    var dndEndHour: Int = 8
}


/// Daily per-bot send counter & last-send timestamps persisted in `CotLocalDatabase`.
nonisolated struct ProactiveCooldownLedger: Codable, Equatable, Sendable {
    var dayKey: String = ""
    var sentCountByBot: [String: Int] = [:]
    var lastSentAtByBot: [String: TimeInterval] = [:]
}


/// Lightweight local signal snapshot gathered without triggering network I/O.
nonisolated struct ProactiveSignalSnapshot: Sendable {
    var weeklyFragments: [String] = []
    var hotNewsHeadlines: [String] = []
    var unreadPodcastTitles: [String] = []
    /// Butler tip behind the proactive DM; carries the structured briefing card payload.
    var butlerTip: ProactiveTipItem? = nil
    var butlerName: String = "曜"
    var todayChars: Int = 0
}


/// Workspace events that can make a proactive report due without waiting for the next polling tick.
nonisolated enum ProactiveSignalKind: String, Sendable {
    case documentSaved
    case marketRefreshed
    case harnessSettled
}


/// Pure deterministic scheduling, cooldown, DND, and message-composition rules for proactive DMs.
nonisolated enum ProactiveDispatchPlanner {
    
    static func isWithinDND(hour: Int, start: Int, end: Int) -> Bool {
        let h = ((hour % 24) + 24) % 24
        let s = ((start % 24) + 24) % 24
        let e = ((end % 24) + 24) % 24
        if s == e {
            return false
        }
        if s < e {
            return h >= s && h < e
        }
        return h >= s || h < e
    }
    
    
    static func limits(for level: BotProactiveLevel) -> (maxPerDay: Int, cooldown: TimeInterval) {
        switch level {
            case .off:
                (0, 0)
            case .restrained:
                (1, 4 * 3600)
            case .active:
                (3, 90 * 60)
        }
    }
    
    
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }
    
    
    static func rollover(
        _ ledger: ProactiveCooldownLedger,
        now: Date,
        calendar: Calendar = .current
    ) -> ProactiveCooldownLedger {
        let today = Self.dayKey(for: now, calendar: calendar)
        if ledger.dayKey == today {
            return ledger
        }
        return ProactiveCooldownLedger(
            dayKey: today,
            sentCountByBot: [:],
            lastSentAtByBot: ledger.lastSentAtByBot
        )
    }
    
    
    static func canSend(
        botID: String,
        level: BotProactiveLevel,
        ledger: ProactiveCooldownLedger,
        now: Date,
        calendar: Calendar = .current
    ) -> Bool {
        let (maxPerDay, cooldown) = Self.limits(for: level)
        guard maxPerDay > 0 else { return false }
        let rolled = Self.rollover(ledger, now: now, calendar: calendar)
        if (rolled.sentCountByBot[botID] ?? 0) >= maxPerDay {
            return false
        }
        if let lastSent = rolled.lastSentAtByBot[botID] {
            if now.timeIntervalSince1970 - lastSent < cooldown {
                return false
            }
        }
        return true
    }
    
    
    static func recordingSend(
        _ ledger: ProactiveCooldownLedger,
        botID: String,
        now: Date,
        calendar: Calendar = .current
    ) -> ProactiveCooldownLedger {
        var next = Self.rollover(ledger, now: now, calendar: calendar)
        next.sentCountByBot[botID, default: 0] += 1
        next.lastSentAtByBot[botID] = now.timeIntervalSince1970
        return next
    }
    
    
    static func composeMessage(
        forBotID botID: String,
        botName: String,
        level: BotProactiveLevel,
        signals: ProactiveSignalSnapshot,
        now: Date,
        calendar: Calendar = .current,
        hasUsableAI: Bool = true
    ) -> String? {
        if botID == AIBotID.butler.rawValue {
            guard let tip = signals.butlerTip?.entryText.trimmingCharacters(in: .whitespacesAndNewlines),
                  !tip.isEmpty
            else { return nil }
            return tip
        }
        
        if botID == AIBotID.weeklyReport.rawValue {
            guard !signals.weeklyFragments.isEmpty else { return nil }
            let weekday = calendar.component(.weekday, from: now) // 5=Thu, 6=Fri
            let hour = calendar.component(.hour, from: now)
            let isThuFriAfternoon = (weekday == 5 || weekday == 6) && hour >= 14
            if level == .restrained && !isThuFriAfternoon && signals.weeklyFragments.count < 2 {
                return nil
            }
            return "\(botName)：本周已攒下 \(signals.weeklyFragments.count) 条周报片段，要现在帮你梳理成周报吗？"
        }
        
        if botID == AIBotID.readingCompanion.rawValue {
            if let headline = signals.hotNewsHeadlines.first {
                let clipped = String(headline.trimmingCharacters(in: .whitespacesAndNewlines).prefix(36))
                return "\(botName)：已缓存 \(signals.hotNewsHeadlines.count) 条热点资讯，其中「\(clipped)」值得关注，要聊聊重点吗？"
            }
            if let title = signals.unreadPodcastTitles.first {
                let clipped = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(36))
                return "\(botName)：你订阅的播客有未读更新「\(clipped)」，要看下要点吗？"
            }
            return nil
        }
        
        guard level == .active, hasUsableAI else { return nil }
        if botID == AIBotID.organizeAndMerge.rawValue, !signals.weeklyFragments.isEmpty {
            return "\(botName)：当前有 \(signals.weeklyFragments.count) 条零散工作片段，需要我顺手分类归档吗？"
        }
        if let headline = signals.hotNewsHeadlines.first {
            let clipped = String(headline.trimmingCharacters(in: .whitespacesAndNewlines).prefix(34))
            return "\(botName)：刚才看到「\(clipped)」，有需要我协助拆解的地方随时叫我。"
        }
        return nil
    }
    
    
    /// Parses the persisted proactive switches; every consumer (dispatcher, automations) reads the same rules.
    static func settings(enabledRaw: String, dndRaw: String, startRaw: String, endRaw: String) -> ProactiveDispatchSettings {
        let enabled = enabledRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dnd = dndRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ProactiveDispatchSettings(
            enabled: enabled != "false" && enabled != "0",
            dndEnabled: dnd != "false" && dnd != "0",
            dndStartHour: Int(startRaw) ?? 23,
            dndEndHour: Int(endRaw) ?? 8
        )
    }
    
    
    /// Decodes the persisted cooldown ledger; an unreadable payload resets to an empty ledger.
    static func decodeLedger(_ raw: String) -> ProactiveCooldownLedger {
        guard !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ProactiveCooldownLedger.self, from: data)
        else {
            return ProactiveCooldownLedger()
        }
        return decoded
    }
    
    
    /// Encodes the cooldown ledger for `proactive.cooldownStateJSON`.
    static func encodeLedger(_ ledger: ProactiveCooldownLedger) -> String? {
        guard let data = try? JSONEncoder().encode(ledger) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}


/// Unified per-bot proactive messaging coordinator enforcing cooldowns, daily caps, and Do-Not-Disturb.
@MainActor
@Observable
final class CotProactiveDispatchService {
    
    static let shared = CotProactiveDispatchService()
    
    private let database: CotLocalDatabase
    private let butler: CotButlerManager
    private let botStore: AIBotStore
    private let journalService: ProactiveDailyJournalService
    private let nowProvider: () -> Date
    
    @ObservationIgnored private var schedulerTask: Task<Void, Never>?
    @ObservationIgnored private var signalTask: Task<Void, Never>?
    @ObservationIgnored private var signalObservers: [any NSObjectProtocol] = []

    /// Coalesces bursts of workspace events into a single tick; Do-Not-Disturb and cooldowns still gate delivery.
    private static let signalDebounce: Duration = .milliseconds(1200)


    init(
        database: CotLocalDatabase = .shared,
        butler: CotButlerManager = .shared,
        botStore: AIBotStore = .shared,
        journalService: ProactiveDailyJournalService = .shared,
        now: @escaping () -> Date = { Date() }
    ) {
        self.database = database
        self.butler = butler
        self.botStore = botStore
        self.journalService = journalService
        self.nowProvider = now
    }
    
    
    isolated deinit {
        self.schedulerTask?.cancel()
        self.signalTask?.cancel()
        for observer in self.signalObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }


    func startBackgroundScheduler() {
        guard !CotLocalDatabase.isRunningUnitTests else { return }
        guard self.schedulerTask == nil else { return }
        self.installSignalObservers()

        self.schedulerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard !Task.isCancelled, let self else { return }
            _ = await self.tick(manual: false)

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(900))
                guard !Task.isCancelled else { break }
                _ = await self.tick(manual: false)
            }
        }
    }


    func stop() {
        self.schedulerTask?.cancel()
        self.schedulerTask = nil
        self.signalTask?.cancel()
        self.signalTask = nil
        for observer in self.signalObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.signalObservers.removeAll()
    }


    /// Schedules one debounced tick after a workspace event so a due report lands within seconds instead of minutes.
    /// Every kind currently converges on the same tick; the kind stays so sources can be gated individually later.
    func notifySignal(_ kind: ProactiveSignalKind) {
        guard !self.signalObservers.isEmpty else { return }
        self.signalTask?.cancel()
        self.signalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.signalDebounce)
            guard !Task.isCancelled, let self else { return }
            _ = await self.tick(manual: false)
        }
    }


    /// Subscribes to workspace events that can make a report due; safe to call more than once.
    func installSignalObservers() {
        guard self.signalObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let sources: [(name: Notification.Name, kind: ProactiveSignalKind)] = [
            (Document.DidUpdateChangeMessage.name, .documentSaved),
            (CotMarketService.watchlistQuotesDidRefreshNotification, .marketRefreshed),
            (CotButlerManager.turnDidSettleNotification, .harnessSettled),
        ]
        for source in sources {
            let kind = source.kind
            self.signalObservers.append(center.addObserver(forName: source.name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.notifySignal(kind)
                }
            })
        }
    }
    
    
    func loadSettings() -> ProactiveDispatchSettings {
        ProactiveDispatchPlanner.settings(
            enabledRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled, default: "true"),
            dndRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndEnabled, default: "true"),
            startRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndStartHour, default: "23"),
            endRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndEndHour, default: "8")
        )
    }
    
    
    func loadLedger() -> ProactiveCooldownLedger {
        ProactiveDispatchPlanner.decodeLedger(
            self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveCooldownStateJSON)
        )
    }
    
    
    func saveLedger(_ ledger: ProactiveCooldownLedger) {
        guard let json = ProactiveDispatchPlanner.encodeLedger(ledger) else { return }
        self.database.set(json, forKey: CotLocalDatabase.ConfigKey.proactiveCooldownStateJSON)
    }
    
    
    @discardableResult
    func tick(manual: Bool = false, onlyBotID: String? = nil) async -> [String] {
        let now = self.nowProvider()
        let calendar = Calendar.current
        let settings = self.loadSettings()
        if !manual {
            guard settings.enabled else { return [] }
            let hour = calendar.component(.hour, from: now)
            if settings.dndEnabled && ProactiveDispatchPlanner.isWithinDND(
                hour: hour,
                start: settings.dndStartHour,
                end: settings.dndEndHour
            ) {
                return []
            }
        }
        
        var ledger = ProactiveDispatchPlanner.rollover(self.loadLedger(), now: now, calendar: calendar)
        let targetFilter = onlyBotID ?? (manual ? AIBotID.butler.rawValue : nil)
        let candidates = self.buildCandidates(filterBotID: targetFilter)
        var signals = self.collectSignals(now: now)
        var delivered: [String] = []
        
        for candidate in candidates {
            if !manual, onlyBotID == nil,
               candidate.id != AIBotID.butler.rawValue,
               candidate.id != AIBotID.weeklyReport.rawValue
            {
                // Subordinate Bots report internally via Butler/看板 rather than disturbing the user directly.
                continue
            }
            if !manual {
                guard ProactiveDispatchPlanner.canSend(
                    botID: candidate.id,
                    level: candidate.level,
                    ledger: ledger,
                    now: now,
                    calendar: calendar
                ) else {
                    continue
                }
            }
            if candidate.id == AIBotID.butler.rawValue {
                signals.butlerTip = await self.resolveButlerTip(now: now, signals: signals, manual: manual)
            }
            let effectiveLevel: BotProactiveLevel = manual ? .active : candidate.level
            if !CotLocalDatabase.isRunningUnitTests, self.database === CotLocalDatabase.shared {
                let reports = await CotAutonomousAgentEngine.shared.runProactivePatrol(
                    manual: manual,
                    onlyBotID: candidate.id,
                    butlerManager: self.butler
                )
                if !reports.isEmpty {
                    ledger = ProactiveDispatchPlanner.recordingSend(ledger, botID: candidate.id, now: now, calendar: calendar)
                    delivered.append(candidate.id)
                    continue
                }
            }
            guard let text = ProactiveDispatchPlanner.composeMessage(
                forBotID: candidate.id,
                botName: candidate.name,
                level: effectiveLevel,
                signals: signals,
                now: now,
                calendar: calendar,
                hasUsableAI: candidate.hasUsableAI
            ) else {
                continue
            }
            let countsAsUnread = !ToolbarButlerBotButtonView.isAnyPanelVisible
            var metadata = ButlerMessageMetadata()
            if candidate.id == AIBotID.butler.rawValue, let tip = signals.butlerTip {
                metadata.briefing = tip.briefing.map { Self.attributed($0, toBotID: candidate.id) }
                if let sticker = self.resolveSticker(for: tip) {
                    metadata.stickerID = sticker.id
                    metadata.stickerURL = CotMediaSchemeHandler.stickerURLString(id: sticker.id)
                    metadata.stickerCaption = sticker.searchableSummary
                }
            }
            _ = self.butler.receiveProactiveMessage(
                fromBotID: candidate.id,
                text: text,
                metadata: metadata,
                countsAsUnread: countsAsUnread
            )
            ledger = ProactiveDispatchPlanner.recordingSend(ledger, botID: candidate.id, now: now, calendar: calendar)
            delivered.append(candidate.id)
        }
        
        if !delivered.isEmpty {
            self.saveLedger(ledger)
        }
        return delivered
    }
    
    
    private struct BotCandidate {
        var id: String
        var name: String
        var level: BotProactiveLevel
        var hasUsableAI: Bool
    }
    
    
    private func buildCandidates(filterBotID: String?) -> [BotCandidate] {
        var list: [BotCandidate] = []
        for botID in AIBotID.allCases {
            if let filterBotID, botID.rawValue != filterBotID { continue }
            let cfg = self.botStore.config(for: botID)
            guard cfg.isEnabled else { continue }
            let resolvedCfg = self.botStore.resolvedConfiguration(for: botID)
            list.append(BotCandidate(
                id: botID.rawValue,
                name: self.botStore.resolvedName(for: botID),
                level: cfg.effectiveProactiveLevel(for: botID),
                hasUsableAI: resolvedCfg.isUsable
            ))
        }
        for custom in self.botStore.customBots {
            if let filterBotID, custom.id != filterBotID { continue }
            guard custom.isEnabled else { continue }
            let resolvedCfg = self.botStore.resolvedConfiguration(forBotID: custom.id)
            list.append(BotCandidate(
                id: custom.id,
                name: custom.name,
                level: custom.proactiveLevel,
                hasUsableAI: resolvedCfg.isUsable
            ))
        }
        return list
    }
    
    
    private func collectSignals(now: Date) -> ProactiveSignalSnapshot {
        let rawFragments = self.database.string(forKey: CotLocalDatabase.ConfigKey.weeklyReportFragments)
        let fragments = rawFragments
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        
        var headlines: [String] = []
        let rawNews = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiHotNewsCacheJSON)
        if !rawNews.isEmpty,
           let newsData = rawNews.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([AIHotNewsItem].self, from: newsData)
        {
            headlines = decoded.map(\.title).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        
        var podcastTitles: [String] = []
        let rawPodcast = self.database.string(forKey: CotLocalDatabase.ConfigKey.podcastAgentRemindersJSON)
        if !rawPodcast.isEmpty,
           let podData = rawPodcast.data(using: .utf8),
           let items = try? JSONSerialization.jsonObject(with: podData) as? [[String: Any]]
        {
            podcastTitles = items.compactMap { $0["episodeTitle"] as? String ?? $0["title"] as? String }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        
        let butlerName = self.database.string(forKey: CotLocalDatabase.ConfigKey.butlerName, default: "曜")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let todayChars = (self.database === CotLocalDatabase.shared)
            ? (AnalyticsManager.shared.todayStats.typedChars + AnalyticsManager.shared.todayStats.aiCompletedChars)
            : 0
        
        return ProactiveSignalSnapshot(
            weeklyFragments: fragments,
            hotNewsHeadlines: headlines,
            unreadPodcastTitles: podcastTitles,
            butlerTip: nil,
            butlerName: butlerName.isEmpty ? "曜" : butlerName,
            todayChars: todayChars
        )
    }
    
    
    private func resolveButlerTip(
        now: Date,
        signals: ProactiveSignalSnapshot,
        manual: Bool
    ) async -> ProactiveTipItem? {
        let isShared = (self.database === CotLocalDatabase.shared)
        let journalSignals = ProactiveJournalSignals(
            butlerName: signals.butlerName,
            todayChars: signals.todayChars,
            writingStreakDays: isShared ? AnalyticsManager.shared.writingStreak(referenceDate: now) : 0,
            activeDocTitle: nil,
            watchlist: isShared ? CotMarketService.shared.watchlist : [],
            quotes: isShared ? CotMarketService.shared.quotes : [:],
            unreadPodcasts: isShared ? CotPodcastService.shared.unreadReminders : [],
            recentNews: isShared ? AIHotNewsService.shared.items : [],
            memories: isShared ? CotMemoryStore.shared.memories : [],
            pendingActions: isShared ? AnalyticsManager.shared.actionPredictions : []
        )
        if let tip = await self.journalService.recordProactiveNote(
            signals: journalSignals,
            now: now,
            allowRemoteAI: !CotLocalDatabase.isRunningUnitTests,
            showFloatingTip: manual || self.journalService.tipsEnabled
        ) {
            return tip
        }
        if manual {
            return ProactiveJournalComposer.synthesizeNextTip(
                signals: journalSignals,
                seenKeys: [],
                now: now
            )
        }
        return nil
    }


    /// Names the bot a briefing card speaks for, so its header can show that bot's avatar. Older cards keep
    /// their empty fields and simply render without one.
    static func attributed(_ briefing: ButlerBriefingPayload, toBotID botID: String) -> ButlerBriefingPayload {
        guard briefing.botID == nil else { return briefing }
        var next = briefing
        next.botID = botID
        next.botName = AIBotStore.shared.unifiedBot(id: botID)?.name
        next.botAvatarURL = CotMediaSchemeHandler.botAvatarURLString(botID: botID, revision: 0)
        return next
    }


    /// Attaches a library sticker to the conversational check-in card only; strict semantic search keeps it relevant.
    private func resolveSticker(for tip: ProactiveTipItem) -> StickerAsset? {
        guard !CotLocalDatabase.isRunningUnitTests, self.database === CotLocalDatabase.shared else { return nil }
        guard tip.dedupKey.hasPrefix("checkin:") else { return nil }
        let query = [tip.briefing?.headline, tip.briefing?.body]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !query.isEmpty else { return nil }
        return CotStickerLibraryStore.shared.searchRelevantForReply(
            query: query,
            mood: nil,
            preferredCategories: [],
            limit: 1
        ).first
    }
}


// MARK: - Bot Automations (schedules & triggers)


/// What makes an automation fire.
nonisolated enum BotAutomationTriggerKind: String, Sendable, CaseIterable {
    case schedule
    case event
}


/// Recurrence of a time-based automation; `cron` reads `BotAutomationRecord.cron`.
nonisolated enum BotAutomationScheduleKind: String, Sendable, CaseIterable {
    case hourly
    case daily
    case weekdays
    case weekly
    case cron
}


/// Why an automation round must not run right now.
nonisolated enum BotAutomationBlockReason: String, Sendable {
    case automationsDisabled
    case paused
    case proactiveDisabled
    case doNotDisturb
    case botDisabled
    case busy
    case frequency
}


/// Minimal cron field set (`minute hour * * *`) with `*`, numbers, comma lists, `a-b` ranges and `*/n` steps.
nonisolated struct BotAutomationCronSpec: Equatable, Sendable {

    var minutes: Set<Int>
    var hours: Set<Int>


    static func parse(_ raw: String) -> BotAutomationCronSpec? {
        let fields = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard fields.count == 5 else { return nil }
        // Day-of-month, month and day-of-week stay `*`: a wider dialect would fire on days nobody scheduled.
        guard fields[2] == "*", fields[3] == "*", fields[4] == "*" else { return nil }
        guard let minutes = Self.parseField(fields[0], range: 0...59),
              let hours = Self.parseField(fields[1], range: 0...23)
        else { return nil }
        return BotAutomationCronSpec(minutes: minutes, hours: hours)
    }


    func matches(_ date: Date, calendar: Calendar = .current) -> Bool {
        self.minutes.contains(calendar.component(.minute, from: date))
            && self.hours.contains(calendar.component(.hour, from: date))
    }


    private static func parseField(_ raw: String, range: ClosedRange<Int>) -> Set<Int>? {
        guard !raw.isEmpty else { return nil }
        var values: Set<Int> = []
        for part in raw.split(separator: ",") {
            let piece = part.trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty else { return nil }
            var step = 1
            var body = piece
            if let slash = piece.firstIndex(of: "/") {
                let stepRaw = String(piece[piece.index(after: slash)...])
                body = String(piece[..<slash])
                guard let parsed = Int(stepRaw), parsed >= 1 else { return nil }
                step = parsed
            }
            let bounds: ClosedRange<Int>
            if body == "*" {
                bounds = range
            } else if let dash = body.firstIndex(of: "-") {
                guard let lower = Int(body[..<dash]),
                      let upper = Int(body[body.index(after: dash)...]),
                      range.contains(lower), range.contains(upper), lower <= upper
                else { return nil }
                bounds = lower...upper
            } else {
                guard let value = Int(body), range.contains(value) else { return nil }
                bounds = value...value
            }
            for value in stride(from: bounds.lowerBound, through: bounds.upperBound, by: step) {
                values.insert(value)
            }
        }
        return values.isEmpty ? nil : values
    }
}


/// Pure deterministic rules deciding when an automation is due and whether it may run at all.
nonisolated enum BotAutomationPlanner {

    /// Minimum gap between two event-triggered rounds of the same automation.
    static let eventMinInterval: TimeInterval = 600


    /// Social hierarchy: only the Chief Butler and the Weekly Report Bot may reach the user directly.
    static func canMessageUserDirectly(botID: String) -> Bool {
        botID == AIBotID.butler.rawValue || botID == AIBotID.weeklyReport.rawValue
    }


    /// Builds a validated record; `nil` when the request cannot be honored.
    static func makeRecord(
        id: String = UUID().uuidString,
        botID: String,
        title: String,
        prompt: String,
        trigger: BotAutomationTriggerKind,
        schedule: BotAutomationScheduleKind = .daily,
        hour: Int = 9,
        minute: Int = 0,
        weekday: Int = 2,
        cron: String = "",
        event: ProactiveSignalKind? = nil,
        now: Date = Date()
    ) -> BotAutomationRecord? {
        let cleanBot = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBot.isEmpty, !cleanTitle.isEmpty, !cleanPrompt.isEmpty else { return nil }
        let cleanCron = cron.trimmingCharacters(in: .whitespacesAndNewlines)
        var eventKind = ""
        switch trigger {
            case .event:
                guard let event else { return nil }
                eventKind = event.rawValue
            case .schedule:
                if schedule == .cron, BotAutomationCronSpec.parse(cleanCron) == nil { return nil }
        }
        return BotAutomationRecord(
            id: id,
            botID: cleanBot,
            title: cleanTitle,
            prompt: cleanPrompt,
            triggerKind: trigger.rawValue,
            scheduleKind: schedule.rawValue,
            hour: min(max(hour, 0), 23),
            minute: min(max(minute, 0), 59),
            weekday: min(max(weekday, 1), 7),
            cron: cleanCron,
            eventKind: eventKind,
            isPaused: false,
            lastRunKey: "",
            lastRunAt: nil,
            runCount: 0,
            createdAt: now,
            updatedAt: now
        )
    }


    /// Edits one existing automation from a form draft; `nil` when the draft is rejected or the id is unknown.
    ///
    /// Identity and history survive an edit: id, creation time, run count, and the last-run slot stay as they
    /// were, so editing a schedule never re-fires a slot that already ran.
    static func updatedRecord(existing: BotAutomationRecord, draft: BotAutomationDraft, now: Date) -> BotAutomationRecord? {
        guard let rebuilt = draft.makeRecord(now: now) else { return nil }
        return BotAutomationRecord(
            id: existing.id,
            botID: rebuilt.botID,
            title: rebuilt.title,
            prompt: rebuilt.prompt,
            triggerKind: rebuilt.triggerKind,
            scheduleKind: rebuilt.scheduleKind,
            hour: rebuilt.hour,
            minute: rebuilt.minute,
            weekday: rebuilt.weekday,
            cron: rebuilt.cron,
            eventKind: rebuilt.eventKind,
            isPaused: existing.isPaused,
            lastRunKey: existing.lastRunKey,
            lastRunAt: existing.lastRunAt,
            runCount: existing.runCount,
            createdAt: existing.createdAt,
            updatedAt: now
        )
    }


    /// Slot the schedule currently occupies, or `nil` when this moment is outside every slot it may fire in.
    static func slotKey(
        for record: BotAutomationRecord,
        now: Date,
        calendar: Calendar = .current
    ) -> String? {
        guard record.triggerKind == BotAutomationTriggerKind.schedule.rawValue else { return nil }
        let day = ProactiveDispatchPlanner.dayKey(for: now, calendar: calendar)
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        switch BotAutomationScheduleKind(rawValue: record.scheduleKind) {
            case .hourly:
                guard minute >= min(max(record.minute, 0), 59) else { return nil }
                return "\(day)T\(Self.two(hour))"
            case .daily:
                guard Self.hasReached(hour: hour, minute: minute, of: record) else { return nil }
                return day
            case .weekdays:
                guard (2...6).contains(calendar.component(.weekday, from: now)) else { return nil }
                guard Self.hasReached(hour: hour, minute: minute, of: record) else { return nil }
                return day
            case .weekly:
                guard calendar.component(.weekday, from: now) == min(max(record.weekday, 1), 7) else { return nil }
                guard Self.hasReached(hour: hour, minute: minute, of: record) else { return nil }
                return day
            case .cron:
                guard let spec = BotAutomationCronSpec.parse(record.cron) else { return nil }
                // A poll can land a few seconds either side of a minute, so the previous minute counts too.
                for candidate in [now, now.addingTimeInterval(-60)] where spec.matches(candidate, calendar: calendar) {
                    let candidateDay = ProactiveDispatchPlanner.dayKey(for: candidate, calendar: calendar)
                    let candidateHour = calendar.component(.hour, from: candidate)
                    let candidateMinute = calendar.component(.minute, from: candidate)
                    return "\(candidateDay)T\(Self.two(candidateHour)):\(Self.two(candidateMinute))"
                }
                return nil
            case nil:
                return nil
        }
    }


    static func isScheduleDue(_ record: BotAutomationRecord, now: Date, calendar: Calendar = .current) -> Bool {
        guard let slot = Self.slotKey(for: record, now: now, calendar: calendar) else { return false }
        return record.lastRunKey != slot
    }


    static func matchesEvent(_ record: BotAutomationRecord, kind: ProactiveSignalKind) -> Bool {
        record.triggerKind == BotAutomationTriggerKind.event.rawValue && record.eventKind == kind.rawValue
    }


    static func isEventCooledDown(
        _ record: BotAutomationRecord,
        now: Date,
        interval: TimeInterval = BotAutomationPlanner.eventMinInterval
    ) -> Bool {
        guard let last = record.lastRunAt else { return true }
        return now.timeIntervalSince(last) >= interval
    }


    // MARK: - Calibration

    /// Gaps longer than this are separate working sessions, not one burst of the same signal.
    static let burstGap: TimeInterval = 60 * 60
    /// The calibrated cooldown stays inside these bounds whatever the history says.
    static let eventIntervalRange: ClosedRange<TimeInterval> = 60...3600
    /// Fewer observed gaps than this say nothing about burst rhythm.
    static let minCalibrationGaps = 5
    /// Share of the observed burst gaps a cooldown is meant to swallow.
    static let burstCoverage = 0.9


    /// Recommends an event cooldown from the observed gaps between two runs of the same automation, or
    /// `nil` when the history is thin.
    ///
    /// Policy: swallow the shortest 90% of burst gaps (so one signal burst runs once) while never reaching
    /// into gaps that belong to separate sessions; rounded up to 10 seconds and clamped.
    static func calibrateEventCooldown(gaps: [TimeInterval]) -> TimeInterval? {
        let bursts = gaps.filter { $0 > 0 && $0 <= Self.burstGap }.sorted()
        guard bursts.count >= Self.minCalibrationGaps else { return nil }
        let index = min(bursts.count - 1, Int((Double(bursts.count) * Self.burstCoverage).rounded(.up)) - 1)
        let rounded = (bursts[max(index, 0)] / 10).rounded(.up) * 10
        return min(max(rounded, Self.eventIntervalRange.lowerBound), Self.eventIntervalRange.upperBound)
    }


    /// The reason a round must not run right now; `nil` means it may.
    ///
    /// Automations have their own master switch. The proactive messaging switch only gates a round that
    /// actually reaches the user: a board-only round never interrupts, so it is neither blocked by nor spends
    /// the proactive budget.
    static func blockReason(
        record: BotAutomationRecord,
        now: Date,
        settings: ProactiveDispatchSettings,
        isBotEnabled: Bool,
        isBusy: Bool,
        level: BotProactiveLevel,
        ledger: ProactiveCooldownLedger,
        isAutomationEnabled: Bool = true,
        calendar: Calendar = .current
    ) -> BotAutomationBlockReason? {
        guard isAutomationEnabled else { return .automationsDisabled }
        if record.isPaused { return .paused }
        let reachesUser = Self.canMessageUserDirectly(botID: record.botID)
        if reachesUser, !settings.enabled { return .proactiveDisabled }
        if settings.dndEnabled,
           ProactiveDispatchPlanner.isWithinDND(
               hour: calendar.component(.hour, from: now),
               start: settings.dndStartHour,
               end: settings.dndEndHour
           )
        {
            return .doNotDisturb
        }
        guard isBotEnabled else { return .botDisabled }
        guard !isBusy else { return .busy }
        if reachesUser,
           !ProactiveDispatchPlanner.canSend(
               botID: record.botID,
               level: level,
               ledger: ledger,
               now: now,
               calendar: calendar
           )
        {
            return .frequency
        }
        return nil
    }


    /// System prompt of one unattended round: no greeting, no question back to the user.
    static func systemPrompt(botName: String, title: String) -> String {
        """
        你是 CotEditor 里的 Bot「\(botName)」。这是一次无人值守的自动化例行运行「\(title)」，用户此刻没有在等你回复。
        - 直接完成下面的任务，给出可执行的结论或结果；不寒暄、不反问。
        - 不要调用 ask_user 向用户提问；拿不准就按现有信息继续，并写明原本需要用户拍板。
        - 不要重复上一次运行已经做过的动作。
        """
    }


    /// Compact trigger label of the home automation column.
    static func triggerLabel(for record: BotAutomationRecord) -> String {
        if record.triggerKind == BotAutomationTriggerKind.event.rawValue {
            switch ProactiveSignalKind(rawValue: record.eventKind) {
                case .documentSaved:
                    return AppLanguage.text("文档保存时", en: "On document save")
                case .marketRefreshed:
                    return AppLanguage.text("行情刷新时", en: "On quote refresh")
                case .harnessSettled:
                    return AppLanguage.text("回合结束时", en: "On turn settle")
                case nil:
                    return AppLanguage.text("事件触发", en: "On event")
            }
        }
        let clock = "\(Self.two(min(max(record.hour, 0), 23))):\(Self.two(min(max(record.minute, 0), 59)))"
        switch BotAutomationScheduleKind(rawValue: record.scheduleKind) {
            case .hourly:
                return AppLanguage.text("每小时 :\(Self.two(min(max(record.minute, 0), 59)))", en: "Hourly :\(Self.two(min(max(record.minute, 0), 59)))")
            case .daily:
                return AppLanguage.text("每天 \(clock)", en: "Daily \(clock)")
            case .weekdays:
                return AppLanguage.text("工作日 \(clock)", en: "Weekdays \(clock)")
            case .weekly:
                let names = [
                    AppLanguage.text("周日", en: "Sun"), AppLanguage.text("周一", en: "Mon"),
                    AppLanguage.text("周二", en: "Tue"), AppLanguage.text("周三", en: "Wed"),
                    AppLanguage.text("周四", en: "Thu"), AppLanguage.text("周五", en: "Fri"),
                    AppLanguage.text("周六", en: "Sat"),
                ]
                let index = min(max(record.weekday, 1), 7) - 1
                return AppLanguage.text("每\(names[index]) \(clock)", en: "Weekly \(names[index]) \(clock)")
            case .cron:
                return "cron \(record.cron)"
            case nil:
                return AppLanguage.text("定时", en: "Scheduled")
        }
    }


    private static func hasReached(hour: Int, minute: Int, of record: BotAutomationRecord) -> Bool {
        let targetHour = min(max(record.hour, 0), 23)
        let targetMinute = min(max(record.minute, 0), 59)
        return hour > targetHour || (hour == targetHour && minute >= targetMinute)
    }


    private static func two(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}


/// What the "New Automation" form collects; `makeRecord(now:)` is the single place its fields become a record.
nonisolated struct BotAutomationDraft: Equatable, Sendable {

    var botID: String = ""
    var title: String = ""
    var prompt: String = ""
    var trigger: BotAutomationTriggerKind = .schedule
    var schedule: BotAutomationScheduleKind = .daily
    var hour: Int = 9
    var minute: Int = 0
    var weekday: Int = 2
    var cron: String = ""
    var event: ProactiveSignalKind = .documentSaved


    /// `nil` when the draft cannot be honored; the schedule fields are only read by a schedule trigger.
    func makeRecord(now: Date = Date()) -> BotAutomationRecord? {
        BotAutomationPlanner.makeRecord(
            botID: self.botID,
            title: self.title,
            prompt: self.prompt,
            trigger: self.trigger,
            schedule: self.schedule,
            hour: self.hour,
            minute: self.minute,
            weekday: self.weekday,
            cron: self.cron,
            event: self.trigger == .event ? self.event : nil,
            now: now
        )
    }
}


/// One unattended round an automation asks the harness to run.
nonisolated struct BotAutomationTurnRequest: Sendable {
    var automationID: String
    var botID: String
    var title: String
    var prompt: String
}


/// Runs one automation round; `nil` means no result came back, so nothing is delivered or recorded.
typealias BotAutomationTurnRunner = @MainActor @Sendable (BotAutomationTurnRequest) async -> String?


/// Runs every Bot's automations on their schedules and on workspace events, under the same Do-Not-Disturb,
/// cooldown, and hierarchy rules the proactive dispatcher obeys.
@MainActor
@Observable
final class BotAutomationService {

    static let shared = BotAutomationService()

    /// Slot daemon automation rounds run on; meeting / group-chat fan-out owns slots 1…4.
    static let harnessSlot = 5

    private let database: CotLocalDatabase
    private let butler: CotButlerManager
    private let botStore: AIBotStore
    private let nowProvider: () -> Date

    @ObservationIgnored var turnRunner: BotAutomationTurnRunner = BotAutomationService.liveTurnRunner
    @ObservationIgnored private var schedulerTask: Task<Void, Never>?
    @ObservationIgnored private var signalTask: Task<Void, Never>?
    @ObservationIgnored private var signalObservers: [any NSObjectProtocol] = []

    private(set) var automations: [BotAutomationRecord] = []
    private(set) var revision: Int = 0

    private static let pollInterval: Duration = .seconds(60)
    private static let signalDebounce: Duration = .milliseconds(1200)


    init(
        database: CotLocalDatabase = .shared,
        butler: CotButlerManager = .shared,
        botStore: AIBotStore = .shared,
        now: @escaping () -> Date = { Date() }
    ) {
        self.database = database
        self.butler = butler
        self.botStore = botStore
        self.nowProvider = now
        self.reload()
    }


    isolated deinit {
        self.schedulerTask?.cancel()
        self.signalTask?.cancel()
        for observer in self.signalObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }


    // MARK: - CRUD

    /// Master switch of every automation round; independent of the proactive messaging switch.
    var isEnabled: Bool {
        get {
            let raw = self.database.string(forKey: CotLocalDatabase.ConfigKey.botAutomationsEnabled, default: "true")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return raw != "false" && raw != "0"
        }
        set {
            self.database.set(newValue ? "true" : "false", forKey: CotLocalDatabase.ConfigKey.botAutomationsEnabled)
        }
    }


    func reload() {
        let fetched = self.database.fetchBotAutomations()
        guard fetched != self.automations else { return }
        self.automations = fetched
        self.revision &+= 1
    }


    @discardableResult
    func create(
        botID: String,
        title: String,
        prompt: String,
        trigger: BotAutomationTriggerKind,
        schedule: BotAutomationScheduleKind = .daily,
        hour: Int = 9,
        minute: Int = 0,
        weekday: Int = 2,
        cron: String = "",
        event: ProactiveSignalKind? = nil,
        now: Date? = nil
    ) -> BotAutomationRecord? {
        self.create(draft: BotAutomationDraft(
            botID: botID,
            title: title,
            prompt: prompt,
            trigger: trigger,
            schedule: schedule,
            hour: hour,
            minute: minute,
            weekday: weekday,
            cron: cron,
            event: event ?? .documentSaved
        ), now: now)
    }


    /// Persists a form draft; `nil` when the draft is rejected, in which case nothing is written.
    @discardableResult
    func create(draft: BotAutomationDraft, now: Date? = nil) -> BotAutomationRecord? {
        guard let record = draft.makeRecord(now: now ?? self.nowProvider()) else { return nil }
        self.database.upsertBotAutomation(record)
        self.reload()
        return record
    }


    /// Persists an edited draft over an existing automation; `nil` when the id is unknown or the draft is rejected,
    /// in which case nothing is written.
    @discardableResult
    func update(id: String, draft: BotAutomationDraft, now: Date? = nil) -> BotAutomationRecord? {
        guard let existing = self.automations.first(where: { $0.id == id }),
              let record = BotAutomationPlanner.updatedRecord(
                  existing: existing,
                  draft: draft,
                  now: now ?? self.nowProvider()
              )
        else { return nil }
        self.database.upsertBotAutomation(record)
        self.reload()
        return record
    }


    @discardableResult
    func setPaused(_ paused: Bool, id: String) -> Bool {
        guard var record = self.automations.first(where: { $0.id == id }) else { return false }
        record.isPaused = paused
        record.updatedAt = self.nowProvider()
        self.database.upsertBotAutomation(record)
        self.reload()
        return true
    }


    @discardableResult
    func delete(id: String) -> Bool {
        let removed = self.database.deleteBotAutomation(id: id)
        if removed { self.reload() }
        return removed
    }


    // MARK: - Scheduling

    func startBackgroundScheduler() {
        guard !CotLocalDatabase.isRunningUnitTests else { return }
        guard self.schedulerTask == nil else { return }
        self.installSignalObservers()
        self.reload()

        self.schedulerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled, let self else { break }
                _ = await self.runDue(now: self.nowProvider())
            }
        }
    }


    func stop() {
        self.schedulerTask?.cancel()
        self.schedulerTask = nil
        self.signalTask?.cancel()
        self.signalTask = nil
        for observer in self.signalObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.signalObservers.removeAll()
    }


    /// Subscribes to the workspace events an automation may trigger on; safe to call more than once.
    func installSignalObservers() {
        guard self.signalObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let sources: [(name: Notification.Name, kind: ProactiveSignalKind)] = [
            (Document.DidUpdateChangeMessage.name, .documentSaved),
            (CotMarketService.watchlistQuotesDidRefreshNotification, .marketRefreshed),
            (CotButlerManager.turnDidSettleNotification, .harnessSettled),
        ]
        for source in sources {
            let kind = source.kind
            self.signalObservers.append(center.addObserver(forName: source.name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.notifySignal(kind)
                }
            })
        }
    }


    /// Coalesces a burst of workspace events into one debounced pass; cooldowns still gate every round.
    func notifySignal(_ kind: ProactiveSignalKind) {
        guard !self.signalObservers.isEmpty else { return }
        self.signalTask?.cancel()
        self.signalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.signalDebounce)
            guard !Task.isCancelled, let self else { return }
            _ = await self.runEvent(kind, now: self.nowProvider())
        }
    }


    // MARK: - Running

    /// Runs every schedule that is due; returns the automation ids that actually completed a round.
    @discardableResult
    func runDue(now: Date = Date()) async -> [String] {
        self.reload()
        var ran: [String] = []
        for record in self.automations where BotAutomationPlanner.isScheduleDue(record, now: now) {
            if await self.execute(record, now: now) { ran.append(record.id) }
        }
        return ran
    }


    /// Runs every automation listening to `kind`; returns the automation ids that actually completed a round.
    @discardableResult
    func runEvent(_ kind: ProactiveSignalKind, now: Date = Date()) async -> [String] {
        self.reload()
        var ran: [String] = []
        for record in self.automations
        where BotAutomationPlanner.matchesEvent(record, kind: kind)
            && BotAutomationPlanner.isEventCooledDown(record, now: now, interval: self.eventMinInterval)
        {
            if await self.execute(record, now: now) { ran.append(record.id) }
        }
        return ran
    }


    private func execute(_ record: BotAutomationRecord, now: Date) async -> Bool {
        let calendar = Calendar.current
        var ledger = ProactiveDispatchPlanner.rollover(self.loadLedger(), now: now, calendar: calendar)
        let reason = BotAutomationPlanner.blockReason(
            record: record,
            now: now,
            settings: self.loadSettings(),
            isBotEnabled: self.isBotEnabled(record.botID),
            isBusy: self.isBusy,
            level: self.level(for: record.botID),
            ledger: ledger,
            isAutomationEnabled: self.isEnabled,
            calendar: calendar
        )
        guard reason == nil else { return false }

        let text = await self.turnRunner(BotAutomationTurnRequest(
            automationID: record.id,
            botID: record.botID,
            title: record.title,
            prompt: record.prompt
        ))
        guard let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty else { return false }

        if BotAutomationPlanner.canMessageUserDirectly(botID: record.botID) {
            let countsAsUnread = !ToolbarButlerBotButtonView.isAnyPanelVisible
            _ = self.butler.receiveProactiveMessage(
                fromBotID: record.botID,
                text: clean,
                metadata: ButlerMessageMetadata(),
                countsAsUnread: countsAsUnread
            )
            ledger = ProactiveDispatchPlanner.recordingSend(ledger, botID: record.botID, now: now, calendar: calendar)
            self.saveLedger(ledger)
        } else {
            // A subordinate Bot never opens a DM: its round lands on the Bot board instead.
            self.database.upsertAutonomousTask(CotLocalDatabase.AutonomousTaskRow(
                id: "automation:\(record.id):\(Int(now.timeIntervalSince1970))",
                botID: record.botID,
                missionKey: "automation",
                title: record.title,
                detail: String(clean.prefix(600)),
                deliverableType: "",
                deliverableID: "",
                deliverableTitle: "",
                status: "completed",
                createdAt: now
            ))
        }
        self.recordRun(record, now: now, calendar: calendar)
        return true
    }


    private func recordRun(_ record: BotAutomationRecord, now: Date, calendar: Calendar) {
        var next = record
        next.lastRunAt = now
        next.runCount += 1
        next.lastRunKey = BotAutomationPlanner.slotKey(for: record, now: now, calendar: calendar) ?? record.lastRunKey
        next.updatedAt = now
        self.database.upsertBotAutomation(next)
        self.reload()
    }


    // MARK: - Gates

    /// The calibrated event cooldown; the shipped 600 seconds unless the owner adopted another one.
    var eventMinInterval: TimeInterval {
        PolicyKnob.double(
            raw: self.database.string(forKey: CotLocalDatabase.ConfigKey.botAutomationEventInterval),
            fallback: BotAutomationPlanner.eventMinInterval,
            range: BotAutomationPlanner.eventIntervalRange
        )
    }


    /// A turn in flight, or a Needs-you question still waiting for an answer.
    private var isBusy: Bool {
        self.butler.isStreaming || self.butler.needsYouStates.values.contains { $0.status == "pending" }
    }


    private func isBotEnabled(_ botID: String) -> Bool {
        if let builtIn = AIBotID(rawValue: botID) {
            return self.botStore.config(for: builtIn).isEnabled
        }
        return self.botStore.customBots.first(where: { $0.id == botID })?.isEnabled ?? false
    }


    private func level(for botID: String) -> BotProactiveLevel {
        if let builtIn = AIBotID(rawValue: botID) {
            return self.botStore.config(for: builtIn).effectiveProactiveLevel(for: builtIn)
        }
        return self.botStore.customBots.first(where: { $0.id == botID })?.proactiveLevel ?? .off
    }


    private func loadSettings() -> ProactiveDispatchSettings {
        ProactiveDispatchPlanner.settings(
            enabledRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled, default: "true"),
            dndRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndEnabled, default: "true"),
            startRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndStartHour, default: "23"),
            endRaw: self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndEndHour, default: "8")
        )
    }


    private func loadLedger() -> ProactiveCooldownLedger {
        ProactiveDispatchPlanner.decodeLedger(
            self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveCooldownStateJSON)
        )
    }


    private func saveLedger(_ ledger: ProactiveCooldownLedger) {
        guard let json = ProactiveDispatchPlanner.encodeLedger(ledger) else { return }
        self.database.set(json, forKey: CotLocalDatabase.ConfigKey.proactiveCooldownStateJSON)
    }


    // MARK: - Production Turn Runner

    /// One unattended round on a warm harness daemon of its own, so a running chat turn is never cancelled.
    static let liveTurnRunner: BotAutomationTurnRunner = { request in
        guard !CotLocalDatabase.isRunningUnitTests else { return nil }
        let kernel = PiKernelManager.shared
        guard kernel.canRunRPC else { return nil }
        let botStore = AIBotStore.shared
        guard let bot = botStore.unifiedBot(id: request.botID), bot.isEnabled else { return nil }
        let configuration = botStore.resolvedConfiguration(forBotID: request.botID)
        guard configuration.isUsable else { return nil }
        guard let endpoint = BotAutomationService.endpointProfile(for: bot, botStore: botStore) else { return nil }
        do {
            let result = try await kernel.runRPCTurn(
                channel: .butler,
                logicalSessionKey: "automation:\(request.botID):\(request.automationID)",
                systemPrompt: BotAutomationPlanner.systemPrompt(botName: bot.name, title: request.title),
                userPrompt: request.prompt,
                endpointProfile: endpoint,
                configuration: configuration,
                concurrentSlot: BotAutomationService.harnessSlot,
                botID: AIBotID(rawValue: request.botID),
                onEvent: { event in
                    switch event {
                        case .needsYou(let question):
                            BotAutomationService.recordNeedsYou(question, bot: bot)
                        case .needsYouClosed(let id):
                            CotButlerManager.shared.expireNeedsYou(requestID: id)
                        default:
                            break
                    }
                }
            )
            let clean = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return (result.aborted || clean.isEmpty) ? nil : clean
        } catch {
            return nil
        }
    }


    private static func endpointProfile(for bot: UnifiedBotDescriptor, botStore: AIBotStore) -> AIEndpointProfile? {
        if let builtIn = bot.builtInID {
            return botStore.resolvedEndpointProfile(for: builtIn)
        }
        let profiles = AIEndpointStore.profiles
        if let targetID = bot.customProfile?.endpointID,
           let matched = profiles.first(where: { $0.id == targetID })
        {
            return matched
        }
        let activeID = AIEndpointStore.activeID ?? profiles.first?.id
        return profiles.first(where: { $0.id == activeID }) ?? profiles.first
    }


    /// An unattended round may still raise a blocking question; it joins the same Needs-you queue, tagged with its bot.
    private static func recordNeedsYou(_ request: PiExtensionUIRequest, bot: UnifiedBotDescriptor) {
        let butler = CotButlerManager.shared
        guard !butler.activeSessionID.isEmpty else { return }
        butler.recordNeedsYouRequest(
            request,
            sessionID: butler.activeSessionID,
            askerBotID: bot.id,
            askerName: bot.name,
            askerSlot: Self.harnessSlot
        )
    }
}
