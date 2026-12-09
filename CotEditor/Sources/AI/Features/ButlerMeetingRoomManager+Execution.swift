//
//  ButlerMeetingRoomManager+Execution.swift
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
import SQLite3


// MARK: - Parallel Turn Fan-Out

/// Sticker counters of one meeting turn.
///
/// Passed **by value** into every concurrent bot turn and handed back in its result, so no `inout`
/// state is ever shared between tasks; the caller merges the deltas back in speaking order.
nonisolated struct StickerTurnState: Equatable, Sendable {

    var stickerOnlyCount: Int = 0
    var stickersUsedInTurn: Int = 0
}


/// One bot reply produced inside a turn.
nonisolated struct MeetingTurnReport: Equatable, Sendable {

    let botID: String
    let messageID: String
    let name: String
    let text: String
}


/// Pure, deterministic rules of the parallel meeting fan-out: who speaks, which speaker owns which
/// sticker slot, and how results are put back into speaking order.
nonisolated enum MeetingTurnFanOut {

    /// A bot picked to speak in this turn, in speaking order.
    struct Speaker: Equatable, Sendable {
        let botID: String
        let mustReply: Bool
    }

    /// One prepared concurrent turn: who speaks, what it may see, and the sticker slots it owns.
    struct Turn: Sendable {
        let bot: UnifiedBotDescriptor
        let context: ButlerMeetingRoomManager.MeetingTurnContext
        let stickerSeed: StickerTurnState
    }

    /// What one bot turn produced.
    struct Result: Sendable {
        let report: MeetingTurnReport?
        let stickerState: StickerTurnState
    }

    /// A finished turn tagged with its speaking position (completion order is not speaking order).
    struct Outcome: Sendable {
        let index: Int
        let report: MeetingTurnReport?
        let stickerState: StickerTurnState
    }

    /// Hard per-turn sticker cap shared by every budget decision.
    static let maxStickersPerTurn = 2


    /// Pre-decides the speaking roster of an all-hands turn.
    ///
    /// The serial loop used to stop on `reports.count`, which only exists after bots ran. Parallel
    /// turns must fix the roster up front, so the same caps are applied to the candidate prefix.
    static func allHandsSpeakers(
        candidateBotIDs: [String],
        isExplicitAllHands: Bool,
        isProgress: Bool,
        remoteEnabled: Bool,
        guaranteedActiveCount: Int
    ) -> [Speaker] {
        let maxSubordinateSpeakers = isExplicitAllHands ? candidateBotIDs.count : 3
        let cap: Int
        if remoteEnabled && !isExplicitAllHands {
            cap = maxSubordinateSpeakers
        } else if !remoteEnabled && !isProgress {
            cap = 2
        } else {
            cap = candidateBotIDs.count
        }
        return candidateBotIDs.prefix(max(0, cap)).enumerated().map { index, botID in
            Speaker(botID: botID, mustReply: index < guaranteedActiveCount)
        }
    }


    /// Reserves sticker slots by speaking order: speaker `i` starts as if the `i` earlier speakers
    /// had each spent one, so the whole turn can never exceed ``maxStickersPerTurn``.
    static func stickerStates(
        speakerCount: Int,
        base: StickerTurnState,
        maxStickers: Int = maxStickersPerTurn
    ) -> [StickerTurnState] {
        (0..<max(0, speakerCount)).map { index in
            StickerTurnState(
                stickerOnlyCount: base.stickerOnlyCount + index,
                stickersUsedInTurn: base.stickersUsedInTurn + index
            )
        }
    }


    /// Folds the per-speaker deltas back into the turn totals, in speaking order.
    static func mergedStickerState(
        base: StickerTurnState,
        seeds: [StickerTurnState],
        finals: [StickerTurnState]
    ) -> StickerTurnState {
        var merged = base
        for (seed, final) in zip(seeds, finals) {
            merged.stickerOnlyCount += max(0, final.stickerOnlyCount - seed.stickerOnlyCount)
            merged.stickersUsedInTurn += max(0, final.stickersUsedInTurn - seed.stickersUsedInTurn)
        }
        return merged
    }


    /// Puts finished turns back into speaking order.
    static func orderedOutcomes(_ outcomes: [Outcome]) -> [Outcome] {
        outcomes.sorted { $0.index < $1.index }
    }


    /// Re-sorts this turn's bot messages into speaking order (parallel turns append in completion
    /// order). Messages outside the turn keep their position.
    static func reorderedMessages(
        _ messages: [MeetingRoomMessage],
        turnMessageIDs: [String]
    ) -> [MeetingRoomMessage] {
        let turnIDs = Set(turnMessageIDs)
        guard let anchor = messages.firstIndex(where: { turnIDs.contains($0.id) }) else { return messages }
        var byID: [String: MeetingRoomMessage] = [:]
        for message in messages where turnIDs.contains(message.id) {
            byID[message.id] = message
        }
        let ordered = turnMessageIDs.compactMap { byID[$0] }
        guard ordered.count > 1 else { return messages }

        var rest = messages
        rest.removeAll { turnIDs.contains($0.id) }
        rest.insert(contentsOf: ordered, at: min(anchor, rest.count))
        return rest
    }
}


/// Pure, deterministic post-hoc de-duplication of one fan-out round's bot replies.
///
/// Concurrent bots cannot see each other's in-flight replies, so a progress check can end up with
/// several bots saying the same thing. This decides — with no model call, no randomness, and no clock —
/// which replies merely repeat an earlier speaker and must therefore be dropped.
nonisolated enum MeetingReplyDeduplication {

    /// Character-bigram Jaccard similarity at or above which a reply counts as a repeat.
    static let similarityThreshold: Double = 0.6


    /// Lowercases the text and drops every whitespace, punctuation, and symbol character, so two
    /// replies that differ only in spacing, casing, or punctuation compare as identical.
    static func normalizedText(_ text: String) -> String {
        let scalars = text.lowercased().unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.punctuationCharacters.contains(scalar)
                && !CharacterSet.symbols.contains(scalar)
        }
        return String(String.UnicodeScalarView(scalars))
    }


    /// Character bigrams of an already normalized text; empty for texts shorter than two characters.
    static func bigrams(of normalized: String) -> Set<String> {
        let characters = Array(normalized)
        guard characters.count >= 2 else { return [] }
        return Set((0..<(characters.count - 1)).map { String([characters[$0], characters[$0 + 1]]) })
    }


    /// Jaccard similarity (`0...1`) of two replies' normalized character bigrams. Identical non-empty
    /// texts score `1` even when they are too short to own a bigram; an empty text never matches.
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let left = self.normalizedText(lhs)
        let right = self.normalizedText(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        guard left != right else { return 1 }
        let leftBigrams = self.bigrams(of: left)
        let rightBigrams = self.bigrams(of: right)
        guard !leftBigrams.isEmpty, !rightBigrams.isEmpty else { return 0 }
        let union = leftBigrams.union(rightBigrams).count
        guard union > 0 else { return 0 }
        return Double(leftBigrams.intersection(rightBigrams).count) / Double(union)
    }


    /// Whether `candidate` repeats `earlier` at or above `threshold`.
    static func isDuplicate(_ candidate: String, of earlier: String, threshold: Double = Self.similarityThreshold) -> Bool {
        self.similarity(candidate, earlier) >= threshold
    }


    /// Indices of the replies to drop, in speaking order: the first speaker keeps its text, and every
    /// later reply that repeats a **kept** reply is dropped. Blank replies are always kept.
    static func droppedIndices(in texts: [String], threshold: Double = Self.similarityThreshold) -> Set<Int> {
        var kept: [String] = []
        var dropped: Set<Int> = []
        for (index, text) in texts.enumerated() {
            if kept.contains(where: { self.isDuplicate(text, of: $0, threshold: threshold) }) {
                dropped.insert(index)
            } else {
                kept.append(text)
            }
        }
        return dropped
    }


    // MARK: - Calibration

    /// Candidate thresholds the calibration report steps through.
    static let calibrationCandidates: [Double] = [0.5, 0.55, 0.6, 0.65, 0.7, 0.8, 0.9]
    /// A calibration never recommends dropping more than this share of the observed replies.
    static let maxToleratedDropShare: Double = 0.15
    /// Two replies this close to the current threshold are worth a human look.
    static let borderlineBand: Double = 0.05
    /// Fewer rounds than this carry no signal.
    static let minCalibrationRounds = 3


    /// One stored reply pair whose similarity sits close enough to the threshold to deserve a look.
    nonisolated struct BorderlinePair: Equatable, Sendable {

        var similarity: Double
        var earlier: String
        var candidate: String
    }


    /// What the stored meeting history says about the current threshold. There is no ground truth for
    /// "these two replies said the same thing", so this is decision support, never an automatic change.
    nonisolated struct Calibration: Equatable, Sendable {

        var roundCount: Int
        var replyCount: Int
        /// Share of replies dropped at the current threshold.
        var droppedShare: Double
        var borderline: [BorderlinePair]
        /// `nil` when the history is too thin to say anything.
        var recommendedThreshold: Double?
    }


    /// Groups stored bot replies into fan-out rounds: consecutive replies from different bots that land
    /// within `roundWindow` of each other. The room stores no round id, so this is a stated heuristic.
    static func rounds(from messages: [MeetingRoomMessage], roundWindow: TimeInterval = 120) -> [[String]] {
        var rounds: [[String]] = []
        var current: [String] = []
        var lastBotID: String?
        var lastAtMs: Double = 0

        func closeRound() {
            if current.count >= 2 { rounds.append(current) }
            current = []
            lastBotID = nil
        }

        for message in messages.sorted(by: { $0.createdAtMs < $1.createdAtMs }) {
            guard message.role == "bot", message.status != "error" else {
                closeRound()
                continue
            }
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let botID = message.botID ?? message.botName ?? message.id
            if let lastBotID, lastBotID == botID || message.createdAtMs - lastAtMs > roundWindow * 1000 {
                closeRound()
            }
            current.append(text)
            lastBotID = botID
            lastAtMs = message.createdAtMs
        }
        closeRound()
        return rounds
    }


    /// Measures how much each candidate threshold would drop in the stored rounds.
    ///
    /// Policy: recommend the **lowest** candidate that still drops no more than `maxToleratedDropShare`
    /// of the replies — drop as many repeats as a 15% budget allows, and back off when the budget is blown.
    static func calibration(rounds: [[String]], currentThreshold: Double = Self.similarityThreshold) -> Calibration {
        let replies = rounds.flatMap { $0 }
        guard rounds.count >= Self.minCalibrationRounds, !replies.isEmpty else {
            return Calibration(roundCount: rounds.count, replyCount: replies.count, droppedShare: 0, borderline: [], recommendedThreshold: nil)
        }
        func dropShare(_ threshold: Double) -> Double {
            let dropped = rounds.reduce(0) { $0 + self.droppedIndices(in: $1, threshold: threshold).count }
            return Double(dropped) / Double(replies.count)
        }
        var borderline: [BorderlinePair] = []
        for round in rounds {
            for (index, candidate) in round.enumerated() where index > 0 {
                for earlier in round[..<index] {
                    let value = self.similarity(candidate, earlier)
                    if abs(value - currentThreshold) <= Self.borderlineBand {
                        borderline.append(BorderlinePair(similarity: value, earlier: earlier, candidate: candidate))
                    }
                }
            }
        }
        let recommended = Self.calibrationCandidates.first { dropShare($0) <= Self.maxToleratedDropShare }
        return Calibration(
            roundCount: rounds.count,
            replyCount: replies.count,
            droppedShare: dropShare(currentThreshold),
            borderline: borderline.sorted { $0.similarity > $1.similarity }.prefix(5).map { $0 },
            recommendedThreshold: recommended
        )
    }
}


