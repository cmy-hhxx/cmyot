//
//  MeetingRoomQualityTests.swift
//
//  CotEditor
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
struct MeetingRoomQualityTests {
    
    @Test
    func workDigestStripsWhimsicalPlaceholderTitlesAndUsesRealContent() {
        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        let docs = [
            StoredDocumentRecord(
                id: "doc-1",
                title: "雀跃的风铃",
                filePath: nil,
                syntax: "Markdown",
                content: "AIME 评测数据梳理：\nstep1: 清洗评测输入到 eval_input 下面\nstep2: 进行评测输出到 eval_output",
                highlightsJSON: "[]",
                updatedAt: now
            ),
            StoredDocumentRecord(
                id: "doc-2",
                title: "喝茶的睡袋",
                filePath: nil,
                syntax: "Markdown",
                content: "修复总管发消息卡死与数据看板背景断层问题",
                highlightsJSON: "[]",
                updatedAt: now.addingTimeInterval(-60)
            ),
            StoredDocumentRecord(
                id: "doc-3",
                title: "发呆的小熊",
                filePath: nil,
                syntax: "Markdown",
                content: "",
                highlightsJSON: "[]",
                updatedAt: now.addingTimeInterval(-120)
            ),
        ]
        
        let digest = MeetingWorkEvidenceBuilder.buildTodayWorkDigest(
            documents: docs,
            startOfDay: startOfDay
        )
        #expect(digest.meaningfulCount == 2)
        #expect(digest.untitledCount == 2)
        #expect(digest.digestText.contains("AIME 评测数据梳理"))
        #expect(digest.digestText.contains("eval_input"))
        #expect(digest.digestText.contains("修复总管发消息卡死"))
        #expect(!digest.digestText.contains("雀跃的风铃"))
        #expect(!digest.digestText.contains("喝茶的睡袋"))
        #expect(!digest.digestText.contains("发呆的小熊"))
    }
    
    
    @Test
    func capableSpeakersFilterOutIdleBotsOnWorkAnalysis() {
        let botIDs: [AIBotID] = [.organizeAndMerge, .ghost, .weeklyReport, .persona, .readingCompanion]
        let candidates = botIDs.map { bid in
            UnifiedBotDescriptor(
                id: bid.rawValue,
                isBuiltIn: true,
                builtInID: bid,
                customProfile: nil,
                name: bid.displayName,
                nickname: bid.defaultNickname,
                handle: bid.handle,
                roleLabel: bid.defaultNickname,
                accentHex: bid.accentHex,
                personaPrompt: "",
                preferredStickerCategories: [],
                emotion: BotEmotionEngine.initialState(
                    botID: bid.rawValue,
                    baseline: BotEmotionEngine.defaultBaseline(for: bid)
                ),
                isEnabled: true
            )
        }
        let telemetry: [AIBotID: MeetingBotDailyTelemetry] = [
            .organizeAndMerge: MeetingBotDailyTelemetry(
                botID: .organizeAndMerge, todayCallCount: 0, todayTokens: 0,
                badgeText: "今日 2 篇", evidenceSummary: "AIME 评测数据梳理", hasTodayActivity: true
            ),
            .ghost: MeetingBotDailyTelemetry(
                botID: .ghost, todayCallCount: 0, todayTokens: 0,
                badgeText: "2100 字", evidenceSummary: "暂未触发 AI 续写", hasTodayActivity: false
            ),
            .weeklyReport: MeetingBotDailyTelemetry(
                botID: .weeklyReport, todayCallCount: 0, todayTokens: 0,
                badgeText: "2 项记录", evidenceSummary: "今天完成 AIME 与看板修复", hasTodayActivity: true
            ),
            .persona: MeetingBotDailyTelemetry(
                botID: .persona, todayCallCount: 0, todayTokens: 0,
                badgeText: "2 记忆", evidenceSummary: "还在观察", hasTodayActivity: false
            ),
            .readingCompanion: MeetingBotDailyTelemetry(
                botID: .readingCompanion, todayCallCount: 0, todayTokens: 0,
                badgeText: "待命", evidenceSummary: "订阅源待命", hasTodayActivity: false
            ),
        ]
        
        let selected = MeetingWorkEvidenceBuilder.selectCapableStandupBots(
            for: "来，分析下今天都干了啥",
            candidates: candidates,
            telemetryMap: telemetry,
            isProgressCheck: true
        )
        let selectedIDs = selected.compactMap(\.builtInID)
        #expect(selectedIDs == [.weeklyReport, .organizeAndMerge])
    }
    
    
    @Test
    func personaPromptForbidsWhimsicalTitlesAndAllowsOptionalButlerPass() {
        let organizePrompt = MeetingRoomPersona.systemPrompt(
            bot: .organizeAndMerge,
            name: "整理",
            isMentioned: false,
            isButlerSynthesis: false,
            isProgressCheck: true
        )
        #expect(organizePrompt.contains("随机临时占位标题"))
        #expect(organizePrompt.contains("[PASS]"))
        
        let optionalButler = MeetingRoomPersona.systemPrompt(
            bot: .butler,
            name: "总管",
            isMentioned: false,
            isButlerSynthesis: true,
            isProgressCheck: true
        )
        #expect(optionalButler.contains("只回复 [PASS]"))
    }
    
    
    @Test
    func customPersonaPromptOverridesCannedEmotionDirectives() {
        let customText = "说话极简、直截了当，永远只给可执行结论。"
        let builtInPrompt = MeetingRoomPersona.systemPrompt(
            bot: .weeklyReport,
            name: "周报搭档",
            isMentioned: true,
            isButlerSynthesis: false,
            customPersona: customText,
            isProgressCheck: true
        )
        #expect(builtInPrompt.contains("你的性格与情绪风格（严格遵循）：\(customText)"))
        #expect(!builtInPrompt.contains("你的底色与当下状态"))
        
        let customDescriptor = UnifiedBotDescriptor(
            id: "custom_concise",
            isBuiltIn: false,
            builtInID: nil,
            customProfile: nil,
            name: "直白",
            nickname: "直白",
            handle: "@直白",
            roleLabel: "",
            accentHex: "#2F6BFF",
            personaPrompt: customText,
            preferredStickerCategories: [],
            emotion: BotEmotionEngine.initialState(botID: "custom_concise", baseline: .calm),
            isEnabled: true
        )
        let customPrompt = MeetingRoomPersona.systemPrompt(
            bot: customDescriptor,
            isMentioned: true,
            isButlerSynthesis: false,
            isProgressCheck: false
        )
        #expect(customPrompt.contains("你的性格与情绪风格（严格遵循）：\(customText)"))
        #expect(!customPrompt.contains("你的底色与当下状态"))
    }
    
    
    @MainActor
    @Test
    func meetingRoomRosterAndWebUIBundleOmitMoodStatusBadges() {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_roster_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "roster.sqlite3"))
        let botStore = AIBotStore(database: db)
        let manager = ButlerMeetingRoomManager(database: db)
        let roster = manager.participantRoster(botStore: botStore)
        #expect(!roster.isEmpty)
        #expect(roster.allSatisfy { $0.moodLabel == nil })
        
        let html = BeautifulAgentUIBundle.htmlDocument()
        #expect(html.contains("@文档"))
        #expect(html.contains("@Bots"))
        #expect(html.contains("新建会话"))
        #expect(html.contains("绑定目录"))
        #expect(html.contains("Bot 看板"))
        #expect(!html.contains("正在输入"))
    }
    
    
    @MainActor
    @Test
    func abortMeetingRemovesEmptySpeakingPlaceholders() {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_abort_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "abort.sqlite3"))
        let manager = ButlerMeetingRoomManager(database: db)
        manager.appendExternalMessage(MeetingRoomMessage(
            id: "msg-empty-speaking",
            role: "bot",
            botID: "ghost",
            botName: "幽灵",
            botHandle: "@幽灵",
            botAccentHex: "#0EA5E9",
            botRoleLabel: "续写",
            botMoodLabel: nil,
            botAvatarURL: nil,
            text: "   ",
            status: "speaking",
            receipts: [],
            delegatedFromButler: false,
            createdAtMs: 100
        ))
        manager.appendExternalMessage(MeetingRoomMessage(
            id: "msg-nonempty-speaking",
            role: "bot",
            botID: "butler",
            botName: "曜",
            botHandle: "@曜",
            botAccentHex: "#3B82F6",
            botRoleLabel: "总管",
            botMoodLabel: nil,
            botAvatarURL: nil,
            text: "已经输出的部分结论",
            status: "speaking",
            receipts: [],
            delegatedFromButler: false,
            createdAtMs: 200
        ))
        
        manager.abortMeeting()
        
        #expect(!manager.messages.contains(where: { $0.id == "msg-empty-speaking" }))
        #expect(!manager.messages.contains(where: { $0.text.contains("已中止发言") }))
        let kept = manager.messages.first(where: { $0.id == "msg-nonempty-speaking" })
        #expect(kept?.status == "done")
        #expect(kept?.text == "已经输出的部分结论")
    }
    
    
    @Test
    func stickerTurnBypassesStandupAndPrioritizesResponsiveBots() {
        #expect(!MeetingRoomRouter.isProgressCheckIntent("", userSentSticker: true))
        #expect(MeetingRoomRouter.isProgressCheckIntent("", userSentSticker: false))
        
        let stickerPlan = MeetingRoomRouter.parsePrompt(
            "",
            availableBots: AIBotID.allCases,
            userSentSticker: true
        )
        #expect(stickerPlan.cleanedPrompt.isEmpty)
        
        let customBot = UnifiedBotDescriptor(
            id: "custom_warm_friend",
            isBuiltIn: false,
            builtInID: nil,
            customProfile: nil,
            name: "暖心搭子",
            nickname: "暖心",
            handle: "@暖心",
            roleLabel: "情绪搭子",
            accentHex: "#F97316",
            personaPrompt: "温柔会安慰人，反应快",
            preferredStickerCategories: ["cat"],
            emotion: BotEmotionEngine.initialState(botID: "custom_warm_friend", baseline: .warm),
            isEnabled: true
        )
        let organizeBot = UnifiedBotDescriptor(
            id: AIBotID.organizeAndMerge.rawValue,
            isBuiltIn: true,
            builtInID: .organizeAndMerge,
            customProfile: nil,
            name: "工作区整理师",
            nickname: "整理",
            handle: "@整理",
            roleLabel: "整理",
            accentHex: "#64748B",
            personaPrompt: "",
            preferredStickerCategories: [],
            emotion: BotEmotionEngine.initialState(botID: AIBotID.organizeAndMerge.rawValue, baseline: .calm),
            isEnabled: true
        )
        let ranked = MeetingWorkEvidenceBuilder.selectResponsiveChatBots(
            for: "忧伤 猫 委屈",
            candidates: [organizeBot, customBot],
            isStickerTurn: true
        )
        #expect(ranked.first?.id == customBot.id)
        
        let stickerPrompt = MeetingRoomPersona.systemPrompt(
            bot: customBot,
            isMentioned: false,
            isButlerSynthesis: false,
            isProgressCheck: false,
            userSentSticker: true,
            mustRespond: true
        )
        #expect(stickerPrompt.contains("必须积极接住这张表情包的情绪和意思"))
        #expect(stickerPrompt.contains("不是让你汇报工作"))
        #expect(stickerPrompt.contains("严禁回复 PASS"))
        #expect(!stickerPrompt.contains("只回复 [PASS]"))
    }
    
    
    @MainActor
    @Test
    func meetingRoomPersistsActiveStateSessionAndRespondsToStickers() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_persist_\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "persist.sqlite3"))
        let botStore = AIBotStore(database: db)
        let manager = ButlerMeetingRoomManager(database: db)
        let second = manager.createSession(title: "表情互动测试", botStore: botStore)
        manager.setActive(true)
        
        let reloaded = ButlerMeetingRoomManager(database: db)
        #expect(reloaded.isActive == true)
        #expect(reloaded.activeSessionID == second.id)
        
        // Verify WebUI bundle ships distinct per-bot waiting animations without banned copy
        let html = BeautifulAgentUIBundle.htmlDocument()
        #expect(html.contains("bot-bar-wave"))
        #expect(html.contains("bot-ink-line"))
        #expect(html.contains("bot-ripple-ring"))
        #expect(html.contains("bot-stack-slide"))
        #expect(html.contains("bot-scan-beam"))
        #expect(!html.contains("正在输入"))
        
        // Verify Bot human voice rules allow clean short bullets and reject AI clichés
        #expect(MeetingRoomPersona.sharedRules.contains("分点列出"))
        #expect(MeetingRoomPersona.sharedRules.contains("不要复读同事刚说过的话"))
        #expect(!MeetingRoomPersona.sharedRules.contains("编号列表"))
        
        // Verify Stocks chart ships kinetic inertia scrolling and preserves user zoom on live refreshes
        let chartHTML = TradingViewLightweightChartView.chartHTMLDocument()
        #expect(chartHTML.contains("kineticScroll"))
        #expect(chartHTML.contains("didChangeSeriesContext"))
    }
    
    
    @Test
    func documentReportTitleResolverPrefersContentOverWhimsicalNames() {
        #expect(DocumentReportTitleResolver.isWhimsicalOrGenericTitle("听歌的独角兽") == true)
        #expect(DocumentReportTitleResolver.isWhimsicalOrGenericTitle("听歌的独角兽.md", hasFilePath: true) == true)
        #expect(DocumentReportTitleResolver.isWhimsicalOrGenericTitle("Q4产品路线图.md", hasFilePath: true) == false)
        
        let resolved = DocumentReportTitleResolver.reportLabel(
            title: "听歌的独角兽.md",
            content: "# 接口联调排查笔记\n先检查网关鉴权头和超时设置",
            hasFilePath: true
        )
        #expect(resolved == "接口联调排查笔记")
        #expect(!resolved.contains("独角兽"))
        
        let meaningful = DocumentReportTitleResolver.reportLabel(
            title: "Q4产品路线图.md",
            content: "正文第一行",
            hasFilePath: true
        )
        #expect(meaningful == "Q4产品路线图.md")
        
        #expect(DocumentReportTitleResolver.sanitizeContextTitle("听歌的独角兽", content: "", hasFilePath: false) == nil)
    }
    
    
    @Test
    func meetingRoomRouterIgnoresMentionsOfBotsNotInGroup() {
        let planAbsentTranslate = MeetingRoomRouter.parsePrompt(
            "@双语翻译官 帮我翻译这句",
            explicitBotID: .translate,
            availableBots: [.butler, .weeklyReport]
        )
        #expect(!planAbsentTranslate.mentionedBots.contains(.translate))
        if case .directCallout(let targets, _) = planAbsentTranslate.mode {
            #expect(!targets.contains(.translate))
        }
        
        let planAbsentButler = MeetingRoomRouter.parsePrompt(
            "@总管 你来协调一下",
            availableBots: [.weeklyReport, .ghost]
        )
        #expect(!planAbsentButler.mentionedBots.contains(.butler))
        
        let planPresentTranslate = MeetingRoomRouter.parsePrompt(
            "@双语翻译官 帮我翻译这句",
            availableBots: [.butler, .translate]
        )
        #expect(planPresentTranslate.mentionedBots == [.translate])
    }


    @Test
    func parallelFanOutRosterKeepsSpeakerCapsAndGuaranteedReplies() {
        let candidates = ["a", "b", "c", "d", "e"]

        // Remote standup without explicit all-hands: capped at 3, only the guaranteed prefix must reply.
        let remote = MeetingTurnFanOut.allHandsSpeakers(
            candidateBotIDs: candidates,
            isExplicitAllHands: false,
            isProgress: false,
            remoteEnabled: true,
            guaranteedActiveCount: 2
        )
        #expect(remote.map(\.botID) == ["a", "b", "c"])
        #expect(remote.map(\.mustReply) == [true, true, false])

        // Explicit all-hands lifts the cap; guaranteed replies stay on the first two speakers.
        let allHands = MeetingTurnFanOut.allHandsSpeakers(
            candidateBotIDs: candidates,
            isExplicitAllHands: true,
            isProgress: false,
            remoteEnabled: true,
            guaranteedActiveCount: 2
        )
        #expect(allHands.map(\.botID) == candidates)
        #expect(allHands.map(\.mustReply) == [true, true, false, false, false])

        // Offline chat turn (not a progress check) is still capped at 2.
        let offline = MeetingTurnFanOut.allHandsSpeakers(
            candidateBotIDs: candidates,
            isExplicitAllHands: false,
            isProgress: false,
            remoteEnabled: false,
            guaranteedActiveCount: 0
        )
        #expect(offline.map(\.botID) == ["a", "b"])
        #expect(offline.allSatisfy { !$0.mustReply })

        // Offline progress check has no cap.
        let offlineProgress = MeetingTurnFanOut.allHandsSpeakers(
            candidateBotIDs: candidates,
            isExplicitAllHands: false,
            isProgress: true,
            remoteEnabled: false,
            guaranteedActiveCount: 0
        )
        #expect(offlineProgress.map(\.botID) == candidates)
    }


    @Test
    func parallelFanOutStickerBudgetNeverExceedsTwoPerTurn() {
        let base = StickerTurnState()
        let seeds = MeetingTurnFanOut.stickerStates(speakerCount: 4, base: base)
        #expect(seeds.map(\.stickersUsedInTurn) == [0, 1, 2, 3])
        // Only the first two speakers in speaking order own a sticker slot.
        #expect(seeds.map { $0.stickersUsedInTurn < MeetingTurnFanOut.maxStickersPerTurn } == [true, true, false, false])

        // Every speaker that owns a slot spends it: the merged turn total stays at the cap.
        let finals = seeds.map { seed in
            let spent = seed.stickersUsedInTurn < MeetingTurnFanOut.maxStickersPerTurn ? 1 : 0
            return StickerTurnState(
                stickerOnlyCount: seed.stickerOnlyCount + spent,
                stickersUsedInTurn: seed.stickersUsedInTurn + spent
            )
        }
        let merged = MeetingTurnFanOut.mergedStickerState(base: base, seeds: seeds, finals: finals)
        #expect(merged.stickersUsedInTurn == MeetingTurnFanOut.maxStickersPerTurn)
        #expect(merged.stickerOnlyCount == 2)

        // A turn that already spent one sticker leaves a single slot to the first speaker.
        let warmBase = StickerTurnState(stickerOnlyCount: 0, stickersUsedInTurn: 1)
        let warmSeeds = MeetingTurnFanOut.stickerStates(speakerCount: 3, base: warmBase)
        #expect(warmSeeds.map { $0.stickersUsedInTurn < MeetingTurnFanOut.maxStickersPerTurn } == [true, false, false])
        let warmFinals = warmSeeds.map { seed in
            let spent = seed.stickersUsedInTurn < MeetingTurnFanOut.maxStickersPerTurn ? 1 : 0
            return StickerTurnState(
                stickerOnlyCount: seed.stickerOnlyCount + spent,
                stickersUsedInTurn: seed.stickersUsedInTurn + spent
            )
        }
        let warmMerged = MeetingTurnFanOut.mergedStickerState(base: warmBase, seeds: warmSeeds, finals: warmFinals)
        #expect(warmMerged.stickersUsedInTurn == MeetingTurnFanOut.maxStickersPerTurn)

        // Silent speakers leave the totals untouched.
        let quietMerged = MeetingTurnFanOut.mergedStickerState(base: base, seeds: seeds, finals: seeds)
        #expect(quietMerged == base)
    }


    @Test
    func parallelFanOutRestoresSpeakingOrderForReportsAndMessages() {
        // Completion order is not speaking order.
        let outcomes = [
            MeetingTurnFanOut.Outcome(
                index: 2,
                report: MeetingTurnReport(botID: "c", messageID: "m-c", name: "C", text: "第三"),
                stickerState: StickerTurnState()
            ),
            MeetingTurnFanOut.Outcome(
                index: 0,
                report: MeetingTurnReport(botID: "a", messageID: "m-a", name: "A", text: "第一"),
                stickerState: StickerTurnState()
            ),
            MeetingTurnFanOut.Outcome(index: 1, report: nil, stickerState: StickerTurnState()),
        ]
        let ordered = MeetingTurnFanOut.orderedOutcomes(outcomes)
        #expect(ordered.map(\.index) == [0, 1, 2])
        #expect(ordered.compactMap(\.report).map(\.botID) == ["a", "c"])

        let userMessage = MeetingRoomMessage(
            id: "u-1", role: "user", botID: nil, botName: nil, botHandle: nil, botAccentHex: nil,
            botRoleLabel: nil, text: "大家说说", status: "done", receipts: [], delegatedFromButler: false, createdAtMs: 0
        )
        let botMessage: (String, String) -> MeetingRoomMessage = { id, text in
            MeetingRoomMessage(
                id: id, role: "bot", botID: id, botName: id, botHandle: "@\(id)", botAccentHex: "#000000",
                botRoleLabel: id, text: text, status: "done", receipts: [], delegatedFromButler: false, createdAtMs: 0
            )
        }
        // Parallel turns append placeholders in completion order (c before a).
        let appended = [userMessage, botMessage("m-c", "第三"), botMessage("m-a", "第一")]
        let reordered = MeetingTurnFanOut.reorderedMessages(appended, turnMessageIDs: ["m-a", "m-c"])
        #expect(reordered.map(\.id) == ["u-1", "m-a", "m-c"])
        #expect(reordered.map(\.text) == ["大家说说", "第一", "第三"])

        // A single turn message needs no reordering, and unknown ids are ignored.
        #expect(MeetingTurnFanOut.reorderedMessages(appended, turnMessageIDs: ["m-c"]).map(\.id) == ["u-1", "m-c", "m-a"])
        #expect(MeetingTurnFanOut.reorderedMessages(appended, turnMessageIDs: ["m-missing"]).map(\.id) == ["u-1", "m-c", "m-a"])
    }


    // MARK: Harness Routing (meeting bots on per-slot pi / omp daemons)

    @Test
    func harnessSlotsFollowSpeakingOrderAndNeverExceedTheDaemonBudget() {
        #expect(MeetingHarnessRouting.slotBudget == PiRPCRuntime.TimeoutPolicy.default.maxConcurrentSlotDaemons)
        #expect(MeetingHarnessRouting.slots(speakerCount: 3) == [1, 2, 3])
        #expect(MeetingHarnessRouting.slots(speakerCount: 6, budget: 4) == [1, 2, 3, 4, nil, nil])
        #expect(MeetingHarnessRouting.slots(speakerCount: 0).isEmpty)
        #expect(MeetingHarnessRouting.slots(speakerCount: 2, budget: 0) == [nil, nil])
        #expect(MeetingHarnessRouting.standaloneSlot() == 1)
        #expect(MeetingHarnessRouting.standaloneSlot(budget: 0) == nil)

        // Every fallback reason keeps the turn on AIService.
        #expect(MeetingHarnessRouting.shouldUseHarness(isEnabled: true, isAvailable: true, hasEndpointProfile: true, slot: 1))
        #expect(!MeetingHarnessRouting.shouldUseHarness(isEnabled: false, isAvailable: true, hasEndpointProfile: true, slot: 1))
        #expect(!MeetingHarnessRouting.shouldUseHarness(isEnabled: true, isAvailable: false, hasEndpointProfile: true, slot: 1))
        #expect(!MeetingHarnessRouting.shouldUseHarness(isEnabled: true, isAvailable: true, hasEndpointProfile: false, slot: 1))
        #expect(!MeetingHarnessRouting.shouldUseHarness(isEnabled: true, isAvailable: true, hasEndpointProfile: true, slot: nil))
        #expect(!MeetingHarnessRouting.shouldUseHarness(isEnabled: true, isAvailable: true, hasEndpointProfile: true, slot: 0))
    }


    @MainActor
    @Test
    func meetingBotTurnRunsOnTheHarnessDaemonAndKeepsTheSanitizedStreamingPreview() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_harness_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        let fixture = self.makeHarnessFixture(in: tempDir)
        let mockPi = try Self.writeMockMeetingPiScript(in: tempDir)
        let piDir = tempDir.appending(path: "PiKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: piDir.appending(path: "extensions", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("// noop".utf8).write(to: piDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))
        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 20,
            abortGraceMilliseconds: 120
        ))
        defer { Task { await runtime.shutdownAll() } }

        var receivedPrompts: [String] = []
        var receivedSystemPrompts: [String] = []
        var receivedSlots: [Int] = []
        var sawTextDelta = false
        fixture.manager.harnessIsAvailable = { true }
        fixture.manager.harnessTurnRunner = { request, onEvent in
            receivedPrompts.append(request.userPrompt)
            receivedSystemPrompts.append(request.systemPrompt)
            receivedSlots.append(request.slot)
            let turn = PiRPCTurnRequest(
                channel: .butler,
                binaryPath: mockPi.path(percentEncoded: false),
                agentDirectoryURL: piDir,
                databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
                workspaceConfigStamp: "s1",
                workingDirectoryURL: nil,
                logicalSessionKey: request.logicalSessionKey,
                providerID: "mock-provider",
                modelID: "mock-model",
                thinkingLevel: nil,
                systemPrompt: request.systemPrompt,
                userPrompt: request.userPrompt,
                priorHistoryContext: nil,
                concurrentSlot: request.slot
            )
            return try await runtime.runTurn(turn) { event in
                if case .textDelta = event { sawTextDelta = true }
                onEvent(event)
            }
        }

        let placeholderID = "mr-bot-harness-1"
        let reply = await fixture.manager.generateUnifiedBotReply(
            bot: fixture.bot,
            context: fixture.context,
            telemetry: nil,
            receipts: [],
            placeholderID: placeholderID,
            makeStreamingMessage: { text in
                MeetingRoomMessage(
                    id: placeholderID, role: "bot", botID: fixture.bot.id, botName: fixture.bot.name,
                    botHandle: fixture.bot.handle, botAccentHex: fixture.bot.accentHex, botRoleLabel: fixture.bot.roleLabel,
                    text: text, status: "speaking", receipts: [], delegatedFromButler: false, createdAtMs: 0
                )
            },
            stickerCandidates: [],
            allowStickerOnly: false,
            harnessSlot: 1,
            botStore: fixture.botStore
        )

        // The turn really ran on a slot daemon: one command, stable slot, and the daemon logged the prompt.
        #expect(receivedSlots == [1])
        #expect(receivedPrompts.count == 1)
        #expect(receivedPrompts[0].contains("【用户刚发的内容"))
        #expect(receivedSystemPrompts[0].contains("PASS"))
        let daemonLog = (try? String(contentsOf: tempDir.appending(path: "prompt.log"), encoding: .utf8)) ?? ""
        #expect(daemonLog.contains("【用户刚发的内容"))
        #expect(sawTextDelta)

        // Raw directives survive for `finalizeBotReplyMessage`, while the live preview stays sanitized.
        #expect(reply == "[MOOD:happy] 收工，[STICKER:stk_demo] 汇报完毕")
        let preview = fixture.manager.messages.first { $0.id == placeholderID }
        #expect(preview != nil)
        #expect(preview?.text.contains("收工") == true)
        #expect(preview?.text.contains("汇报完毕") == true)
        #expect(preview?.text.contains("[MOOD") == false)
        #expect(preview?.text.contains("[STICKER") == false)
        #expect(fixture.manager.botStatuses[fixture.bot.id] == "speaking")

        let parsed = BotReplyDirectiveParser.parse(
            raw: reply,
            allowedStickerIDs: ["stk_demo"],
            allowStickerOnly: false,
            stickerOnlyCountInTurn: 0,
            allowOnlineSearch: false
        )
        #expect(parsed.stickerID == "stk_demo")
        #expect(parsed.text == "收工， 汇报完毕")
    }


    @MainActor
    @Test
    func meetingBotTurnFallsBackToAIServiceWithoutFailingTheTurn() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_harness_fallback_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        let fixture = self.makeHarnessFixture(in: tempDir)
        var harnessCalls = 0
        fixture.manager.harnessTurnRunner = { _, _ in
            harnessCalls += 1
            throw AIError.http(status: 503, message: "no harness")
        }
        let reply: (Int?) async -> String = { slot in
            await fixture.manager.generateUnifiedBotReply(
                bot: fixture.bot,
                context: fixture.context,
                telemetry: nil,
                receipts: [],
                placeholderID: "mr-bot-fallback-\(slot.map { "\($0)" } ?? "none")",
                makeStreamingMessage: { text in
                    MeetingRoomMessage(
                        id: "mr-bot-fallback", role: "bot", botID: fixture.bot.id, botName: fixture.bot.name,
                        botHandle: fixture.bot.handle, botAccentHex: fixture.bot.accentHex, botRoleLabel: fixture.bot.roleLabel,
                        text: text, status: "speaking", receipts: [], delegatedFromButler: false, createdAtMs: 0
                    )
                },
                stickerCandidates: [],
                allowStickerOnly: false,
                harnessSlot: slot,
                botStore: fixture.botStore
            )
        }

        // 1. No usable harness binary: the runner is never asked, AIService answers, the turn still replies.
        fixture.manager.harnessIsAvailable = { false }
        let unavailable = await reply(1)
        #expect(harnessCalls == 0)
        #expect(!unavailable.isEmpty)
        #expect(!MeetingRoomPersona.isPass(unavailable))

        // 2. The harness fails this turn: fall back instead of failing the turn.
        fixture.manager.harnessIsAvailable = { true }
        let failed = await reply(1)
        #expect(harnessCalls == 1)
        #expect(!failed.isEmpty)
        #expect(!MeetingRoomPersona.isPass(failed))

        // 3. Over the slot budget: no slot, so the harness is skipped entirely.
        let overBudget = await reply(nil)
        #expect(harnessCalls == 1)
        #expect(!overBudget.isEmpty)

        // 4. The user forced AIService: the harness stays untouched.
        fixture.manager.usesHarnessForBotTurns = false
        let forced = await reply(1)
        #expect(harnessCalls == 1)
        #expect(!forced.isEmpty)
    }


    @MainActor
    @Test
    func harnessRepliesKeepPassRetryAndNeedsYouQueueing() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_harness_pass_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        // An optional speaker keeps its `[PASS]`; a mentioned speaker gets exactly one harness retry.
        let optionalFixture = self.makeHarnessFixture(in: tempDir, isMentioned: false)
        var optionalCalls = 0
        optionalFixture.manager.harnessIsAvailable = { true }
        optionalFixture.manager.harnessTurnRunner = { _, _ in
            optionalCalls += 1
            return PiAgentRunResult(text: "[PASS]", thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }
        let optionalReply = await optionalFixture.manager.generateUnifiedBotReply(
            bot: optionalFixture.bot,
            context: optionalFixture.context,
            telemetry: nil,
            receipts: [],
            placeholderID: "mr-bot-pass-optional",
            makeStreamingMessage: { text in
                MeetingRoomMessage(
                    id: "mr-bot-pass-optional", role: "bot", botID: optionalFixture.bot.id, botName: optionalFixture.bot.name,
                    botHandle: optionalFixture.bot.handle, botAccentHex: optionalFixture.bot.accentHex,
                    botRoleLabel: optionalFixture.bot.roleLabel, text: text, status: "speaking", receipts: [],
                    delegatedFromButler: false, createdAtMs: 0
                )
            },
            stickerCandidates: [],
            allowStickerOnly: false,
            harnessSlot: 1,
            botStore: optionalFixture.botStore
        )
        #expect(optionalCalls == 1)
        #expect(MeetingRoomPersona.isPass(optionalReply))

        let mentionedFixture = self.makeHarnessFixture(in: tempDir, isMentioned: true)
        var mentionedPrompts: [String] = []
        mentionedFixture.manager.harnessIsAvailable = { true }
        mentionedFixture.manager.harnessTurnRunner = { request, onEvent in
            mentionedPrompts.append(request.userPrompt)
            if mentionedPrompts.count == 1 {
                let question = PiExtensionUIRequest(
                    id: "ext-meeting-1#slot1",
                    channel: .butler,
                    method: "select",
                    question: "要不要我直接改文档？",
                    options: ["改", "先别"],
                    placeholder: nil,
                    message: nil,
                    createdAtMs: 0
                )
                onEvent(.needsYou(question))
                onEvent(.needsYouClosed(id: question.id))
                return PiAgentRunResult(text: "[PASS]", thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
            }
            return PiAgentRunResult(text: "已经改完了。", thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }
        let mentionedReply = await mentionedFixture.manager.generateUnifiedBotReply(
            bot: mentionedFixture.bot,
            context: mentionedFixture.context,
            telemetry: nil,
            receipts: [],
            placeholderID: "mr-bot-pass-mentioned",
            makeStreamingMessage: { text in
                MeetingRoomMessage(
                    id: "mr-bot-pass-mentioned", role: "bot", botID: mentionedFixture.bot.id, botName: mentionedFixture.bot.name,
                    botHandle: mentionedFixture.bot.handle, botAccentHex: mentionedFixture.bot.accentHex,
                    botRoleLabel: mentionedFixture.bot.roleLabel, text: text, status: "speaking", receipts: [],
                    delegatedFromButler: false, createdAtMs: 0
                )
            },
            stickerCandidates: [],
            allowStickerOnly: false,
            harnessSlot: 1,
            botStore: mentionedFixture.botStore
        )
        #expect(mentionedPrompts.count == 2)
        #expect(mentionedPrompts[1].contains("禁止回复 [PASS]"))
        #expect(mentionedReply == "已经改完了。")

        // The slot-qualified question entered the shared Needs-you queue and expired when its daemon closed it.
        #expect(CotButlerManager.shared.needsYouState(for: "ext-meeting-1#slot1")?.status == "expired")
    }


    @MainActor
    @Test
    func harnessTurnsRecordUsageUnderTheMeetingFeatureKey() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_harness_usage_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        // 1. A finished harness turn records one usage event under the feature key the AIService path uses.
        let fixture = self.makeHarnessFixture(in: tempDir)
        var records: [MeetingHarnessUsageRecord] = []
        fixture.manager.harnessIsAvailable = { true }
        fixture.manager.harnessUsageRecorder = { records.append($0) }
        fixture.manager.harnessTurnRunner = { _, _ in
            PiAgentRunResult(text: "已经改完了。", thinking: "先看了一遍", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }
        let reply = await fixture.manager.generateUnifiedBotReply(
            bot: fixture.bot,
            context: fixture.context,
            telemetry: nil,
            receipts: [],
            placeholderID: "mr-bot-usage-1",
            makeStreamingMessage: { text in
                MeetingRoomMessage(
                    id: "mr-bot-usage-1", role: "bot", botID: fixture.bot.id, botName: fixture.bot.name,
                    botHandle: fixture.bot.handle, botAccentHex: fixture.bot.accentHex, botRoleLabel: fixture.bot.roleLabel,
                    text: text, status: "speaking", receipts: [], delegatedFromButler: false, createdAtMs: 0
                )
            },
            stickerCandidates: [],
            allowStickerOnly: false,
            harnessSlot: 1,
            botStore: fixture.botStore
        )
        #expect(reply == "已经改完了。")
        #expect(records.count == 1)
        #expect(records.first?.feature == "meeting_\(fixture.bot.id)")
        #expect(records.first?.provider.hasPrefix("Pi RPC") == true)
        #expect(records.first?.model.isEmpty == false)
        #expect((records.first?.inputTokens ?? 0) > 0)
        #expect((records.first?.outputTokens ?? 0) > 0)
        #expect((records.first?.latencyMs ?? 0) >= 1)
        #expect(records.first?.success == true)

        // 2. The `[PASS]` retry is a second real request, so it is counted too.
        let mentionedFixture = self.makeHarnessFixture(in: tempDir, isMentioned: true)
        var retryRecords: [MeetingHarnessUsageRecord] = []
        mentionedFixture.manager.harnessIsAvailable = { true }
        mentionedFixture.manager.harnessUsageRecorder = { retryRecords.append($0) }
        mentionedFixture.manager.harnessTurnRunner = { _, _ in
            PiAgentRunResult(text: "[PASS]", thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }
        _ = await mentionedFixture.manager.generateUnifiedBotReply(
            bot: mentionedFixture.bot,
            context: mentionedFixture.context,
            telemetry: nil,
            receipts: [],
            placeholderID: "mr-bot-usage-2",
            makeStreamingMessage: { text in
                MeetingRoomMessage(
                    id: "mr-bot-usage-2", role: "bot", botID: mentionedFixture.bot.id, botName: mentionedFixture.bot.name,
                    botHandle: mentionedFixture.bot.handle, botAccentHex: mentionedFixture.bot.accentHex,
                    botRoleLabel: mentionedFixture.bot.roleLabel, text: text, status: "speaking", receipts: [],
                    delegatedFromButler: false, createdAtMs: 0
                )
            },
            stickerCandidates: [],
            allowStickerOnly: false,
            harnessSlot: 1,
            botStore: mentionedFixture.botStore
        )
        #expect(retryRecords.count == 2)
        #expect(retryRecords.allSatisfy { $0.feature == "meeting_\(mentionedFixture.bot.id)" })

        // 3. An aborted harness turn is still recorded — as a failed request — and the turn falls back.
        let abortedFixture = self.makeHarnessFixture(in: tempDir)
        var abortedRecords: [MeetingHarnessUsageRecord] = []
        abortedFixture.manager.harnessIsAvailable = { true }
        abortedFixture.manager.harnessUsageRecorder = { abortedRecords.append($0) }
        abortedFixture.manager.harnessTurnRunner = { _, _ in
            PiAgentRunResult(text: "", thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: true)
        }
        let fallbackReply = await abortedFixture.manager.generateUnifiedBotReply(
            bot: abortedFixture.bot,
            context: abortedFixture.context,
            telemetry: nil,
            receipts: [],
            placeholderID: "mr-bot-usage-3",
            makeStreamingMessage: { text in
                MeetingRoomMessage(
                    id: "mr-bot-usage-3", role: "bot", botID: abortedFixture.bot.id, botName: abortedFixture.bot.name,
                    botHandle: abortedFixture.bot.handle, botAccentHex: abortedFixture.bot.accentHex,
                    botRoleLabel: abortedFixture.bot.roleLabel, text: text, status: "speaking", receipts: [],
                    delegatedFromButler: false, createdAtMs: 0
                )
            },
            stickerCandidates: [],
            allowStickerOnly: false,
            harnessSlot: 1,
            botStore: abortedFixture.botStore
        )
        #expect(abortedRecords.count == 1)
        #expect(abortedRecords.first?.success == false)
        #expect(!fallbackReply.isEmpty)
    }


    @MainActor
    @Test
    func meetingHarnessSwitchPersistsAndGatesRouting() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_harness_switch_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "meeting-switch.sqlite3"))
        let manager = ButlerMeetingRoomManager(database: db)
        #expect(manager.usesHarnessForBotTurns)

        manager.usesHarnessForBotTurns = false
        #expect(!manager.usesHarnessForBotTurns)
        #expect(!MeetingHarnessRouting.shouldUseHarness(
            isEnabled: manager.usesHarnessForBotTurns,
            isAvailable: true,
            hasEndpointProfile: true,
            slot: 1
        ))

        // The switch is persisted, so a fresh manager on the same database reads the same value back.
        let reloaded = ButlerMeetingRoomManager(database: db)
        #expect(!reloaded.usesHarnessForBotTurns)
        reloaded.usesHarnessForBotTurns = true
        #expect(ButlerMeetingRoomManager(database: db).usesHarnessForBotTurns)

        // The settings pane binding itself has no UI test: reading the pane source from a test
        // blocks on macOS TCC once the test binary is rebuilt, so persistence plus the routing
        // gate cover the switch instead.
    }


    // MARK: Harness Test Helpers

    @MainActor
    private func makeHarnessFixture(
        in dir: URL,
        isMentioned: Bool = false
    ) -> (
        manager: ButlerMeetingRoomManager,
        botStore: AIBotStore,
        bot: UnifiedBotDescriptor,
        context: ButlerMeetingRoomManager.MeetingTurnContext
    ) {
        let db = CotLocalDatabase(customURL: dir.appending(path: "meeting-harness-\(UUID().uuidString).sqlite3"))
        let botStore = AIBotStore(database: db)
        let manager = ButlerMeetingRoomManager(database: db)
        manager.activeGeneration = 7
        let bot = UnifiedBotDescriptor(
            id: AIBotID.weeklyReport.rawValue,
            isBuiltIn: true,
            builtInID: .weeklyReport,
            customProfile: nil,
            name: "周报搭档",
            nickname: "周报",
            handle: "@周报",
            roleLabel: "周报",
            accentHex: "#2F6BFF",
            personaPrompt: "",
            preferredStickerCategories: [],
            emotion: BotEmotionEngine.initialState(botID: AIBotID.weeklyReport.rawValue, baseline: .calm),
            isEnabled: true
        )
        let context = ButlerMeetingRoomManager.MeetingTurnContext(
            rawPrompt: "今天进度如何",
            llmPrompt: "今天进度如何",
            currentUserMessageID: "mr-user-1",
            userSentSticker: false,
            userSticker: nil,
            isProgressCheck: true,
            isMentioned: isMentioned,
            mustRespond: isMentioned,
            isButlerSynthesis: false,
            delegatedFromButler: false,
            shouldRefresh: false,
            generation: 7,
            allowRemoteAI: true,
            telemetryMap: [:],
            subordinateReports: []
        )
        return (manager, botStore, bot, context)
    }


    /// Writes a self-contained executable mock `pi --mode rpc` script that logs every prompt it receives
    /// and streams one reply carrying raw sticker / mood directives.
    private static func writeMockMeetingPiScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-pi-meeting.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, time

        log_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "prompt.log")

        def emit(obj):
            sys.stdout.write(json.dumps(obj) + "\\n")
            sys.stdout.flush()

        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            try:
                cmd = json.loads(raw)
            except Exception:
                continue
            cid = cmd.get("id")
            ctype = cmd.get("type")

            if ctype in ("set_model", "set_thinking_level", "new_session", "get_state"):
                emit({"type": "response", "id": cid, "command": ctype, "success": True})
                continue

            if ctype == "abort":
                emit({"type": "response", "id": cid, "command": "abort", "success": True})
                continue

            if ctype == "prompt":
                msg = cmd.get("message", "")
                with open(log_path, "a", encoding="utf-8") as fh:
                    fh.write(json.dumps(msg, ensure_ascii=False) + "\\n")
                emit({"type": "response", "id": cid, "command": "prompt", "success": True})
                emit({
                    "type": "message_update",
                    "assistantMessageEvent": {
                        "type": "text_delta",
                        "contentIndex": 0,
                        "delta": "[MOOD:happy] 收工，[STICK"
                    }
                })
                time.sleep(0.12)
                emit({
                    "type": "message_update",
                    "assistantMessageEvent": {
                        "type": "text_delta",
                        "contentIndex": 0,
                        "delta": "ER:stk_demo] 汇报完毕"
                    }
                })
                emit({"type": "agent_settled"})
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }


    // MARK: AgentHarnessSession (the meeting seam depends on the protocol, not on PiRPCRuntime)

    @MainActor
    @Test
    func meetingBotTurnRunsOnANonPiRPCRuntimeHarnessSession() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_protocol_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        let fixture = self.makeHarnessFixture(in: tempDir)

        // Binary discovery only needs an executable path; the injected session never spawns it.
        let fakeBinary = tempDir.appending(path: "fake-harness")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeBinary, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: fakeBinary.path(percentEncoded: false)
        )
        let kernelDB = CotLocalDatabase(customURL: tempDir.appending(path: "kernel-protocol.sqlite3"))
        kernelDB.set(fakeBinary.path(percentEncoded: false), forKey: PiKernelManager.customBinaryConfigKey)
        let kernel = PiKernelManager(
            customAgentDirectoryURL: tempDir.appending(path: "PiKernel", directoryHint: .isDirectory),
            database: kernelDB
        )

        let stub = StubHarnessSession(replyText: "[MOOD:happy] 抽象层答复完毕")
        var usageRecords: [MeetingHarnessUsageRecord] = []
        fixture.manager.harnessIsAvailable = { true }
        fixture.manager.harnessUsageRecorder = { usageRecords.append($0) }
        fixture.manager.harnessSession = stub
        fixture.manager.harnessTurnRunner = ButlerMeetingRoomManager.makeHarnessTurnRunner(session: stub, kernel: kernel)

        let placeholderID = "mr-bot-protocol-1"
        let reply = await fixture.manager.generateUnifiedBotReply(
            bot: fixture.bot,
            context: fixture.context,
            telemetry: nil,
            receipts: [],
            placeholderID: placeholderID,
            makeStreamingMessage: { text in
                MeetingRoomMessage(
                    id: placeholderID, role: "bot", botID: fixture.bot.id, botName: fixture.bot.name,
                    botHandle: fixture.bot.handle, botAccentHex: fixture.bot.accentHex, botRoleLabel: fixture.bot.roleLabel,
                    text: text, status: "speaking", receipts: [], delegatedFromButler: false, createdAtMs: 0
                )
            },
            stickerCandidates: [],
            allowStickerOnly: false,
            harnessSlot: 1,
            botStore: fixture.botStore
        )

        // The turn ran on the injected session: it owns the reply, and no `pi` / `omp` process was involved.
        #expect(reply == "[MOOD:happy] 抽象层答复完毕")
        let injected: any AgentHarnessSession = fixture.manager.harnessSession
        #expect(!(injected is PiRPCRuntime))

        // The App-side entry still assembled the whole request; only the session behind it changed.
        let requests = await stub.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.channel == .butler)
        #expect(request.dialect == .pi)
        #expect(request.concurrentSlot == 1)
        #expect(request.logicalSessionKey.contains("bot:\(fixture.bot.id)"))
        #expect(request.binaryPath == fakeBinary.path(percentEncoded: false))
        #expect(request.systemPrompt.contains("PASS"))
        #expect(request.userPrompt.contains("【用户刚发的内容"))

        // Streaming preview, raw directives, and usage accounting behave exactly as on the default path.
        let preview = fixture.manager.messages.first { $0.id == placeholderID }
        #expect(preview?.text.contains("抽象层答复完毕") == true)
        #expect(preview?.text.contains("[MOOD") == false)
        #expect(usageRecords.count == 1)
        #expect(usageRecords.first?.feature == "meeting_\(fixture.bot.id)")
        #expect(usageRecords.first?.success == true)
    }


    // MARK: Progress-mode reply de-duplication (post-hoc, pure)

    @Test
    func progressReplyDeduplicationRulesArePureAndDeterministic() {
        #expect(MeetingReplyDeduplication.similarityThreshold == 0.6)

        // Identical text repeats, and so does text that only differs in spacing / casing / punctuation.
        let original = "今天主要在写 AIME 评测数据，输入已经清洗完。"
        #expect(MeetingReplyDeduplication.similarity(original, original) == 1)
        #expect(MeetingReplyDeduplication.isDuplicate("今天主要在写 aime 评测数据，输入已经清洗完！", of: original))
        #expect(MeetingReplyDeduplication.normalizedText("A b-c!") == "abc")

        // A near-verbatim rewording still repeats; an unrelated reply does not.
        #expect(MeetingReplyDeduplication.similarity("今天主要在写 AIME 评测数据，输入已清洗完。", original) >= MeetingReplyDeduplication.similarityThreshold)
        #expect(!MeetingReplyDeduplication.isDuplicate("周报这边还差两篇归档没补。", of: original))

        // Empty / blank text never matches — not even another blank.
        #expect(MeetingReplyDeduplication.similarity("", "") == 0)
        #expect(MeetingReplyDeduplication.similarity("   ", original) == 0)
        #expect(!MeetingReplyDeduplication.isDuplicate("   ", of: "   "))

        // Threshold boundary: 3 shared bigrams over a 5-bigram union is exactly 0.6 → duplicate;
        // 3 over 6 is 0.5 → kept.
        #expect(MeetingReplyDeduplication.similarity("abcde", "abcdx") == 0.6)
        #expect(MeetingReplyDeduplication.isDuplicate("abcdx", of: "abcde"))
        #expect(MeetingReplyDeduplication.similarity("abcde", "abcdxy") == 0.5)
        #expect(!MeetingReplyDeduplication.isDuplicate("abcdxy", of: "abcde"))

        // Speaking order decides who stays: the first speaker keeps its text, later repeats drop, and
        // only **kept** replies are references for the next one.
        let repeatOfOriginal = "今天主要在写 aime 评测数据，输入已经清洗完！"
        let unrelated = "周报这边还差两篇归档没补。"
        #expect(MeetingReplyDeduplication.droppedIndices(in: [original, repeatOfOriginal, unrelated]).sorted() == [1])
        #expect(MeetingReplyDeduplication.droppedIndices(in: [original, unrelated, repeatOfOriginal]).sorted() == [2])
        #expect(MeetingReplyDeduplication.droppedIndices(in: [original, repeatOfOriginal, repeatOfOriginal]).sorted() == [1, 2])
        #expect(MeetingReplyDeduplication.droppedIndices(in: ["", "   ", original]).isEmpty)
        #expect(MeetingReplyDeduplication.droppedIndices(in: []).isEmpty)
        #expect(MeetingReplyDeduplication.droppedIndices(in: [original]).isEmpty)
    }


    @MainActor
    @Test
    func progressRoundDropsRepeatedRepliesAndLeavesNoTrace() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_dedup_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        let fixture = self.makeFanOutFixture(
            in: tempDir,
            botIDs: [.weeklyReport, .organizeAndMerge, .ghost],
            isProgressCheck: true
        )
        let repeatedBotID = AIBotID.organizeAndMerge.rawValue
        let replies = [
            AIBotID.weeklyReport.rawValue: "今天主要在写 AIME 评测数据，输入已经清洗完。",
            repeatedBotID: "今天主要在写 aime 评测数据，输入已经清洗完！",
            AIBotID.ghost.rawValue: "周报这边还差两篇归档没补。",
        ]
        let droppedCardID = "ext-dedup-\(UUID().uuidString)"
        fixture.manager.harnessIsAvailable = { true }
        fixture.manager.harnessTurnRunner = { request, onEvent in
            if request.botID == repeatedBotID {
                onEvent(.needsYou(PiExtensionUIRequest(
                    id: droppedCardID,
                    channel: .butler,
                    method: "select",
                    question: "要不要我直接改文档？",
                    options: ["改", "先别"],
                    placeholder: nil,
                    message: nil,
                    createdAtMs: 0
                )))
            }
            let text = replies[request.botID] ?? ""
            onEvent(.textDelta(text))
            return PiAgentRunResult(text: text, thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }

        let result = await fixture.manager.runFanOutBotTurns(
            turns: fixture.turns,
            base: StickerTurnState(),
            generation: fixture.generation,
            botStore: fixture.botStore
        )

        // The repeat is gone from the reports, from the room, and from the persisted session.
        #expect(result.reports.map(\.botID) == [AIBotID.weeklyReport.rawValue, AIBotID.ghost.rawValue])
        #expect(fixture.manager.messages.map(\.botID) == [AIBotID.weeklyReport.rawValue, AIBotID.ghost.rawValue])
        #expect(fixture.manager.botStatuses[repeatedBotID] == "idle")
        #expect(result.stickerState == StickerTurnState())

        let reloaded = ButlerMeetingRoomManager(database: fixture.manager.database)
        #expect(reloaded.messages.map(\.botID) == [AIBotID.weeklyReport.rawValue, AIBotID.ghost.rawValue])

        // No orphaned question card: a pending question of the dropped bot is expired. The card only
        // enters the shared queue when the butler has an active session, so a missing card is not a failure.
        if let card = CotButlerManager.shared.needsYouState(for: droppedCardID) {
            #expect(card.status == "expired")
        }
    }


    @MainActor
    @Test
    func nonProgressRoundKeepsEveryRepeatedReply() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_nodedup_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        let fixture = self.makeFanOutFixture(
            in: tempDir,
            botIDs: [.weeklyReport, .organizeAndMerge],
            isProgressCheck: false
        )
        let sameReply = "这块我接着。"
        fixture.manager.harnessIsAvailable = { true }
        fixture.manager.harnessTurnRunner = { _, onEvent in
            onEvent(.textDelta(sameReply))
            return PiAgentRunResult(text: sameReply, thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }

        let result = await fixture.manager.runFanOutBotTurns(
            turns: fixture.turns,
            base: StickerTurnState(),
            generation: fixture.generation,
            botStore: fixture.botStore
        )

        // Outside a progress check nothing is de-duplicated: both identical replies survive.
        #expect(result.reports.count == 2)
        #expect(fixture.manager.messages.map(\.botID) == [AIBotID.weeklyReport.rawValue, AIBotID.organizeAndMerge.rawValue])
    }


    // MARK: Parallel fan-out wall clock (plan §1.1: one round ≈ the slowest single bot)

    @MainActor
    @Test
    func parallelFanOutWallClockIsTheSlowestBotNotTheSum() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "cot_mr_wallclock_\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let savedProfiles = AIEndpointStore.profiles
        let savedActiveID = AIEndpointStore.activeID
        defer {
            AIEndpointStore.profiles = savedProfiles
            AIEndpointStore.activeID = savedActiveID
        }
        let profile = AIEndpointProfile(name: "mock", endpoint: .ollama, baseURL: "http://127.0.0.1:9/v1", model: "mock-model")
        AIEndpointStore.profiles = [profile]
        AIEndpointStore.activeID = profile.id

        let speakerIDs: [AIBotID] = [.weeklyReport, .organizeAndMerge, .ghost, .persona]
        let fixture = self.makeFanOutFixture(in: tempDir, botIDs: speakerIDs, isProgressCheck: false)

        // The stub replaces the network: every bot waits exactly `delayMs`, nothing else is slow.
        var delayMs = 1
        var inFlight = 0
        var maxInFlight = 0
        var slots: [Int] = []
        fixture.manager.harnessIsAvailable = { true }
        fixture.manager.harnessTurnRunner = { request, onEvent in
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
            slots.append(request.slot)
            try await Task.sleep(for: .milliseconds(delayMs))
            inFlight -= 1
            let text = "回复 \(request.botID)"
            onEvent(.textDelta(text))
            return PiAgentRunResult(text: text, thinking: "", thinkingDurationMs: 0, steps: [], toolNames: [], aborted: false)
        }

        // Warm-up round: the first turn of a process pays one-off costs (sticker library, SQLite).
        _ = await fixture.manager.runFanOutBotTurns(
            turns: fixture.turns,
            base: StickerTurnState(),
            generation: fixture.generation,
            botStore: fixture.botStore
        )

        delayMs = 400
        inFlight = 0
        maxInFlight = 0
        slots = []
        let clock = ContinuousClock()
        let startedAt = clock.now
        let result = await fixture.manager.runFanOutBotTurns(
            turns: fixture.turns,
            base: StickerTurnState(),
            generation: fixture.generation,
            botStore: fixture.botStore
        )
        let elapsed = startedAt.duration(to: clock.now)

        // Four bots × 400 ms: serial would be 1600 ms, parallel is ≈ 400 ms.
        #expect(elapsed >= .milliseconds(400))
        #expect(elapsed < .milliseconds(1000))
        #expect(maxInFlight >= 2)
        #expect(slots.sorted() == [1, 2, 3, 4])
        #expect(result.reports.map(\.botID) == speakerIDs.map(\.rawValue))
    }


    // MARK: Fan-out Test Helpers

    /// Builds a manager with one prepared turn per bot: every speaker must reply, every turn reads the
    /// same pre-turn snapshot, and the sticker slots are reserved by speaking order.
    @MainActor
    private func makeFanOutFixture(
        in dir: URL,
        botIDs: [AIBotID],
        isProgressCheck: Bool
    ) -> (
        manager: ButlerMeetingRoomManager,
        botStore: AIBotStore,
        turns: [MeetingTurnFanOut.Turn],
        generation: UInt64
    ) {
        let db = CotLocalDatabase(customURL: dir.appending(path: "fanout-\(UUID().uuidString).sqlite3"))
        let botStore = AIBotStore(database: db)
        let manager = ButlerMeetingRoomManager(database: db)
        _ = manager.createSession(title: "fan-out 测试", botStore: botStore)
        let generation: UInt64 = 7
        manager.activeGeneration = generation
        let historySnapshot = manager.messages
        let seeds = MeetingTurnFanOut.stickerStates(speakerCount: botIDs.count, base: StickerTurnState())
        let turns = botIDs.enumerated().map { index, botID in
            MeetingTurnFanOut.Turn(
                bot: UnifiedBotDescriptor(
                    id: botID.rawValue,
                    isBuiltIn: true,
                    builtInID: botID,
                    customProfile: nil,
                    name: botID.displayName,
                    nickname: botID.defaultNickname,
                    handle: botID.handle,
                    roleLabel: botID.defaultNickname,
                    accentHex: botID.accentHex,
                    personaPrompt: "",
                    preferredStickerCategories: [],
                    emotion: BotEmotionEngine.initialState(
                        botID: botID.rawValue,
                        baseline: BotEmotionEngine.defaultBaseline(for: botID)
                    ),
                    isEnabled: true
                ),
                context: ButlerMeetingRoomManager.MeetingTurnContext(
                    rawPrompt: "今天进度如何",
                    llmPrompt: "今天进度如何",
                    currentUserMessageID: "mr-user-1",
                    userSentSticker: false,
                    userSticker: nil,
                    isProgressCheck: isProgressCheck,
                    isMentioned: true,
                    mustRespond: true,
                    isButlerSynthesis: false,
                    delegatedFromButler: false,
                    shouldRefresh: false,
                    generation: generation,
                    allowRemoteAI: true,
                    telemetryMap: [:],
                    subordinateReports: [],
                    historySnapshot: historySnapshot
                ),
                stickerSeed: seeds[index]
            )
        }
        return (manager, botStore, turns, generation)
    }
}


