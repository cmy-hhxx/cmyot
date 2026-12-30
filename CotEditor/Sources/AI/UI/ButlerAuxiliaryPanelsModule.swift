//
//  ButlerAuxiliaryPanelsModule.swift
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

import AppKit
import SwiftUI

// MARK: - Butler Auxiliary Panels Deep Module Seam (<= 3 Entry Points)

enum ButlerAuxiliaryPanelsModule {

    enum PanelKind {
        case memoryHistory
        case automations(onClose: () -> Void, onEdit: (BotAutomationRecord) -> Void)
        case automationForm(editingID: String?, initialDraft: BotAutomationDraft?, onClose: () -> Void)
        case policyCalibration(onClose: () -> Void)
        case delegatedTasks(onClose: () -> Void)
    }


    /// Entry Point 1: Pure deterministic policy calibration report synthesis from empirical history samples.
    nonisolated static func evaluatePolicyCalibration(
        meetingRounds: [[String]],
        memoryWrites: [Date],
        automationGaps: [TimeInterval],
        delegationAttempts: [(attempt: Int, completed: Bool)],
        current: [String: String]
    ) -> [PolicyCalibrationReport.Row] {
        PolicyCalibrationReport.rows(
            meetingRounds: meetingRounds,
            memoryWrites: memoryWrites,
            automationGaps: automationGaps,
            delegationAttempts: delegationAttempts,
            current: current
        )
    }


    /// Entry Point 2: Pure delegated-task action availability state machine evaluation.
    nonisolated static func evaluateDelegatedTaskAvailability(
        phase: DelegatedTaskPhase,
        attempt: Int,
        workspacePath: String,
        worktreeExists: Bool,
        maxAttempts: Int = DelegatedTaskStateMachine.maxAttempts
    ) -> DelegatedTaskActions.Availability {
        DelegatedTaskActions.availability(
            phase: phase,
            attempt: attempt,
            workspacePath: workspacePath,
            worktreeExists: worktreeExists,
            maxAttempts: maxAttempts
        )
    }


    /// Entry Point 3: Factory building configured standalone AppKit utility windows for all 5 Butler auxiliary panels.
    @MainActor static func makeAuxiliaryWindow(for kind: PanelKind) -> NSWindow {
        switch kind {
            case .memoryHistory:
                let window = NSWindow(contentViewController: NSHostingController(rootView: BotMemoryHistoryView()))
                window.title = AppLanguage.text("记忆历史", en: "Memory History")
                window.styleMask = [.titled, .closable, .resizable]
                window.isReleasedWhenClosed = false
                window.setContentSize(NSSize(width: 460, height: 420))
                window.center()
                return window

            case let .automations(onClose, onEdit):
                let window = NSWindow(contentViewController: NSHostingController(
                    rootView: AutomationsView(onClose: onClose, onEdit: onEdit)
                ))
                window.title = AppLanguage.text("自动化", en: "Automations")
                window.styleMask = [.titled, .closable, .resizable]
                window.isReleasedWhenClosed = false
                window.setContentSize(NSSize(width: 580, height: 400))
                window.center()
                return window

            case let .automationForm(editingID, initialDraft, onClose):
                let window = NSWindow(contentViewController: NSHostingController(
                    rootView: BotAutomationFormView(
                        onClose: onClose,
                        editingID: editingID,
                        initialDraft: initialDraft
                    )
                ))
                window.title = editingID == nil
                    ? AppLanguage.text("新建自动化", en: "New Automation")
                    : AppLanguage.text("编辑自动化", en: "Edit Automation")
                window.styleMask = [.titled, .closable]
                window.isReleasedWhenClosed = false
                window.center()
                return window

            case let .policyCalibration(onClose):
                let window = NSWindow(contentViewController: NSHostingController(
                    rootView: PolicyCalibrationView(onClose: onClose)
                ))
                window.title = AppLanguage.text("策略校准", en: "Policy Calibration")
                window.styleMask = [.titled, .closable, .resizable]
                window.isReleasedWhenClosed = false
                window.setContentSize(NSSize(width: 560, height: 400))
                window.center()
                return window

            case let .delegatedTasks(onClose):
                let window = NSWindow(contentViewController: NSHostingController(
                    rootView: DelegatedTasksView(onClose: onClose)
                ))
                window.title = AppLanguage.text("委派任务", en: "Delegated Tasks")
                window.styleMask = [.titled, .closable, .resizable]
                window.isReleasedWhenClosed = false
                window.setContentSize(NSSize(width: 600, height: 420))
                window.center()
                return window
        }
    }
}