/// Pure, deterministic harness-routing rules of one meeting fan-out: which speaker owns which stable
/// daemon slot, and whether a bot turn may run on the harness at all.
nonisolated enum MeetingHarnessRouting {

    /// Extra slot daemons one channel may keep alive at the same time.
    static var slotBudget: Int { PiRPCRuntime.TimeoutPolicy.default.maxConcurrentSlotDaemons }


    /// Stable 1-based slot per speaker in speaking order; `nil` marks a speaker beyond the budget,
    /// which must stay on `AIService`. The slot never changes inside one turn.
    static func slots(speakerCount: Int, budget: Int = MeetingHarnessRouting.slotBudget) -> [Int?] {
        (0..<max(0, speakerCount)).map { index in
            let slot = index + 1
            return slot <= max(0, budget) ? slot : nil
        }
    }


    /// Slot of a standalone turn (e.g. the butler wrap-up that runs after the fan-out settled).
    static func standaloneSlot(budget: Int = MeetingHarnessRouting.slotBudget) -> Int? {
        self.slots(speakerCount: 1, budget: budget).first ?? nil
    }


    /// A turn may run on the harness only when the user has not forced `AIService`, a harness binary
    /// is available, an endpoint profile resolves, and the speaker owns a slot inside the budget.
    static func shouldUseHarness(
        isEnabled: Bool,
        isAvailable: Bool,
        hasEndpointProfile: Bool,
        slot: Int?
    ) -> Bool {
        guard isEnabled, isAvailable, hasEndpointProfile, let slot else { return false }
        return slot >= 1
    }
}


/// Everything one meeting bot turn needs to run on a warm harness daemon.
nonisolated struct MeetingHarnessTurnRequest: Sendable {

    let botID: String
    let logicalSessionKey: String
    let systemPrompt: String
    var userPrompt: String
    let configuration: AIConfiguration
    let endpointProfile: AIEndpointProfile
    let slot: Int
}


/// Runs one meeting bot turn on the harness. Throwing means "fall back to `AIService`" — a meeting
/// turn never fails because the harness did.
typealias MeetingHarnessTurnRunner = @MainActor @Sendable (
    MeetingHarnessTurnRequest,
    @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
) async throws -> PiAgentRunResult


/// What one meeting harness turn consumed, handed to the usage recorder.
nonisolated struct MeetingHarnessUsageRecord: Sendable, Equatable {

    let feature: String
    let model: String
    let provider: String
    let inputTokens: Int
    let outputTokens: Int
    let latencyMs: Int
    let success: Bool
}


/// Builds the usage record of one meeting harness turn.
///
/// The harness reports no token counts, so both sides are estimated from the prompts and the reply —
/// the same accounting the butler's own Pi RPC turns use.
@MainActor
enum MeetingHarnessUsage {

    static func record(
        botID: String,
        configuration: AIConfiguration,
        endpointProfile: AIEndpointProfile,
        systemPrompt: String,
        userPrompt: String,
        result: PiAgentRunResult,
        latencyMs: Int
    ) -> MeetingHarnessUsageRecord {
        MeetingHarnessUsageRecord(
            feature: "meeting_\(botID)",
            model: configuration.model,
            provider: "Pi RPC · \(endpointProfile.endpoint.label)",
            inputTokens: AINextTokenPredictor.estimateTokens(in: systemPrompt + "\n" + userPrompt),
            outputTokens: AINextTokenPredictor.estimateTokens(in: result.text + "\n" + result.thinking),
            latencyMs: max(1, latencyMs),
            success: !result.aborted && !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }
}


extension ButlerMeetingRoomManager {

