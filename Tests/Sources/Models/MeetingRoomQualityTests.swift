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
}