// MARK: - Memory History Window

/// The recorded `MEMORY.md` changes of one bot, newest first, with the one change the app can still undo.
private struct BotMemoryHistoryView: View {

    @State private var botID: AIBotID = .butler
    @State private var rows: [BotMemoryHistory.Row] = []


    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: self.$botID) {
                ForEach(AIBotID.allCases) { bot in
                    Text(bot.displayName).tag(bot)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if self.rows.isEmpty {
                Text(AppLanguage.text("暂无记忆改动", en: "No memory changes yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(self.rows) { row in
                    BotMemoryHistoryRowView(row: row) { self.undo() }
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 420, minHeight: 320)
        .task { self.reload() }
        .onChange(of: self.botID) { _, _ in self.reload() }
    }


    private func reload() {
        self.rows = CotMemoryStore.shared.memoryHistoryRows(for: self.botID)
    }


    private func undo() {
        _ = CotMemoryStore.shared.undoLastMemoryChange(for: self.botID)
        self.reload()
    }
}


/// One recorded change: when it happened, who made it, how many facts moved, and whether it is still undoable.
private struct BotMemoryHistoryRowView: View {

    let row: BotMemoryHistory.Row
    let onUndo: () -> Void


    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(self.row.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12))
                    .monospacedDigit()
                Text(self.row.author)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text("+\(self.row.addedCount)  −\(self.row.removedCount)")
                .font(.system(size: 12))
                .monospacedDigit()

            if self.row.undoneAt != nil {
                Text(AppLanguage.text("已撤销", en: "Undone"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else if self.row.canUndo {
                Button(AppLanguage.text("撤销", en: "Undo")) { self.onUndo() }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 3)
    }
}


// MARK: - New Automation Window

/// Collects one automation; every field maps straight onto `BotAutomationDraft`, which owns the validation.
private struct BotAutomationFormView: View {

    let onClose: () -> Void
    /// The automation being edited; `nil` creates a new one.
    var editingID: String? = nil
    var initialDraft: BotAutomationDraft? = nil

    @State private var draft = BotAutomationDraft()
    @State private var bots: [UnifiedBotDescriptor] = []
    @State private var rejection: String?


    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            self.botRow
            self.titleRow
            self.promptRow
            self.triggerRow
            if self.draft.trigger == .schedule {
                self.scheduleRows
            } else {
                self.eventRow
            }
            if let rejection {
                Text(rejection)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                Button(AppLanguage.text("取消", en: "Cancel")) { self.onClose() }
                Button(self.editingID == nil
                    ? AppLanguage.text("创建", en: "Create")
                    : AppLanguage.text("保存", en: "Save")) { self.save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 440)
        .task {
            if let initialDraft { self.draft = initialDraft }
            self.loadBots()
        }
    }


    private var botRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("Bot", en: "Bot"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.botID) {
                ForEach(self.bots) { bot in
                    Text(bot.name).tag(bot.id)
                }
            }
            .labelsHidden()
            .frame(width: 220)
        }
    }


    private var titleRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("名称", en: "Title"))
                .font(.system(size: 13))
            Spacer()
            TextField("", text: self.$draft.title)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
        }
    }


    private var promptRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AppLanguage.text("任务", en: "Task"))
                .font(.system(size: 13))
            TextEditor(text: self.$draft.prompt)
                .font(.system(size: 13))
                .frame(height: 96)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        }
    }


    private var triggerRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("触发", en: "Trigger"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.trigger) {
                Text(AppLanguage.text("定时", en: "Schedule")).tag(BotAutomationTriggerKind.schedule)
                Text(AppLanguage.text("事件", en: "Event")).tag(BotAutomationTriggerKind.event)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 220)
        }
    }


    @ViewBuilder private var scheduleRows: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("频率", en: "Frequency"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.schedule) {
                Text(AppLanguage.text("每小时", en: "Hourly")).tag(BotAutomationScheduleKind.hourly)
                Text(AppLanguage.text("每天", en: "Daily")).tag(BotAutomationScheduleKind.daily)
                Text(AppLanguage.text("工作日", en: "Weekdays")).tag(BotAutomationScheduleKind.weekdays)
                Text(AppLanguage.text("每周", en: "Weekly")).tag(BotAutomationScheduleKind.weekly)
                Text("cron").tag(BotAutomationScheduleKind.cron)
            }
            .labelsHidden()
            .frame(width: 220)
        }

        if self.draft.schedule == .cron {
            HStack(spacing: 10) {
                Text("cron")
                    .font(.system(size: 13))
                Spacer()
                TextField("0 9 * * *", text: self.$draft.cron)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 220)
            }
        } else {
            HStack(spacing: 10) {
                Text(AppLanguage.text("时间", en: "Time"))
                    .font(.system(size: 13))
                Spacer()
                Stepper(value: self.$draft.hour, in: 0...23) {
                    Text("\(self.draft.hour)")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .frame(width: 24, alignment: .trailing)
                }
                Stepper(value: self.$draft.minute, in: 0...59) {
                    Text("\(self.draft.minute)")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .frame(width: 24, alignment: .trailing)
                }
            }
        }

        if self.draft.schedule == .weekly {
            HStack(spacing: 10) {
                Text(AppLanguage.text("星期", en: "Weekday"))
                    .font(.system(size: 13))
                Spacer()
                Picker("", selection: self.$draft.weekday) {
                    ForEach(1...7, id: \.self) { day in
                        Text(Self.weekdayName(day)).tag(day)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }
        }
    }


    private var eventRow: some View {
        HStack(spacing: 10) {
            Text(AppLanguage.text("事件", en: "Event"))
                .font(.system(size: 13))
            Spacer()
            Picker("", selection: self.$draft.event) {
                Text(AppLanguage.text("文档保存时", en: "On document save")).tag(ProactiveSignalKind.documentSaved)
                Text(AppLanguage.text("行情刷新时", en: "On quote refresh")).tag(ProactiveSignalKind.marketRefreshed)
                Text(AppLanguage.text("回合结束时", en: "On turn settle")).tag(ProactiveSignalKind.harnessSettled)
            }
            .labelsHidden()
            .frame(width: 220)
        }
    }


    private static func weekdayName(_ day: Int) -> String {
        let names = [
            AppLanguage.text("周日", en: "Sun"), AppLanguage.text("周一", en: "Mon"),
            AppLanguage.text("周二", en: "Tue"), AppLanguage.text("周三", en: "Wed"),
            AppLanguage.text("周四", en: "Thu"), AppLanguage.text("周五", en: "Fri"),
            AppLanguage.text("周六", en: "Sat"),
        ]
        return names[min(max(day, 1), 7) - 1]
    }


    private func loadBots() {
        let available = AIBotStore.shared.allUnifiedBots(includeDisabled: false)
        self.bots = available
        if self.draft.botID.isEmpty {
            self.draft.botID = available.first(where: { $0.id == AIBotID.butler.rawValue })?.id
                ?? available.first?.id
                ?? ""
        }
    }


    private func save() {
        if self.draft.trigger == .schedule,
           self.draft.schedule == .cron,
           BotAutomationCronSpec.parse(self.draft.cron) == nil
        {
            self.rejection = AppLanguage.text("cron 只支持「分 时 * * *」", en: "cron only supports \"minute hour * * *\"")
            return
        }
        let saved = self.editingID.map { BotAutomationService.shared.update(id: $0, draft: self.draft) }
            ?? BotAutomationService.shared.create(draft: self.draft)
        guard saved != nil else {
            self.rejection = AppLanguage.text("Bot、名称与任务都不能为空", en: "Bot, title, and task are all required")
            return
        }
        self.onClose()
    }
}