    struct MeetingTurnContext: Sendable {
        let rawPrompt: String
        let llmPrompt: String
        let currentUserMessageID: String
        let userSentSticker: Bool
        let userSticker: StickerAsset?
        let isProgressCheck: Bool
        let isMentioned: Bool
        let mustRespond: Bool
        let isButlerSynthesis: Bool
        let delegatedFromButler: Bool
        let shouldRefresh: Bool
        let generation: UInt64
        let allowRemoteAI: Bool
        let telemetryMap: [AIBotID: MeetingBotDailyTelemetry]
        let subordinateReports: [MeetingTurnReport]
        /// `nil` reads the live room (butler synthesis). Fan-out turns carry a snapshot taken before
        /// the parallel turn started, so concurrent bots never see each other's in-flight replies.
        var historySnapshot: [MeetingRoomMessage]? = nil
    }
    
    
    func runMeetingDispatch(
        rawPrompt: String,
        llmPrompt: String,
        userMessageID: String,
        userSentSticker: Bool,
        userSticker: StickerAsset? = nil,
        explicitBotID: String?,
        generation: UInt64,
        allowRemoteAI: Bool,
        botStore: AIBotStore
    ) async {
        let telemetryMap = self.collectDailyTelemetryByBot()
        let activeTodayBots = Set(telemetryMap.values.filter { $0.todayCallCount > 0 }.map(\.botID))
        let selectedSet = Set(self.activeParticipantIDs)
        let enabledBuiltIns = AIBotID.allCases.filter {
            ($0 == .butler || botStore.config(for: $0).isEnabled) && selectedSet.contains($0.rawValue)
        }
        var customAliases: [AIBotID: [String]] = [:]
        for botID in enabledBuiltIns where botID != .butler {
            customAliases[botID] = [botStore.resolvedName(for: botID), botStore.resolvedNickname(for: botID)]
        }
        
        // Check if an explicit or @mentioned custom Bot (within the current group) is targeted
        let allUnified = botStore.allUnifiedBots(includeDisabled: false)
        let inGroupCustomBots = allUnified.filter { !$0.isBuiltIn && selectedSet.contains($0.id) }
        let validatedExplicitBotID = explicitBotID.flatMap { selectedSet.contains($0) ? $0 : nil }
        let customMentions = Self.detectMentionedCustomBots(
            in: rawPrompt,
            explicitBotID: validatedExplicitBotID,
            customBots: inGroupCustomBots
        )
        
        let explicitBuiltIn = validatedExplicitBotID.flatMap(AIBotID.init(rawValue:))
        let plan = MeetingRoomRouter.parsePrompt(
            rawPrompt,
            explicitBotID: explicitBuiltIn,
            butlerAliases: [CotButlerManager.shared.name, CotButlerManager.shared.nickname, "总管", "Butler"],
            availableBots: enabledBuiltIns,
            activeTodayBots: activeTodayBots,
            customBotAliases: customAliases,
            userSentSticker: userSentSticker
        )
        
        let isProgress = MeetingRoomRouter.isProgressCheckIntent(rawPrompt, userSentSticker: userSentSticker)
        var stickerState = StickerTurnState()
        
        if !customMentions.isEmpty && explicitBuiltIn == nil && plan.mentionedBots.isEmpty {
            guard self.activeGeneration == generation, !Task.isCancelled else { return }
            let bots = customMentions.filter { selectedSet.contains($0.id) }
            let historySnapshot = self.messages
            let seeds = MeetingTurnFanOut.stickerStates(speakerCount: bots.count, base: stickerState)
            let turns = bots.enumerated().map { index, bot in
                MeetingTurnFanOut.Turn(
                    bot: bot,
                    context: MeetingTurnContext(
                        rawPrompt: rawPrompt, llmPrompt: llmPrompt, currentUserMessageID: userMessageID,
                        userSentSticker: userSentSticker, userSticker: userSticker, isProgressCheck: isProgress,
                        isMentioned: true, mustRespond: true, isButlerSynthesis: false, delegatedFromButler: false,
                        shouldRefresh: false, generation: generation, allowRemoteAI: allowRemoteAI,
                        telemetryMap: telemetryMap, subordinateReports: [],
                        historySnapshot: historySnapshot
                    ),
                    stickerSeed: seeds[index]
                )
            }
            let fanOut = await self.runFanOutBotTurns(
                turns: turns,
                base: stickerState,
                generation: generation,
                botStore: botStore
            )
            stickerState = fanOut.stickerState
            return
        }
        
        switch plan.mode {
            case .allHandsStandup(let participants):
                await self.runAllHandsTurn(
                    participants: participants,
                    rawPrompt: rawPrompt,
                    llmPrompt: llmPrompt,
                    userMessageID: userMessageID,
                    userSentSticker: userSentSticker,
                    userSticker: userSticker,
                    isProgress: isProgress,
                    selectedSet: selectedSet,
                    allUnified: allUnified,
                    telemetryMap: telemetryMap,
                    generation: generation,
                    allowRemoteAI: allowRemoteAI,
                    stickerState: &stickerState,
                    botStore: botStore
                )
            case .directCallout(let targets, let shouldRefresh):
                await self.runDirectCalloutTurn(
                    targets: targets,
                    shouldRefresh: shouldRefresh,
                    rawPrompt: rawPrompt,
                    llmPrompt: llmPrompt,
                    userMessageID: userMessageID,
                    userSentSticker: userSentSticker,
                    userSticker: userSticker,
                    isProgress: isProgress,
                    selectedSet: selectedSet,
                    allUnified: allUnified,
                    customMentions: customMentions,
                    telemetryMap: telemetryMap,
                    generation: generation,
                    allowRemoteAI: allowRemoteAI,
                    stickerState: &stickerState,
                    botStore: botStore
                )
            case .butlerGoverned(let subordinates, let shouldRefresh):
                await self.runButlerGovernedTurn(
                    subordinates: subordinates,
                    shouldRefresh: shouldRefresh,
                    plan: plan,
                    rawPrompt: rawPrompt,
                    llmPrompt: llmPrompt,
                    userMessageID: userMessageID,
                    userSentSticker: userSentSticker,
                    userSticker: userSticker,
                    selectedSet: selectedSet,
                    allUnified: allUnified,
                    telemetryMap: telemetryMap,
                    generation: generation,
                    allowRemoteAI: allowRemoteAI,
                    stickerState: &stickerState,
                    botStore: botStore
                )
        }
    }
    
    
    private func runAllHandsTurn(
        participants: [AIBotID],
        rawPrompt: String,
        llmPrompt: String,
        userMessageID: String,
        userSentSticker: Bool,
        userSticker: StickerAsset?,
        isProgress: Bool,
        selectedSet: Set<String>,
        allUnified: [UnifiedBotDescriptor],
        telemetryMap: [AIBotID: MeetingBotDailyTelemetry],
        generation: UInt64,
        allowRemoteAI: Bool,
        stickerState: inout StickerTurnState,
        botStore: AIBotStore
    ) async {
        let butlerConfig = botStore.resolvedConfiguration(for: .butler)
        let remoteEnabled = allowRemoteAI && AIService.shared.isConfigured
            && !butlerConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        
        var builtInSelected: [UnifiedBotDescriptor] = participants.compactMap { bid in
            guard selectedSet.contains(bid.rawValue) else { return nil }
            return allUnified.first { $0.id == bid.rawValue }
        }
        let customSelected = allUnified.filter { !$0.isBuiltIn && selectedSet.contains($0.id) }
        let lowerPrompt = rawPrompt.lowercased()
        let isExplicitAllHands = ["所有", "各位", "大家", "挨个", "每个", "/meeting", "开会"]
            .contains { lowerPrompt.contains($0) }
        
        let candidateBots: [UnifiedBotDescriptor]
        if !isProgress {
            let combined = customSelected + builtInSelected
            let topicSeed = [rawPrompt, userSticker?.stickerSearchTerms ?? ""].joined(separator: " ")
            candidateBots = MeetingWorkEvidenceBuilder.selectResponsiveChatBots(
                for: topicSeed,
                candidates: combined,
                isStickerTurn: userSentSticker
            )
        } else if remoteEnabled && !isExplicitAllHands {
            builtInSelected = MeetingWorkEvidenceBuilder.selectCapableStandupBots(
                for: rawPrompt,
                candidates: builtInSelected,
                telemetryMap: telemetryMap,
                isProgressCheck: true
            )
            candidateBots = builtInSelected + customSelected
        } else {
            candidateBots = builtInSelected + customSelected
        }
        
        let guaranteedActiveCount = (!isProgress && (remoteEnabled || userSentSticker)) ? 2 : 0
        let speakers = MeetingTurnFanOut.allHandsSpeakers(
            candidateBotIDs: candidateBots.map(\.id),
            isExplicitAllHands: isExplicitAllHands,
            isProgress: isProgress,
            remoteEnabled: remoteEnabled,
            guaranteedActiveCount: guaranteedActiveCount
        )
        let speakingBots = Array(candidateBots.prefix(speakers.count))
        let historySnapshot = self.messages
        let seeds = MeetingTurnFanOut.stickerStates(speakerCount: speakers.count, base: stickerState)
        let turns = zip(speakers, speakingBots).enumerated().map { index, pair in
            let (speaker, bot) = pair
            return MeetingTurnFanOut.Turn(
                bot: bot,
                context: MeetingTurnContext(
                    rawPrompt: rawPrompt, llmPrompt: llmPrompt, currentUserMessageID: userMessageID,
                    userSentSticker: userSentSticker, userSticker: userSticker, isProgressCheck: isProgress,
                    isMentioned: false, mustRespond: speaker.mustReply, isButlerSynthesis: false, delegatedFromButler: false,
                    shouldRefresh: false, generation: generation, allowRemoteAI: allowRemoteAI,
                    telemetryMap: telemetryMap, subordinateReports: [],
                    historySnapshot: historySnapshot
                ),
                stickerSeed: seeds[index]
            )
        }
        let fanOut = await self.runFanOutBotTurns(
            turns: turns,
            base: stickerState,
            generation: generation,
            botStore: botStore
        )
        stickerState = fanOut.stickerState
        let reports = fanOut.reports
        
        guard self.activeGeneration == generation, !Task.isCancelled else { return }
        if selectedSet.contains(AIBotID.butler.rawValue),
           let butler = allUnified.first(where: { $0.id == AIBotID.butler.rawValue })
        {
            let mustWrapUp = !remoteEnabled || reports.isEmpty || isExplicitAllHands || (userSentSticker && reports.count < 2)
            let ctx = MeetingTurnContext(
                rawPrompt: rawPrompt, llmPrompt: llmPrompt, currentUserMessageID: userMessageID,
                userSentSticker: userSentSticker, userSticker: userSticker, isProgressCheck: isProgress,
                isMentioned: mustWrapUp, mustRespond: mustWrapUp, isButlerSynthesis: true, delegatedFromButler: false,
                shouldRefresh: false, generation: generation, allowRemoteAI: allowRemoteAI,
                telemetryMap: telemetryMap, subordinateReports: reports
            )
            _ = await self.runUnifiedBotTurn(
                bot: butler,
                context: ctx,
                stickerState: stickerState,
                harnessSlot: MeetingHarnessRouting.standaloneSlot(),
                botStore: botStore
            )
        }
    }
    
    
    private func runDirectCalloutTurn(
        targets: [AIBotID],
        shouldRefresh: Bool,
        rawPrompt: String,
        llmPrompt: String,
        userMessageID: String,
        userSentSticker: Bool,
        userSticker: StickerAsset?,
        isProgress: Bool,
        selectedSet: Set<String>,
        allUnified: [UnifiedBotDescriptor],
        customMentions: [UnifiedBotDescriptor],
        telemetryMap: [AIBotID: MeetingBotDailyTelemetry],
        generation: UInt64,
        allowRemoteAI: Bool,
        stickerState: inout StickerTurnState,
        botStore: AIBotStore
    ) async {
        var bots: [UnifiedBotDescriptor] = targets.compactMap { bid in
            guard selectedSet.contains(bid.rawValue) else { return nil }
            return allUnified.first { $0.id == bid.rawValue }
        }
        for c in customMentions where selectedSet.contains(c.id) && !bots.contains(where: { $0.id == c.id }) {
            bots.append(c)
        }
        guard self.activeGeneration == generation, !Task.isCancelled else { return }
        let historySnapshot = self.messages
        let seeds = MeetingTurnFanOut.stickerStates(speakerCount: bots.count, base: stickerState)
        let turns = bots.enumerated().map { index, bot in
            MeetingTurnFanOut.Turn(
                bot: bot,
                context: MeetingTurnContext(
                    rawPrompt: rawPrompt, llmPrompt: llmPrompt, currentUserMessageID: userMessageID,
                    userSentSticker: userSentSticker, userSticker: userSticker, isProgressCheck: shouldRefresh || isProgress,
                    isMentioned: true, mustRespond: true, isButlerSynthesis: false, delegatedFromButler: false,
                    shouldRefresh: shouldRefresh, generation: generation, allowRemoteAI: allowRemoteAI,
                    telemetryMap: telemetryMap, subordinateReports: [],
                    historySnapshot: historySnapshot
                ),
                stickerSeed: seeds[index]
            )
        }
        let fanOut = await self.runFanOutBotTurns(
            turns: turns,
            base: stickerState,
            generation: generation,
            botStore: botStore
        )
        stickerState = fanOut.stickerState
    }
    
    
    private func runButlerGovernedTurn(
        subordinates: [AIBotID],
        shouldRefresh: Bool,
        plan: MeetingDispatchPlan,
        rawPrompt: String,
        llmPrompt: String,
        userMessageID: String,
        userSentSticker: Bool,
        userSticker: StickerAsset?,
        selectedSet: Set<String>,
        allUnified: [UnifiedBotDescriptor],
        telemetryMap: [AIBotID: MeetingBotDailyTelemetry],
        generation: UInt64,
        allowRemoteAI: Bool,
        stickerState: inout StickerTurnState,
        botStore: AIBotStore
    ) async {
        let activeSubordinates = subordinates.filter { selectedSet.contains($0.rawValue) }
        let explicitlyTargeted = activeSubordinates.count <= 3
        var speakers: [(bot: UnifiedBotDescriptor, mustReply: Bool)] = []
        for bid in activeSubordinates {
            guard let bot = allUnified.first(where: { $0.id == bid.rawValue }) else { continue }
            speakers.append((bot, plan.mentionedBots.contains(bid) || explicitlyTargeted))
        }
        guard self.activeGeneration == generation, !Task.isCancelled else { return }
        let historySnapshot = self.messages
        let seeds = MeetingTurnFanOut.stickerStates(speakerCount: speakers.count, base: stickerState)
        let turns = speakers.enumerated().map { index, speaker in
            MeetingTurnFanOut.Turn(
                bot: speaker.bot,
                context: MeetingTurnContext(
                    rawPrompt: rawPrompt, llmPrompt: llmPrompt, currentUserMessageID: userMessageID,
                    userSentSticker: userSentSticker, userSticker: userSticker, isProgressCheck: true,
                    isMentioned: speaker.mustReply, mustRespond: speaker.mustReply, isButlerSynthesis: false, delegatedFromButler: true,
                    shouldRefresh: shouldRefresh, generation: generation, allowRemoteAI: allowRemoteAI,
                    telemetryMap: telemetryMap, subordinateReports: [],
                    historySnapshot: historySnapshot
                ),
                stickerSeed: seeds[index]
            )
        }
        let fanOut = await self.runFanOutBotTurns(
            turns: turns,
            base: stickerState,
            generation: generation,
            botStore: botStore
        )
        stickerState = fanOut.stickerState
        let reports = fanOut.reports
        
        guard self.activeGeneration == generation, !Task.isCancelled else { return }
        if selectedSet.contains(AIBotID.butler.rawValue),
           let butler = allUnified.first(where: { $0.id == AIBotID.butler.rawValue })
        {
            let ctx = MeetingTurnContext(
                rawPrompt: rawPrompt, llmPrompt: llmPrompt, currentUserMessageID: userMessageID,
                userSentSticker: userSentSticker, userSticker: userSticker, isProgressCheck: true,
                isMentioned: true, mustRespond: true, isButlerSynthesis: true, delegatedFromButler: false,
                shouldRefresh: shouldRefresh, generation: generation, allowRemoteAI: allowRemoteAI,
                telemetryMap: telemetryMap, subordinateReports: reports
            )
            _ = await self.runUnifiedBotTurn(
                bot: butler,
                context: ctx,
                stickerState: stickerState,
                harnessSlot: MeetingHarnessRouting.standaloneSlot(),
                botStore: botStore
            )
        }
    }