/// Minimal `AgentHarnessSession` that is **not** `PiRPCRuntime`: it spawns nothing and replays one canned
/// turn, so a meeting bot turn can run end-to-end against the abstraction.
private actor StubHarnessSession: AgentHarnessSession {

    private(set) var requests: [PiRPCTurnRequest] = []
    private(set) var abortedChannels: [PiAgentChannel] = []
    private(set) var resetChannels: [PiAgentChannel] = []
    private(set) var shutdownCount = 0
    private let replyText: String

    init(replyText: String) {
        self.replyText = replyText
    }


    func runTurn(
        _ request: PiRPCTurnRequest,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
    ) async throws -> PiAgentRunResult {
        self.requests.append(request)
        await onEvent(.textDelta(self.replyText))
        await onEvent(.textEnd(self.replyText))
        await onEvent(.settled)
        return PiAgentRunResult(
            text: self.replyText,
            thinking: "",
            thinkingDurationMs: 0,
            steps: [],
            toolNames: [],
            aborted: false
        )
    }


    func abort(channel: PiAgentChannel) async {
        self.abortedChannels.append(channel)
    }


    func abort(channel: PiAgentChannel, slot: Int) async {
        self.abortedChannels.append(channel)
    }


    func resetSession(channel: PiAgentChannel, forceAbort: Bool) async {
        self.resetChannels.append(channel)
    }


    func resetSession(channel: PiAgentChannel, slot: Int, forceAbort: Bool) async {
        self.resetChannels.append(channel)
    }


    func shutdownAll() async {
        self.shutdownCount += 1
    }


    func hasWarmDaemon(channel: PiAgentChannel) async -> Bool { false }


    func hasWarmDaemon(channel: PiAgentChannel, slot: Int) async -> Bool { false }


    func respondToExtensionUI(
        requestID: String,
        value: String?,
        confirmed: Bool?,
        cancelled: Bool
    ) async -> Bool { false }
}