// MARK: - Automations Window

/// Lists every automation with the three things the owner needs: pause / resume, edit, delete.
private struct AutomationsView: View {

    let onClose: () -> Void
    let onEdit: (BotAutomationRecord) -> Void

    @State private var automations: [BotAutomationRecord] = []


    var body: some View {
        VStack(spacing: 0) {
            if self.automations.isEmpty {
                Text(AppLanguage.text("暂无自动化", en: "No automations yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(self.automations) { record in
                    AutomationRowView(
                        record: record,
                        onTogglePause: { self.togglePause(record) },
                        onEdit: { self.onEdit(record) },
                        onDelete: { self.delete(record) }
                    )
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Spacer()
                Button(AppLanguage.text("关闭", en: "Close")) { self.onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 540, minHeight: 360)
        .task { self.reload() }
    }


    private func reload() {
        BotAutomationService.shared.reload()
        self.automations = BotAutomationService.shared.automations
    }


    private func togglePause(_ record: BotAutomationRecord) {
        _ = BotAutomationService.shared.setPaused(!record.isPaused, id: record.id)
        self.reload()
    }


    private func delete(_ record: BotAutomationRecord) {
        _ = BotAutomationService.shared.delete(id: record.id)
        self.reload()
    }
}


/// One automation: what it is, when it runs, how often it ran, and the three actions.
private struct AutomationRowView: View {

    let record: BotAutomationRecord
    let onTogglePause: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void


    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(self.record.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Text(BotAutomationPlanner.triggerLabel(for: self.record))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text(self.summary)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(self.record.isPaused
                    ? AppLanguage.text("恢复", en: "Resume")
                    : AppLanguage.text("暂停", en: "Pause")) { self.onTogglePause() }
                    .buttonStyle(.borderless)
                Button(AppLanguage.text("编辑", en: "Edit")) { self.onEdit() }
                    .buttonStyle(.borderless)
                Button(AppLanguage.text("删除", en: "Delete")) { self.onDelete() }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }


    private var summary: String {
        let botName = AIBotStore.shared.unifiedBot(id: self.record.botID)?.name ?? self.record.botID
        let runs = AppLanguage.text("已运行 \(self.record.runCount) 次", en: "ran \(self.record.runCount) times")
        let state = self.record.isPaused
            ? AppLanguage.text("已暂停", en: "paused")
            : AppLanguage.text("启用中", en: "active")
        return "\(botName) · \(runs) · \(state)"
    }
}


// MARK: - Policy Calibration Window

/// Pure assembly of the four calibration rows from observed samples and the knobs as currently persisted.
nonisolated enum PolicyCalibrationReport {

    struct Row: Equatable, Sendable, Identifiable {

        /// The `ConfigKey` this row writes.
        var id: String
        var title: String
        var currentText: String
        var sampleText: String
        var recommendedText: String
        /// `nil` when the sample is too thin to recommend anything.
        var recommendedRaw: String?
        var defaultRaw: String
        var note: String?
    }


    static func rows(
        meetingRounds: [[String]],
        memoryWrites: [Date],
        automationGaps: [TimeInterval],
        delegationAttempts: [(attempt: Int, completed: Bool)],
        current: [String: String]
    ) -> [Row] {
        let keys = CotLocalDatabase.ConfigKey.self
        let dedup = MeetingReplyDeduplication.calibration(rounds: meetingRounds)
        let quiet = BotMemoryTidyPlanner.calibrateQuietInterval(writeTimestamps: memoryWrites)
        let cooldown = BotAutomationPlanner.calibrateEventCooldown(gaps: automationGaps)
        let attempts = DelegatedTaskStateMachine.calibrateMaxAttempts(attempts: delegationAttempts)

        let attemptsCap = PolicyKnob.int(
            raw: current[keys.delegationMaxAttempts],
            fallback: DelegatedTaskStateMachine.maxAttempts,
            range: DelegatedTaskStateMachine.maxAttemptsRange
        )

        return [
            Row(
                id: keys.meetingDedupSimilarity,
                title: AppLanguage.text("群聊复读去重阈值", en: "Group-chat repeat threshold"),
                currentText: Self.percent(PolicyKnob.double(
                    raw: current[keys.meetingDedupSimilarity],
                    fallback: MeetingReplyDeduplication.similarityThreshold,
                    range: 0.3...0.95
                )),
                sampleText: AppLanguage.text(
                    "\(dedup.roundCount) 轮 / \(dedup.replyCount) 条回复",
                    en: "\(dedup.roundCount) rounds / \(dedup.replyCount) replies"
                ),
                recommendedText: dedup.recommendedThreshold.map(Self.percent)
                    ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: dedup.recommendedThreshold.map { PolicyKnob.text($0) },
                defaultRaw: PolicyKnob.text(MeetingReplyDeduplication.similarityThreshold),
                note: dedup.borderline.isEmpty ? nil : AppLanguage.text(
                    "当前阈值下会丢掉 \(Self.percent(dedup.droppedShare)) 的回复；另有 \(dedup.borderline.count) 对相似度贴近阈值。",
                    en: "\(Self.percent(dedup.droppedShare)) of replies would drop today; \(dedup.borderline.count) pairs sit near the threshold."
                )
            ),
            Row(
                id: keys.memoryTidyUpQuietInterval,
                title: AppLanguage.text("夜间整理静默期", en: "Nightly tidy-up quiet window"),
                currentText: Self.minutes(PolicyKnob.double(
                    raw: current[keys.memoryTidyUpQuietInterval],
                    fallback: BotMemoryTidyPlanner.quietInterval,
                    range: BotMemoryTidyPlanner.quietIntervalRange
                )),
                sampleText: AppLanguage.text("\(memoryWrites.count) 次记忆写入", en: "\(memoryWrites.count) memory writes"),
                recommendedText: quiet.map(Self.minutes) ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: quiet.map { PolicyKnob.text($0) },
                defaultRaw: PolicyKnob.text(BotMemoryTidyPlanner.quietInterval),
                note: nil
            ),
            Row(
                id: keys.botAutomationEventInterval,
                title: AppLanguage.text("事件触发冷却", en: "Event trigger cooldown"),
                currentText: Self.minutes(PolicyKnob.double(
                    raw: current[keys.botAutomationEventInterval],
                    fallback: BotAutomationPlanner.eventMinInterval,
                    range: BotAutomationPlanner.eventIntervalRange
                )),
                sampleText: AppLanguage.text("\(automationGaps.count) 个运行间隔", en: "\(automationGaps.count) run gaps"),
                recommendedText: cooldown.map(Self.minutes) ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: cooldown.map { PolicyKnob.text($0) },
                defaultRaw: PolicyKnob.text(BotAutomationPlanner.eventMinInterval),
                note: nil
            ),
            Row(
                id: keys.delegationMaxAttempts,
                title: AppLanguage.text("委派尝试上限", en: "Delegation attempt cap"),
                currentText: "\(attemptsCap)",
                sampleText: AppLanguage.text("\(delegationAttempts.count) 个已结束的委派", en: "\(delegationAttempts.count) finished tasks"),
                recommendedText: attempts.map { "\($0)" } ?? AppLanguage.text("样本不足", en: "Not enough data"),
                recommendedRaw: attempts.map { PolicyKnob.text(Double($0)) },
                defaultRaw: PolicyKnob.text(Double(DelegatedTaskStateMachine.maxAttempts)),
                note: nil
            ),
        ]
    }


    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }


    private static func minutes(_ seconds: TimeInterval) -> String {
        seconds < 120
            ? AppLanguage.text("\(Int(seconds)) 秒", en: "\(Int(seconds)) s")
            : AppLanguage.text("\(Int((seconds / 60).rounded())) 分钟", en: "\(Int((seconds / 60).rounded())) min")
    }
}


/// Shows what the stored history says about the four shipped policy knobs, and applies a recommendation on request.
private struct PolicyCalibrationView: View {

    let onClose: () -> Void

    @State private var rows: [PolicyCalibrationReport.Row] = []


    var body: some View {
        VStack(spacing: 0) {
            List(self.rows) { row in
                PolicyCalibrationRowView(
                    row: row,
                    onApply: { self.apply(row) },
                    onReset: { self.reset(row) }
                )
            }
            .listStyle(.inset)

            Divider()

            HStack {
                Spacer()
                Button(AppLanguage.text("关闭", en: "Close")) { self.onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 540, minHeight: 360)
        .task { self.reload() }
    }


    private func reload() {
        let database = CotLocalDatabase.shared
        let messages = database.fetchMeetingRoomSessions().flatMap { session in
            database.fetchMeetingRoomMessagePayloads(sessionID: session.id).compactMap { json in
                try? JSONDecoder().decode(MeetingRoomMessage.self, from: Data(json.utf8))
            }
        }
        let taskRows = database.fetchRecentAutonomousTasks(limit: 500)
        var current: [String: String] = [:]
        for key in [
            CotLocalDatabase.ConfigKey.meetingDedupSimilarity,
            CotLocalDatabase.ConfigKey.memoryTidyUpQuietInterval,
            CotLocalDatabase.ConfigKey.botAutomationEventInterval,
            CotLocalDatabase.ConfigKey.delegationMaxAttempts,
        ] {
            current[key] = database.string(forKey: key)
        }
        self.rows = PolicyCalibrationReport.rows(
            meetingRounds: MeetingReplyDeduplication.rounds(from: messages),
            memoryWrites: database.botMemoryHistoryTimestamps(),
            automationGaps: PolicyCalibrationSamples.automationGaps(from: taskRows),
            delegationAttempts: PolicyCalibrationSamples.delegationAttempts(from: taskRows),
            current: current
        )
    }


    private func apply(_ row: PolicyCalibrationReport.Row) {
        guard let raw = row.recommendedRaw else { return }
        CotLocalDatabase.shared.set(raw, forKey: row.id)
        self.reload()
    }


    private func reset(_ row: PolicyCalibrationReport.Row) {
        CotLocalDatabase.shared.set(row.defaultRaw, forKey: row.id)
        self.reload()
    }
}


/// One knob: what it is now, what the history recommends, and the two actions.
private struct PolicyCalibrationRowView: View {

    let row: PolicyCalibrationReport.Row
    let onApply: () -> Void
    let onReset: () -> Void


    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(self.row.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Text(self.row.currentText)
                    .font(.system(size: 13))
                    .monospacedDigit()
                Text("→")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text(self.row.recommendedText)
                    .font(.system(size: 13))
                    .monospacedDigit()
            }

            HStack(spacing: 10) {
                Text(self.row.sampleText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if self.row.recommendedRaw != nil {
                    Button(AppLanguage.text("采用", en: "Apply")) { self.onApply() }
                        .buttonStyle(.borderless)
                }
                Button(AppLanguage.text("恢复默认", en: "Reset")) { self.onReset() }
                    .buttonStyle(.borderless)
            }

            if let note = self.row.note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}


// MARK: - Delegated Tasks Window

/// What one delegated row can still do, decided from the row alone plus whether its worktree survives.
nonisolated enum DelegatedTaskActions {

    struct Availability: Equatable, Sendable {

        var canLand: Bool
        var canClean: Bool
        var canRetry: Bool
        var canReveal: Bool
    }


    static func availability(
        phase: DelegatedTaskPhase,
        attempt: Int,
        workspacePath: String,
        worktreeExists: Bool,
        maxAttempts: Int = DelegatedTaskStateMachine.maxAttempts
    ) -> Availability {
        let hasWorkspace = !workspacePath.isEmpty
        let terminal = phase == .completed || phase == .failed
        return Availability(
            canLand: terminal && worktreeExists,
            canClean: worktreeExists,
            canRetry: phase == .failed && attempt < maxAttempts,
            canReveal: hasWorkspace
        )
    }
}


/// Lists the Chief Butler's delegated tasks and gives their isolated worktrees a landing and a cleanup.
private struct DelegatedTasksView: View {

    let onClose: () -> Void

    @State private var rows: [DelegatedTaskRecord] = []
    @State private var notes: [String: String] = [:]


    var body: some View {
        VStack(spacing: 0) {
            if self.rows.isEmpty {
                Text(AppLanguage.text("暂无委派任务", en: "No delegated tasks yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(self.rows) { row in
                    DelegatedTaskRowView(
                        row: row,
                        note: self.notes[row.id],
                        onLand: { self.land(row) },
                        onClean: { self.clean(row) },
                        onRetry: { self.retry(row) },
                        onReveal: { self.reveal(row) }
                    )
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Spacer()
                Button(AppLanguage.text("关闭", en: "Close")) { self.onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 560, minHeight: 380)
        .task { self.reload() }
    }


    private func reload() {
        self.rows = CotLocalDatabase.shared.fetchRecentAutonomousTasks(limit: 100)
            .compactMap(DelegatedTaskStateMachine.record(from:))
    }


    private func handle(for row: DelegatedTaskRecord) -> DelegatedWorktreeHandle? {
        DelegatedWorktree.handle(taskID: row.id, attempt: row.attempt, workspacePath: row.workspacePath)
    }


    private func land(_ row: DelegatedTaskRecord) {
        guard let handle = self.handle(for: row) else {
            self.notes[row.id] = AppLanguage.text("这个回合的 worktree 已经不在了", en: "This attempt's worktree is gone")
            return
        }
        if let reason = DelegatedWorktree.land(handle) {
            self.notes[row.id] = reason
        } else {
            self.notes[row.id] = AppLanguage.text("改动已落地到工作区", en: "Changes landed in the workspace")
        }
    }


    private func clean(_ row: DelegatedTaskRecord) {
        guard let handle = self.handle(for: row) else { return }
        self.notes[row.id] = DelegatedWorktree.cleanup(handle)
            ? AppLanguage.text("已清理 worktree 与分支", en: "Worktree and branch removed")
            : AppLanguage.text("清理失败", en: "Cleanup failed")
    }


    private func retry(_ row: DelegatedTaskRecord) {
        let id = row.id
        Task { @MainActor in
            _ = await CotAutonomousAgentEngine.shared.retryDelegatedTask(id: id)
            self.reload()
        }
    }


    private func reveal(_ row: DelegatedTaskRecord) {
        guard !row.workspacePath.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: row.workspacePath)])
    }
}


/// One delegated task: what it is, what its worktree can still do, and the actions.
private struct DelegatedTaskRowView: View {

    let row: DelegatedTaskRecord
    let note: String?
    let onLand: () -> Void
    let onClean: () -> Void
    let onRetry: () -> Void
    let onReveal: () -> Void

    @State private var worktreeExists: Bool = false


    var body: some View {
        let availability = DelegatedTaskActions.availability(
            phase: self.row.phase,
            attempt: self.row.attempt,
            workspacePath: self.row.workspacePath,
            worktreeExists: self.worktreeExists
        )
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(self.row.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Text(DelegatedTaskStateMachine.rowDetail(for: self.row))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                Text(AppLanguage.text(
                    "第 \(self.row.attempt) 次尝试",
                    en: "Attempt \(self.row.attempt)"
                ))
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Button(AppLanguage.text("落地改动", en: "Land changes")) { self.onLand() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canLand)
                Button(AppLanguage.text("清理 worktree", en: "Clean worktree")) { self.onClean() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canClean)
                Button(AppLanguage.text("重试", en: "Retry")) { self.onRetry() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canRetry)
                Button(AppLanguage.text("打开工作区", en: "Reveal workspace")) { self.onReveal() }
                    .buttonStyle(.borderless)
                    .disabled(!availability.canReveal)
            }

            if let note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .task {
            self.worktreeExists = DelegatedWorktree.handle(
                taskID: self.row.id,
                attempt: self.row.attempt,
                workspacePath: self.row.workspacePath
            ) != nil
        }
    }
}