    /// Runs every prepared turn concurrently and hands back the results in speaking order.
    ///
    /// The network waits overlap, so the wall clock of one round is the slowest single bot instead
    /// of the sum of all of them; state stays on the main actor and is merged after the group.
    func runFanOutBotTurns(
        turns: [MeetingTurnFanOut.Turn],
        base: StickerTurnState,
        generation: UInt64,
        botStore: AIBotStore
    ) async -> (reports: [MeetingTurnReport], stickerState: StickerTurnState) {
        guard !turns.isEmpty else { return ([], base) }

        // Speaking order fixes the harness slot of every speaker for this whole turn.
        let harnessSlots = MeetingHarnessRouting.slots(speakerCount: turns.count)
        var outcomes: [MeetingTurnFanOut.Outcome] = []
        await withTaskGroup(of: MeetingTurnFanOut.Outcome.self) { group in
            for (index, turn) in turns.enumerated() {
                group.addTask { @MainActor in
                    guard self.activeGeneration == generation, !Task.isCancelled else {
                        return MeetingTurnFanOut.Outcome(index: index, report: nil, stickerState: turn.stickerSeed)
                    }
                    let result = await self.runUnifiedBotTurn(
                        bot: turn.bot,
                        context: turn.context,
                        stickerState: turn.stickerSeed,
                        harnessSlot: harnessSlots[index],
                        botStore: botStore
                    )
                    return MeetingTurnFanOut.Outcome(
                        index: index,
                        report: result.report,
                        stickerState: result.stickerState
                    )
                }
            }
            for await outcome in group {
                outcomes.append(outcome)
            }
        }

        let ordered = MeetingTurnFanOut.orderedOutcomes(outcomes)
        let kept = self.keptOutcomesAfterProgressDedup(ordered, turns: turns, generation: generation)
        let reports = kept.compactMap(\.report)
        let merged = MeetingTurnFanOut.mergedStickerState(
            base: base,
            seeds: kept.map { turns[$0.index].stickerSeed },
            finals: kept.map(\.stickerState)
        )
        if self.activeGeneration == generation {
            self.applyTurnMessageOrder(turnMessageIDs: reports.map(\.messageID))
        }
        return (reports, merged)
    }


    /// The calibrated de-duplication threshold; the shipped 0.6 unless the owner adopted another one.
    var dedupSimilarityThreshold: Double {
        PolicyKnob.double(
            raw: self.database.string(forKey: CotLocalDatabase.ConfigKey.meetingDedupSimilarity),
            fallback: MeetingReplyDeduplication.similarityThreshold,
            range: 0.3...0.95
        )
    }


    /// Post-hoc de-duplication of one round: concurrent bots never see each other, so a progress check
    /// can produce several near-identical replies. Non-progress rounds and stale generations pass
    /// through untouched, and a dropped reply no longer contributes its sticker spend to the turn.
    private func keptOutcomesAfterProgressDedup(
        _ ordered: [MeetingTurnFanOut.Outcome],
        turns: [MeetingTurnFanOut.Turn],
        generation: UInt64
    ) -> [MeetingTurnFanOut.Outcome] {
        guard self.activeGeneration == generation, turns.allSatisfy({ $0.context.isProgressCheck }) else { return ordered }
        let reportPositions = ordered.indices.filter { ordered[$0].report != nil }
        let dropped = MeetingReplyDeduplication.droppedIndices(
            in: reportPositions.map { ordered[$0].report?.text ?? "" },
            threshold: self.dedupSimilarityThreshold
        )
        guard !dropped.isEmpty else { return ordered }
        let droppedPositions = Set(dropped.map { reportPositions[$0] })
        self.discardDroppedReplies(droppedPositions.compactMap { ordered[$0].report })
        return ordered.enumerated().filter { !droppedPositions.contains($0.offset) }.map(\.element)
    }


    /// Removes every trace of a de-duplicated reply: its message — text, sticker, receipts — leaves the
    /// room and the persisted session, its bot goes back to idle, and any question card it raised is
    /// expired instead of hanging without a reply.
    private func discardDroppedReplies(_ reports: [MeetingTurnReport]) {
        let messageIDs = Set(reports.map(\.messageID))
        let botIDs = Set(reports.map(\.botID))
        if self.messages.contains(where: { messageIDs.contains($0.id) }) {
            self.messages.removeAll { messageIDs.contains($0.id) }
            self.persistActiveMessages()
        }
        for botID in botIDs {
            self.botStatuses[botID] = "idle"
        }
        self.expirePendingQuestions(raisedBy: botIDs)
        self.revision &+= 1
    }


    /// Expires the still-pending Needs-you cards of the given bots, so a dropped reply never leaves a
    /// question behind that nobody will answer.
    private func expirePendingQuestions(raisedBy botIDs: Set<String>) {
        guard !botIDs.isEmpty else { return }
        let butler = CotButlerManager.shared
        let pending = butler.needsYouStates.filter { entry in
            entry.value.status == "pending" && botIDs.contains(entry.value.payload?.askerBotID ?? "")
        }
        for requestID in pending.keys {
            butler.expireNeedsYou(requestID: requestID)
        }
    }


    /// Restores speaking order for this turn's bot messages after parallel turns appended them in
    /// completion order.
    private func applyTurnMessageOrder(turnMessageIDs: [String]) {
        let reordered = MeetingTurnFanOut.reorderedMessages(self.messages, turnMessageIDs: turnMessageIDs)
        guard reordered != self.messages else { return }
        self.messages = reordered
        self.persistActiveMessages()
        self.revision &+= 1
    }
    
    
    private func runUnifiedBotTurn(
        bot: UnifiedBotDescriptor,
        context: MeetingTurnContext,
        stickerState: StickerTurnState,
        harnessSlot: Int? = nil,
        botStore: AIBotStore
    ) async -> MeetingTurnFanOut.Result {
        var state = stickerState
        let builtIn = bot.builtInID
        var receipts: [String] = []
        if context.shouldRefresh, let builtIn, let receipt = self.executeBotRefreshAction(for: builtIn) {
            receipts.append(receipt)
        }
        
        let telemetry = builtIn.flatMap { bid in
            context.shouldRefresh ? (self.collectDailyTelemetryByBot()[bid] ?? context.telemetryMap[bid]) : context.telemetryMap[bid]
        }
        let config = botStore.resolvedConfiguration(forBotID: bot.id)
        let canCallRemote = context.allowRemoteAI && config.isUsable
        
        if !canCallRemote && !context.isMentioned && !context.mustRespond && !context.isButlerSynthesis && !(telemetry?.hasTodayActivity ?? false) && receipts.isEmpty {
            return MeetingTurnFanOut.Result(report: nil, stickerState: state)
        }
        
        let avatarRev = botStore.avatarRevision &+ botStore.customBotsRevision
        let msgID = "mr-bot-\(bot.id)-\(UUID().uuidString)"
        let roleLabel = context.isButlerSynthesis ? AppLanguage.text("总管收口", en: "Chief") : bot.roleLabel
        let botAvatarURL = CotMediaSchemeHandler.botAvatarURLString(botID: bot.id, revision: avatarRev)
        let makeMessage: (String, String) -> MeetingRoomMessage = { text, status in
            MeetingRoomMessage(
                id: msgID,
                role: "bot",
                botID: bot.id,
                botName: bot.name,
                botHandle: bot.handle,
                botAccentHex: bot.accentHex,
                botRoleLabel: roleLabel,
                botMoodLabel: nil,
                botAvatarURL: botAvatarURL,
                text: text,
                status: status,
                receipts: receipts,
                delegatedFromButler: context.delegatedFromButler,
                createdAtMs: Date().timeIntervalSince1970 * 1000
            )
        }
        
        self.botStatuses[bot.id] = "thinking"
        self.revision &+= 1
        
        let candidates = self.stickerCandidatesForTurn(
            bot: bot,
            context: context,
            stickersUsedInTurn: state.stickersUsedInTurn
        )
        let allowStickerOnly = !context.isProgressCheck && !context.shouldRefresh && receipts.isEmpty && !context.isButlerSynthesis
        let rawReply = await self.generateUnifiedBotReply(
            bot: bot,
            context: context,
            telemetry: telemetry,
            receipts: receipts,
            placeholderID: msgID,
            makeStreamingMessage: { makeMessage($0, "speaking") },
            stickerCandidates: candidates,
            allowStickerOnly: allowStickerOnly,
            harnessSlot: harnessSlot,
            botStore: botStore
        )
        guard self.activeGeneration == context.generation else {
            self.botStatuses[bot.id] = "idle"
            return MeetingTurnFanOut.Result(report: nil, stickerState: state)
        }
        
        if !context.isMentioned && !context.mustRespond && MeetingRoomPersona.isPass(rawReply) {
            let hadMessage = self.messages.contains { $0.id == msgID }
            if hadMessage {
                self.messages.removeAll { $0.id == msgID }
                self.persistActiveMessages()
            }
            if self.botStatuses[bot.id] != "idle" || hadMessage {
                self.botStatuses[bot.id] = "idle"
                self.revision &+= 1
            }
            return MeetingTurnFanOut.Result(report: nil, stickerState: state)
        }
        
        let report = await self.finalizeBotReplyMessage(
            msgID: msgID,
            rawReply: rawReply,
            bot: bot,
            context: context,
            makeCompletedMessage: { makeMessage($0, "done") },
            candidates: candidates,
            allowStickerOnly: allowStickerOnly,
            stickerState: &state,
            botStore: botStore
        )
        return MeetingTurnFanOut.Result(report: report, stickerState: state)
    }
    
    
    private func stickerCandidatesForTurn(
        bot: UnifiedBotDescriptor,
        context: MeetingTurnContext,
        stickersUsedInTurn: Int
    ) -> [StickerAsset] {
        let maxStickers = MeetingTurnFanOut.maxStickersPerTurn
        guard stickersUsedInTurn < maxStickers else { return [] }
        let lastFromThisBot = self.messages.last { $0.role == "bot" && $0.botID == bot.id && $0.status == "done" }
        if !context.userSentSticker, lastFromThisBot?.stickerID != nil {
            // Cooldown: prevent any single Bot from sending stickers in back-to-back replies
            return []
        }
        let combinedQuery = [context.rawPrompt, context.userSticker?.stickerSearchTerms ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        var matches = CotStickerLibraryStore.shared.searchRelevantForReply(
            query: combinedQuery,
            mood: bot.emotion.mood.displayLabel,
            preferredCategories: bot.preferredStickerCategories,
            limit: 6
        )
        if matches.isEmpty, context.userSentSticker {
            matches = CotStickerLibraryStore.shared.search(
                query: combinedQuery,
                mood: context.userSticker?.moods.first ?? bot.emotion.mood.displayLabel,
                preferredCategories: bot.preferredStickerCategories,
                limit: 6
            )
        }
        if let userStickerID = context.userSticker?.id {
            let distinct = matches.filter { $0.id != userStickerID }
            if !distinct.isEmpty {
                matches = distinct
            }
        }
        return Array(matches.prefix(5))
    }
    
    
    private func finalizeBotReplyMessage(
        msgID: String,
        rawReply: String,
        bot: UnifiedBotDescriptor,
        context: MeetingTurnContext,
        makeCompletedMessage: (String) -> MeetingRoomMessage,
        candidates: [StickerAsset],
        allowStickerOnly: Bool,
        stickerState: inout StickerTurnState,
        botStore: AIBotStore
    ) async -> MeetingTurnReport? {
        let maxStickers = MeetingTurnFanOut.maxStickersPerTurn
        let allowStickerBudget = stickerState.stickersUsedInTurn < maxStickers
        let parsed = BotReplyDirectiveParser.parse(
            raw: rawReply,
            allowedStickerIDs: allowStickerBudget ? Set(candidates.map(\.id)) : [],
            allowStickerOnly: allowStickerOnly,
            stickerOnlyCountInTurn: stickerState.stickerOnlyCount,
            allowOnlineSearch: allowStickerBudget && OnlineStickerSearchService.isAutoExpansionEnabled
        )
        var resolvedSticker = allowStickerBudget
            ? parsed.stickerID.flatMap { CotStickerLibraryStore.shared.sticker(id: $0) }
            : nil
        if allowStickerBudget, resolvedSticker == nil, let searchQ = parsed.searchStickerQuery {
            resolvedSticker = CotStickerLibraryStore.shared.searchRelevantForReply(
                query: searchQ,
                mood: parsed.mood?.displayLabel ?? "",
                preferredCategories: bot.preferredStickerCategories,
                limit: 1
            ).first
            if resolvedSticker == nil, OnlineStickerSearchService.isAutoExpansionEnabled {
                resolvedSticker = await OnlineStickerSearchService.searchAndAutoExpand(
                    query: searchQ,
                    preferredCategory: bot.preferredStickerCategories.first ?? "reaction"
                )
                guard self.activeGeneration == context.generation else { return nil }
            }
        }
        if let resolvedSticker {
            CotStickerLibraryStore.shared.recordUse(id: resolvedSticker.id)
            stickerState.stickersUsedInTurn += 1
            if parsed.text.isEmpty { stickerState.stickerOnlyCount += 1 }
        }
        
        var finalText = parsed.text
        if finalText.isEmpty && resolvedSticker == nil {
            if !context.isMentioned && !context.mustRespond && !context.isButlerSynthesis {
                let hadMessage = self.messages.contains { $0.id == msgID }
                if hadMessage {
                    self.messages.removeAll { $0.id == msgID }
                    self.persistActiveMessages()
                }
                self.botStatuses[bot.id] = "idle"
                self.revision &+= 1
                return nil
            }
            finalText = context.userSentSticker
                ? AppLanguage.text("咋了，卡哪儿了？发来看看。", en: "What's up—hit a snag somewhere?")
                : AppLanguage.text("在的，直接说要处理哪块。", en: "Here—which part are we tackling?")
        }
        
        botStore.updateEmotion(
            for: bot.id,
            userPrompt: context.llmPrompt,
            botReply: finalText,
            explicitMood: parsed.mood
        )
        
        if let idx = self.messages.firstIndex(where: { $0.id == msgID }) {
            self.messages[idx].text = finalText
            self.messages[idx].botMoodLabel = nil
            self.messages[idx].stickerID = resolvedSticker?.id
            self.messages[idx].stickerURL = resolvedSticker.map { CotMediaSchemeHandler.stickerURLString(id: $0.id) }
            self.messages[idx].stickerCaption = resolvedSticker?.searchableSummary
            self.messages[idx].status = "done"
        } else {
            var completed = makeCompletedMessage(finalText)
            completed.stickerID = resolvedSticker?.id
            completed.stickerURL = resolvedSticker.map { CotMediaSchemeHandler.stickerURLString(id: $0.id) }
            completed.stickerCaption = resolvedSticker?.searchableSummary
            self.messages.append(completed)
        }
        self.botStatuses[bot.id] = "idle"
        self.persistActiveMessages()
        self.revision &+= 1
        return MeetingTurnReport(
            botID: bot.id,
            messageID: msgID,
            name: bot.name,
            text: finalText.isEmpty ? (resolvedSticker?.searchableSummary ?? "[表情包]") : finalText
        )
    }
    
    
    func generateUnifiedBotReply(
        bot: UnifiedBotDescriptor,
        context: MeetingTurnContext,
        telemetry: MeetingBotDailyTelemetry?,
        receipts: [String],
        placeholderID: String,
        makeStreamingMessage: @escaping (String) -> MeetingRoomMessage,
        stickerCandidates: [StickerAsset],
        allowStickerOnly: Bool,
        harnessSlot: Int? = nil,
        botStore: AIBotStore
    ) async -> String {
        let evidence = telemetry?.evidenceSummary ?? ""
        var config = botStore.resolvedConfiguration(forBotID: bot.id)
        if let builtIn = bot.builtInID, botStore.config(for: builtIn).temperature == nil {
            config.temperature = context.isProgressCheck ? 0.62 : 0.78
        }
        let canCallRemote = context.allowRemoteAI && config.isUsable
        
        guard canCallRemote else {
            return Self.buildOfflineFallbackReport(
                bot: bot,
                evidence: evidence,
                context: context,
                receipts: receipts
            )
        }
        
        let prompts = self.buildBotTurnPrompts(
            bot: bot,
            context: context,
            evidence: evidence,
            receipts: receipts,
            placeholderID: placeholderID,
            stickerCandidates: stickerCandidates,
            allowStickerOnly: allowStickerOnly
        )
        
        // Harness first (tools, memory, Needs-you); any unavailability or failure falls through to AIService.
        if let harnessReply = await self.runHarnessBotReply(
            bot: bot,
            context: context,
            systemPrompt: prompts.system,
            userContext: prompts.user,
            configuration: config,
            slot: harnessSlot,
            placeholderID: placeholderID,
            makeStreamingMessage: makeStreamingMessage,
            botStore: botStore
        ) {
            return harnessReply
        }
        
        var lastStreamPush = Date.distantPast
        do {
            let raw = try await AIService.shared.chat(
                [.system(prompts.system), .user(prompts.user)],
                configuration: config,
                analyticsFeature: "meeting_\(bot.id)"
            ) { [weak self] partial in
                guard let self, self.activeGeneration == context.generation else { return }
                lastStreamPush = self.pushStreamingPreview(
                    partial,
                    placeholderID: placeholderID,
                    botID: bot.id,
                    lastPush: lastStreamPush,
                    makeStreamingMessage: makeStreamingMessage
                )
            }
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if (context.isMentioned || context.mustRespond) && MeetingRoomPersona.isPass(clean) {
                let retryRaw = try await AIService.shared.chat(
                    [.system(prompts.system), .user(prompts.user + "\n\n" + Self.passRetryNote(userSentSticker: context.userSentSticker))],
                    configuration: config,
                    analyticsFeature: "meeting_\(bot.id)"
                )
                let retryClean = retryRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !MeetingRoomPersona.isPass(retryClean) { return retryClean }
            } else if !clean.isEmpty {
                return clean
            }
        } catch {
            // Fall back cleanly
        }
        
        return Self.buildOfflineFallbackReport(
            bot: bot,
            evidence: evidence,
            context: context,
            receipts: receipts
        )
    }
    
    
    /// Builds the system prompt and the user context block of one bot turn.
    private func buildBotTurnPrompts(
        bot: UnifiedBotDescriptor,
        context: MeetingTurnContext,
        evidence: String,
        receipts: [String],
        placeholderID: String,
        stickerCandidates: [StickerAsset],
        allowStickerOnly: Bool
    ) -> (system: String, user: String) {
        let systemPrompt = MeetingRoomPersona.systemPrompt(
            bot: bot,
            isMentioned: context.isMentioned,
            isButlerSynthesis: context.isButlerSynthesis,
            isProgressCheck: context.isProgressCheck,
            userSentSticker: context.userSentSticker,
            mustRespond: context.mustRespond,
            stickerCandidates: stickerCandidates,
            allowStickerOnly: allowStickerOnly,
            allowOnlineSearch: !stickerCandidates.isEmpty && OnlineStickerSearchService.isAutoExpansionEnabled
        )
        var excludedIDs = Set([placeholderID, context.currentUserMessageID])
        for rep in context.subordinateReports {
            excludedIDs.insert(rep.messageID)
        }
        let recentChat = self.recentGroupChatContext(
            excludingMessageIDs: excludedIDs,
            limit: 10,
            snapshot: context.historySnapshot
        )
        var contextLines = ["【用户刚发的内容（最优先回应）】\(context.llmPrompt)"]
        if !evidence.isEmpty && context.isProgressCheck {
            contextLines.append("【今日真实工作记录（站在用户视角挑关键进展、风险或下一步用大白话讲清，绝不要提系统临时趣味名）】\n\(evidence)")
        }
        if !recentChat.isEmpty { contextLines.append("【群聊最近消息】\n\(recentChat)") }
        if !receipts.isEmpty { contextLines.append("【刚完成的动作】\(receipts.joined(separator: "；"))") }
        if !context.subordinateReports.isEmpty {
            let merged = context.subordinateReports.map { "\($0.name)：\($0.text)" }.joined(separator: "\n")
            if context.isProgressCheck {
                contextLines.append("【群里同事刚刚已经说过的（严禁重复原话；若有新视角、风险提醒或下一步建议再补充，否则只回复 [PASS]）】\n\(merged)")
            } else {
                contextLines.append("【群里同事刚刚已经回应的（请换你自己的性格或专长角度直接回应用户，不要复读同事原话）】\n\(merged)")
            }
        }
        return (systemPrompt, contextLines.joined(separator: "\n\n"))
    }
    
    
    /// Correction note appended when a bot that must answer replied `[PASS]`.
    private static func passRetryNote(userSentSticker: Bool) -> String {
        userSentSticker
            ? "注意：用户刚发了表情包，请直接看懂画面情绪并自然回应（或回一张贴切表情包），禁止回复 [PASS]，也不要汇报工作。"
            : "注意：请站在用户视角直接给出自然、有帮助的答复，禁止回复 [PASS]。"
    }
    
    
    /// Runs this bot turn on the harness, or returns `nil` when the turn must stay on `AIService`:
    /// no usable harness binary, the user forced `AIService`, no endpoint profile, no slot inside the
    /// budget, or the harness failed / stayed empty this turn.
    private func runHarnessBotReply(
        bot: UnifiedBotDescriptor,
        context: MeetingTurnContext,
        systemPrompt: String,
        userContext: String,
        configuration: AIConfiguration,
        slot: Int?,
        placeholderID: String,
        makeStreamingMessage: @escaping (String) -> MeetingRoomMessage,
        botStore: AIBotStore
    ) async -> String? {
        let endpointProfile = Self.harnessEndpointProfile(for: bot, botStore: botStore)
        let allowed = MeetingHarnessRouting.shouldUseHarness(
            isEnabled: self.usesHarnessForBotTurns,
            isAvailable: self.harnessIsAvailable(),
            hasEndpointProfile: endpointProfile != nil,
            slot: slot
        )
        guard allowed, let endpointProfile, let slot else { return nil }
        
        var request = MeetingHarnessTurnRequest(
            botID: bot.id,
            logicalSessionKey: "meeting:\(self.activeSessionID):bot:\(bot.id)",
            systemPrompt: systemPrompt,
            userPrompt: userContext,
            configuration: configuration,
            endpointProfile: endpointProfile,
            slot: slot
        )
        var lastStreamPush = Date.distantPast
        do {
            let startedAt = Date()
            let result = try await self.harnessTurnRunner(request) { [weak self] event in
                guard let self, self.activeGeneration == context.generation else { return }
                switch event {
                    case .textDelta(let text), .textEnd(let text):
                        lastStreamPush = self.pushStreamingPreview(
                            text,
                            placeholderID: placeholderID,
                            botID: bot.id,
                            lastPush: lastStreamPush,
                            makeStreamingMessage: makeStreamingMessage
                        )
                    case .needsYou(let question):
                        self.recordHarnessNeedsYou(question, bot: bot, slot: slot)
                    case .needsYouClosed(let id):
                        CotButlerManager.shared.expireNeedsYou(requestID: id)
                    default:
                        break
                }
            }
            self.recordHarnessUsage(botID: bot.id, request: request, result: result, startedAt: startedAt)
            let clean = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !result.aborted, !clean.isEmpty else { return nil }
            guard (context.isMentioned || context.mustRespond), MeetingRoomPersona.isPass(clean) else { return clean }
            
            request.userPrompt = userContext + "\n\n" + Self.passRetryNote(userSentSticker: context.userSentSticker)
            let retryStartedAt = Date()
            let retry = try await self.harnessTurnRunner(request) { _ in }
            self.recordHarnessUsage(botID: bot.id, request: request, result: retry, startedAt: retryStartedAt)
            let retryClean = retry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !retry.aborted, !retryClean.isEmpty, !MeetingRoomPersona.isPass(retryClean) else { return nil }
            return retryClean
        } catch {
            return nil
        }
    }
    
    
    /// Resolves the gateway this bot's harness turn talks to, mirroring `resolvedConfiguration(forBotID:)`.
    private static func harnessEndpointProfile(
        for bot: UnifiedBotDescriptor,
        botStore: AIBotStore
    ) -> AIEndpointProfile? {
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
    
    
    /// Puts a harness question card into the same Needs-you queue the butler uses, tagged with the bot
    /// and the slot that raised it.
    private func recordHarnessNeedsYou(_ request: PiExtensionUIRequest, bot: UnifiedBotDescriptor, slot: Int?) {
        let butler = CotButlerManager.shared
        guard !butler.activeSessionID.isEmpty else { return }
        butler.recordNeedsYouRequest(
            request,
            sessionID: butler.activeSessionID,
            askerBotID: bot.id,
            askerName: bot.name,
            askerSlot: slot
        )
    }
    
    
    /// Records what one finished harness turn consumed; a turn that threw has no result to record.
    private func recordHarnessUsage(
        botID: String,
        request: MeetingHarnessTurnRequest,
        result: PiAgentRunResult,
        startedAt: Date
    ) {
        let latencyMs = Int(Date().timeIntervalSince(startedAt) * 1000)
        self.harnessUsageRecorder(
            MeetingHarnessUsage.record(
                botID: botID,
                configuration: request.configuration,
                endpointProfile: request.endpointProfile,
                systemPrompt: request.systemPrompt,
                userPrompt: request.userPrompt,
                result: result,
                latencyMs: latencyMs
            )
        )
    }
    
    
    /// Applies the shared live-preview rules to one streaming snapshot — directive stripping, 0.08s
    /// coalescing, and the placeholder write — and returns the timestamp of this push.
    @discardableResult
    private func pushStreamingPreview(
        _ partial: String,
        placeholderID: String,
        botID: String,
        lastPush: Date,
        makeStreamingMessage: (String) -> MeetingRoomMessage
    ) -> Date {
        let now = Date()
        guard now.timeIntervalSince(lastPush) >= 0.08 else { return lastPush }
        let sanitized = BotReplyDirectiveParser.stripDirectivesForLiveDisplay(partial)
        guard !sanitized.isEmpty else { return now }
        if let idx = self.messages.firstIndex(where: { $0.id == placeholderID }) {
            self.messages[idx].text = sanitized
        } else {
            self.messages.append(makeStreamingMessage(sanitized))
            self.botStatuses[botID] = "speaking"
        }
        self.revision &+= 1
        return now
    }
    

    
    private static func detectMentionedCustomBots(
        in prompt: String,
        explicitBotID: String?,
        customBots: [UnifiedBotDescriptor]
    ) -> [UnifiedBotDescriptor] {
        var matched: [UnifiedBotDescriptor] = []
        if let explicitBotID, let exact = customBots.first(where: { $0.id == explicitBotID }) {
            matched.append(exact)
        }
        let lower = prompt.lowercased()
        for bot in customBots {
            if matched.contains(where: { $0.id == bot.id }) { continue }
            let tokens = [bot.name.lowercased(), bot.nickname.lowercased(), bot.id.lowercased()].filter { !$0.isEmpty }
            if tokens.contains(where: { lower.contains("@\($0)") }) {
                matched.append(bot)
            }
        }
        return matched
    }
    
    
    private func recentGroupChatContext(
        excludingMessageIDs: Set<String>,
        limit: Int,
        snapshot: [MeetingRoomMessage]? = nil
    ) -> String {
        let history = (snapshot ?? self.messages)
            .filter { !excludingMessageIDs.contains($0.id) && (!$0.text.isEmpty || $0.stickerCaption != nil) }
            .suffix(limit)
        return history.map { msg in
            let speaker = msg.role == "user" ? "用户" : (msg.botName ?? msg.botID ?? "Bot")
            let body: String = if !msg.text.isEmpty && msg.stickerCaption != nil {
                "\(msg.text) [表情包:\(msg.stickerCaption ?? "")]"
            } else if msg.text.isEmpty {
                "[表情包:\(msg.stickerCaption ?? "")]"
            } else {
                msg.text
            }
            let snippet = String(body.replacingOccurrences(of: "\n", with: " ").prefix(140))
            return "\(speaker)：\(snippet)"
        }.joined(separator: "\n")
    }
    
    
    private static func buildOfflineFallbackReport(
        bot: UnifiedBotDescriptor,
        evidence: String,
        context: MeetingTurnContext,
        receipts: [String]
    ) -> String {
        if context.userSentSticker && !context.isProgressCheck {
            let caption = context.userSticker?.searchableSummary ?? ""
            if bot.builtInID == .butler {
                return caption.isEmpty
                    ? AppLanguage.text("咋了，出什么岔子了？丢给我看看。", en: "What happened? Send it over.")
                    : AppLanguage.text("看你发了「\(caption)」，卡哪块了？直接说，我帮你顶上。", en: "Saw \"\(caption)\"—what's stuck? Tell me and I'll handle it.")
            }
            return caption.isEmpty
                ? AppLanguage.text("咋了这是，谁又惹你不痛快了？", en: "What's up? Something go sideways?")
                : AppLanguage.text("「\(caption)」看着有点遭不住，啥事儿发出来一起拆。", en: "\"\(caption)\" looks rough—drop it here and let's untangle it.")
        }
        if !context.isProgressCheck {
            if bot.builtInID == .butler {
                return AppLanguage.text("行，先从哪块下手？", en: "Got it—where do we start?")
            }
            return AppLanguage.text("明白，这块我接着。", en: "On it.")
        }
        if bot.builtInID == .butler && context.isButlerSynthesis {
            if context.subordinateReports.isEmpty {
                return AppLanguage.text(
                    "大家手头都挺稳，有什么需要直接点名就好。",
                    en: "All quiet across the team—ping any of us whenever needed."
                )
            }
            let names = context.subordinateReports.map(\.name).joined(separator: "、")
            var summary = AppLanguage.text("刚听完 \(names) 冒泡，重点已经对齐。", en: "Synced up with \(names).")
            if !receipts.isEmpty { summary += " " + receipts.joined(separator: "、") + "。" }
            return summary
        }
        if !evidence.isEmpty {
            return evidence.replacingOccurrences(of: "\n", with: " ")
        }
        return AppLanguage.text("在的，随时听你安排。", en: "Ready whenever you need.")
    }
    
    
    // MARK: Real Per-Bot Refresh Actions & Daily Telemetry
    
    func executeBotRefreshAction(for botID: AIBotID) -> String? {
        switch botID {
            case .organizeAndMerge:
                self.database.reloadDocuments()
                let activeCount = self.database.documents.filter { $0.deletedAt == nil }.count
                return AppLanguage.text("已重扫文档库（\(activeCount) 篇）", en: "Rescanned docs (\(activeCount))")
            case .ghost:
                if self.database === CotLocalDatabase.shared { AnalyticsManager.shared.flushPendingStats() }
                return AppLanguage.text("已同步写作统计", en: "Synced writing stats")
            case .weeklyReport, .weeklyReportItem:
                self.database.reloadWeeklyReports()
                return AppLanguage.text("已同步周报归档", en: "Synced weekly reports")
            case .persona:
                return AppLanguage.text("已刷新长期记忆与画像", en: "Refreshed memory profile")
            case .readingCompanion:
                return AppLanguage.text("已同步订阅与看板状态", en: "Synced feeds & boards")
            case .butler:
                self.database.reloadAll()
                return AppLanguage.text("已统筹拉齐全量本地状态", en: "Synced all local state")
            default:
                return AppLanguage.text("已刷新今日记录", en: "Refreshed today's logs")
        }
    }
    
    
    func collectDailyTelemetryByBot() -> [AIBotID: MeetingBotDailyTelemetry] {
        let todayKey = AnalyticsManager.dateKey()
        let startOfDay = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let usageByFeature = self.queryTodayUsageByFeature(dateKey: todayKey)
        let todayWork = MeetingWorkEvidenceBuilder.buildTodayWorkDigest(
            documents: self.database.documents,
            startOfDay: startOfDay
        )
        let openReminders = self.queryOpenReminderTitles(limit: 4)
        
        var map: [AIBotID: MeetingBotDailyTelemetry] = [:]
        for botID in AIBotID.allCases {
            let featureKey = botID.analyticsFeatureKey.lowercased()
            let usage = usageByFeature.first { $0.key.lowercased().contains(featureKey) }?.value ?? (0, 0)
            let result = self.buildBotEvidence(
                botID: botID,
                todayKey: todayKey,
                startOfDay: startOfDay,
                callCount: usage.0,
                tokens: usage.1,
                precomputedWork: todayWork,
                precomputedReminders: openReminders
            )
            map[botID] = MeetingBotDailyTelemetry(
                botID: botID,
                todayCallCount: usage.0,
                todayTokens: usage.1,
                badgeText: result.badge,
                evidenceSummary: result.evidence,
                hasTodayActivity: result.hasTodayActivity
            )
        }
        return map
    }
    
    
    func buildBotEvidence(
        botID: AIBotID,
        todayKey: String,
        startOfDay: TimeInterval,
        callCount: Int,
        tokens: Int,
        precomputedWork: MeetingWorkEvidenceBuilder.TodayWorkDigest? = nil,
        precomputedReminders: [String]? = nil
    ) -> (badge: String, evidence: String, hasTodayActivity: Bool) {
        let todayWork = precomputedWork ?? MeetingWorkEvidenceBuilder.buildTodayWorkDigest(
            documents: self.database.documents,
            startOfDay: startOfDay
        )
        switch botID {
            case .organizeAndMerge:
                let activeDocs = self.database.documents.filter { $0.deletedAt == nil }
                let badge = todayWork.meaningfulCount > 0 ? "今日 \(todayWork.meaningfulCount) 篇" : "\(activeDocs.count) 篇"
                let summary: String
                if todayWork.items.isEmpty {
                    summary = "今天文档库暂时没有新增实质内容（库里一共 \(activeDocs.count) 篇）。"
                } else {
                    var block = "今天实际写或改了 \(todayWork.meaningfulCount) 篇有内容的文档：\n\(todayWork.digestText)"
                    if todayWork.untitledCount > 0 {
                        block += "\n（其中 \(todayWork.untitledCount) 篇暂时没起正式标题）"
                    }
                    summary = block
                }
                return (badge, summary, todayWork.meaningfulCount > 0 || callCount > 0)
            case .ghost:
                let stats = self.queryTodayWritingRow(dateKey: todayKey)
                let badge = stats.aiChars > 0 ? "续写 \(stats.aiChars) 字" : (stats.typed > 0 ? "\(stats.typed) 字" : "待命")
                let docHint = todayWork.items.first.map { "主要在写：\($0)。" } ?? ""
                let summary = stats.aiChars > 0
                    ? "今天辅助续写了 \(stats.aiChars) 字（用户自己写了 \(stats.typed) 字）。\(docHint)"
                    : "今天暂未触发 AI 续写（用户自己手写了 \(stats.typed) 字）。"
                return (badge, summary, stats.aiChars > 0 || callCount > 0)
            case .weeklyReport:
                let reports = self.database.weeklyReports
                let openReminders = precomputedReminders ?? self.queryOpenReminderTitles(limit: 4)
                let latestTitle = reports.first?.title ?? "暂无周报"
                var parts: [String] = []
                if !todayWork.digestText.isEmpty {
                    parts.append("今天实际推进过的事情：\n\(todayWork.digestText)")
                } else {
                    parts.append("今天暂未查到有实质内容的文档记录。")
                }
                if !openReminders.isEmpty {
                    parts.append("还在跟进的待办：\(openReminders.joined(separator: "、"))。")
                }
                if !reports.isEmpty {
                    parts.append("历史归档周报 \(reports.count) 份（最近「\(latestTitle)」）。")
                }
                let badge = todayWork.meaningfulCount > 0 ? "\(todayWork.meaningfulCount) 项记录" : "\(openReminders.count) 待办"
                return (badge, parts.joined(separator: "\n"), todayWork.meaningfulCount > 0 || !openReminders.isEmpty || callCount > 0)
            case .persona:
                let memories = self.queryTopMemoryTitles(limit: 4)
                let todayJournals = self.queryInt("SELECT COUNT(*) FROM user_memory_journal WHERE timestamp >= \(startOfDay);")
                let memText = memories.isEmpty ? "还在慢慢熟悉你的习惯" : memories.joined(separator: "、")
                return ("\(memories.count) 记忆", "最近观察到的偏好：\(memText)。", todayJournals > 0 || callCount > 0)
            case .readingCompanion:
                let stocks = self.queryInt("SELECT COUNT(*) FROM user_watchlist_stocks;")
                let podcasts = self.queryInt("SELECT COUNT(*) FROM user_podcasts;")
                let feeds = self.queryInt("SELECT COUNT(*) FROM user_followed_feeds;")
                let badge = stocks + podcasts + feeds > 0 ? "\(stocks + podcasts + feeds) 订阅" : "待命"
                return (badge, "目前盯着 \(stocks) 只自选股、\(podcasts) 条播客和 \(feeds) 个资讯源。", callCount > 0)
            case .butler:
                let todayMsgs = self.queryInt("SELECT COUNT(*) FROM butler_messages WHERE created_at >= \(startOfDay);")
                let openReminders = precomputedReminders ?? self.queryOpenReminderTitles(limit: 4)
                let badge = todayMsgs > 0 ? "\(todayMsgs) 条" : "在线"
                var parts: [String] = []
                if !todayWork.digestText.isEmpty {
                    parts.append("今天实际推进过的文档工作：\n\(todayWork.digestText)")
                }
                let remText = openReminders.isEmpty ? "眼下没有挂着的待办" : openReminders.joined(separator: "、")
                parts.append("手头待办：\(remText)（今天总管对话 \(todayMsgs) 条）。")
                return (badge, parts.joined(separator: "\n"), todayWork.meaningfulCount > 0 || todayMsgs > 0 || !openReminders.isEmpty)
            default:
                let badge = callCount > 0 ? "\(callCount) 次" : "待命"
                let evidence = callCount > 0 ? "今天实际协助了 \(callCount) 次（\(tokens) tokens）。" : "今天未参与具体任务。"
                return (badge, evidence, callCount > 0)
        }
    }
    
    
    // MARK: Lightweight SQLite Queries
    
    private func queryInt(_ sql: String) -> Int {
        guard let db = self.database.db else { return 0 }
        var stmt: OpaquePointer?
        var value = 0
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW {
            value = Int(sqlite3_column_int64(stmt, 0))
        }
        sqlite3_finalize(stmt)
        return value
    }
    
    
    private func queryTodayUsageByFeature(dateKey: String) -> [String: (Int, Int)] {
        guard let db = self.database.db else { return [:] }
        let sql = "SELECT feature, COUNT(*), COALESCE(SUM(input_tokens + output_tokens), 0) FROM ai_usage_events WHERE date_key = ? GROUP BY feature;"
        var result: [String: (Int, Int)] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (dateKey as NSString).utf8String, -1, nil)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let feature = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                result[feature] = (Int(sqlite3_column_int64(stmt, 1)), Int(sqlite3_column_int64(stmt, 2)))
            }
        }
        sqlite3_finalize(stmt)
        return result
    }
    
    
    private func queryTodayWritingRow(dateKey: String) -> (typed: Int, aiChars: Int, accepts: Int) {
        guard let db = self.database.db else { return (0, 0, 0) }
        let sql = "SELECT typed_chars, ai_completed_chars, ai_completion_accepts FROM daily_writing_stats WHERE date_key = ? LIMIT 1;"
        var stmt: OpaquePointer?
        var res = (0, 0, 0)
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (dateKey as NSString).utf8String, -1, nil)
            if sqlite3_step(stmt) == SQLITE_ROW {
                res = (Int(sqlite3_column_int64(stmt, 0)), Int(sqlite3_column_int64(stmt, 1)), Int(sqlite3_column_int64(stmt, 2)))
            }
        }
        sqlite3_finalize(stmt)
        return res
    }
    
    
    private func queryTopMemoryTitles(limit: Int) -> [String] {
        guard let db = self.database.db else { return [] }
        let sql = "SELECT title FROM user_kyc_memories WHERE is_archived = 0 ORDER BY is_pinned DESC, updated_at DESC LIMIT \(max(1, limit));"
        var titles: [String] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    let t = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { titles.append(t) }
                }
            }
        }
        sqlite3_finalize(stmt)
        return titles
    }
    
    
    private func queryOpenReminderTitles(limit: Int) -> [String] {
        guard let db = self.database.db else { return [] }
        let sql = "SELECT title FROM user_reminders WHERE is_completed = 0 ORDER BY is_pinned DESC, due_date ASC LIMIT \(max(1, limit));"
        var titles: [String] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    let t = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { titles.append(t) }
                }
            }
        }
        sqlite3_finalize(stmt)
        return titles
    }
}
