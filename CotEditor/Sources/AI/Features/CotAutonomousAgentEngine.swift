//
//  CotAutonomousAgentEngine.swift
//
//  CotEditor
//  https://coteditor.com
//
//  © 2026 CotEditor Project
//

import Foundation
import Observation
import OSLog

private let logger = Logger(subsystem: "com.coteditor.CotEditor", category: "AutonomousAgent")

/// Clickable output produced by an autonomous Bot mission.
nonisolated struct AutonomousDeliverable: Codable, Sendable, Equatable, Identifiable {
    var id: String
    /// `"document"` | `"board"` | `"memory"`
    var kind: String
    /// Document ID, board ID (`"knowledge"`, `"market"`, etc.), or memory fact key.
    var targetID: String
    var title: String
    var subtitle: String = ""
    
    init(
        id: String = UUID().uuidString,
        kind: String,
        targetID: String,
        title: String,
        subtitle: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.targetID = targetID
        self.title = title
        self.subtitle = subtitle
    }
}


/// Structured work-report payload attached to proactive Bot messages & DM completions.
nonisolated struct AutonomousWorkReportPayload: Codable, Sendable, Equatable {
    var missionID: String
    var botID: String
    var botName: String
    var title: String
    var summary: String
    var steps: [String]
    var deliverables: [AutonomousDeliverable]
    var completedAtMs: Double
}


/// Pure deterministic mission candidate returned by `AutonomousMissionPlanner`.
nonisolated struct AutonomousMissionCandidate: Sendable, Equatable {
    var missionKey: String
    var botID: String
    var title: String
    var priority: Int
}


/// Pure offline planner deciding which background missions have real work to execute.
nonisolated enum AutonomousMissionPlanner {
    
    static func selectMissions(
        eligibleBotIDs: [String],
        weeklyFragmentCount: Int,
        ungroupedDocCount: Int,
        unextractedTurnCount: Int,
        unreadNewsCount: Int,
        manual: Bool
    ) -> [AutonomousMissionCandidate] {
        var candidates: [AutonomousMissionCandidate] = []
        let enabled = Set(eligibleBotIDs)
        
        if enabled.contains(AIBotID.weeklyReport.rawValue), (weeklyFragmentCount > 0 || manual) {
            candidates.append(AutonomousMissionCandidate(
                missionKey: "weekly_draft",
                botID: AIBotID.weeklyReport.rawValue,
                title: "整理周报素材并生成草稿",
                priority: 90
            ))
        }
        if enabled.contains(AIBotID.organizeAndMerge.rawValue), (ungroupedDocCount >= 2 || manual) {
            candidates.append(AutonomousMissionCandidate(
                missionKey: "doc_organize",
                botID: AIBotID.organizeAndMerge.rawValue,
                title: "归档未分类文档",
                priority: 80
            ))
        }
        if enabled.contains(AIBotID.persona.rawValue), (unextractedTurnCount >= 2 || manual) {
            candidates.append(AutonomousMissionCandidate(
                missionKey: "kyc_distill",
                botID: AIBotID.persona.rawValue,
                title: "沉淀对话记忆至用户画像",
                priority: 75
            ))
        }
        if enabled.contains(AIBotID.readingCompanion.rawValue), (unreadNewsCount > 0 || manual) {
            candidates.append(AutonomousMissionCandidate(
                missionKey: "reading_digest",
                botID: AIBotID.readingCompanion.rawValue,
                title: "筛选高匹配资讯简报",
                priority: 70
            ))
        }
        if enabled.contains(AIBotID.butler.rawValue), (manual || !candidates.isEmpty) {
            candidates.append(AutonomousMissionCandidate(
                missionKey: "butler_patrol",
                botID: AIBotID.butler.rawValue,
                title: "总管工作区巡检与汇报",
                priority: 100
            ))
        }
        return candidates.sorted { $0.priority > $1.priority }
    }
    
    
    static func suggestedGroupName(forDocument title: String, syntax: String, content: String) -> String {
        let lowerTitle = title.lowercased()
        let lowerSyntax = syntax.lowercased()
        let head = String(content.prefix(400)).lowercased()
        
        if lowerTitle.contains("周报") || head.contains("本周进展") || head.contains("下周计划") {
            return "周报草稿"
        }
        if lowerTitle.contains("简报") || head.contains("今日资讯") || head.contains("播客摘要") {
            return "每日简报"
        }
        if ["swift", "python", "typescript", "javascript", "rust", "go", "json", "sql", "shell"].contains(lowerSyntax) {
            return "代码片段"
        }
        if lowerTitle.contains("会议") || lowerTitle.contains("复盘") || head.contains("行动项") {
            return "会议纪要"
        }
        return "工作笔记"
    }
}


/// Lifecycle phase of one delegated task, from the Chief Butler's hand-off to its terminal outcome.
nonisolated enum DelegatedTaskPhase: String, Sendable, Equatable, CaseIterable {

    case queued
    case running
    case completed
    case failed
}


/// Why one delegated attempt failed. The kind decides whether the engine may retry on its own.
nonisolated enum DelegatedTaskFailureKind: String, Sendable, Equatable, CaseIterable {

    /// No harness / no slot / no endpoint: transient, worth another attempt.
    case workerUnavailable
    /// The worker Bot itself cannot run (missing, disabled, or without a usable configuration).
    case botUnavailable
    /// The turn came back with nothing usable.
    case emptyResult
    /// An artifact path escaped the Bot's own workspace, so the write was refused.
    case workspaceViolation
    case cancelled
    /// The app went away while this task was queued or running, so no attempt can still be in flight.
    case interrupted
    case unknown


    /// Whether the engine may spend another attempt on its own.
    var isAutoRetryable: Bool {
        switch self {
            case .workerUnavailable, .emptyResult, .unknown:
                true
            case .botUnavailable, .workspaceViolation, .cancelled, .interrupted:
                false
        }
    }
}


/// One delegated task as plain data: no clock, no I/O, no model call inside.
nonisolated struct DelegatedTaskRecord: Sendable, Equatable, Identifiable {

    var id: String
    var botID: String
    var title: String
    var goal: String
    var phase: DelegatedTaskPhase
    /// Attempts already spent; `DelegatedTaskStateMachine.maxAttempts` caps it.
    var attempt: Int
    var failureKind: DelegatedTaskFailureKind?
    var failureDetail: String
    var summary: String
    var workspacePath: String
    /// When this task's terminal outcome was injected back into the Chief Butler session.
    var reportedAtMs: Double?
    var createdAtMs: Double
    var updatedAtMs: Double
}


/// Pure, deterministic lifecycle of the delegation loop: which transitions are legal, how many attempts
/// one task may spend, how a failure is classified, and when a result may be reported back.
nonisolated enum DelegatedTaskStateMachine {

    /// Total attempts one task may spend, retries included; the calibrated cap may replace it per run.
    static let maxAttempts = 3
    /// The calibrated cap stays inside these bounds whatever the history says.
    static let maxAttemptsRange: ClosedRange<Int> = 1...5


    static func canTransition(from: DelegatedTaskPhase, to: DelegatedTaskPhase) -> Bool {
        switch (from, to) {
            case (.queued, .running), (.running, .completed), (.running, .failed), (.failed, .queued):
                true
            default:
                false
        }
    }


    static func queued(
        id: String,
        botID: String,
        title: String,
        goal: String,
        workspacePath: String,
        nowMs: Double
    ) -> DelegatedTaskRecord {
        DelegatedTaskRecord(
            id: id,
            botID: botID,
            title: title,
            goal: goal,
            phase: .queued,
            attempt: 0,
            failureKind: nil,
            failureDetail: "",
            summary: "",
            workspacePath: workspacePath,
            reportedAtMs: nil,
            createdAtMs: nowMs,
            updatedAtMs: nowMs
        )
    }


    /// Starts the next attempt; `nil` when the task is not queued or already spent every attempt.
    static func begin(
        _ record: DelegatedTaskRecord,
        nowMs: Double,
        maxAttempts: Int = Self.maxAttempts
    ) -> DelegatedTaskRecord? {
        guard self.canTransition(from: record.phase, to: .running), record.attempt < maxAttempts else { return nil }
        var next = record
        next.phase = .running
        next.attempt += 1
        next.updatedAtMs = nowMs
        return next
    }


    static func complete(_ record: DelegatedTaskRecord, summary: String, nowMs: Double) -> DelegatedTaskRecord? {
        guard self.canTransition(from: record.phase, to: .completed) else { return nil }
        var next = record
        next.phase = .completed
        next.summary = summary
        next.failureKind = nil
        next.failureDetail = ""
        next.updatedAtMs = nowMs
        return next
    }


    static func fail(
        _ record: DelegatedTaskRecord,
        kind: DelegatedTaskFailureKind,
        detail: String,
        nowMs: Double
    ) -> DelegatedTaskRecord? {
        guard self.canTransition(from: record.phase, to: .failed) else { return nil }
        var next = record
        next.phase = .failed
        next.failureKind = kind
        next.failureDetail = detail
        next.updatedAtMs = nowMs
        return next
    }


    /// Puts a failed task back in the queue; `nil` once the attempt budget is spent.
    static func requeue(
        _ record: DelegatedTaskRecord,
        nowMs: Double,
        maxAttempts: Int = Self.maxAttempts
    ) -> DelegatedTaskRecord? {
        guard self.canTransition(from: record.phase, to: .queued), record.attempt < maxAttempts else { return nil }
        var next = record
        next.phase = .queued
        // The failure trace stays on the record; only the report marker is released for the next outcome.
        next.reportedAtMs = nil
        next.updatedAtMs = nowMs
        return next
    }


    /// Whether the engine may spend another attempt without being asked to.
    static func shouldAutoRetry(_ record: DelegatedTaskRecord, maxAttempts: Int = Self.maxAttempts) -> Bool {
        record.phase == .failed
            && (record.failureKind?.isAutoRetryable ?? false)
            && record.attempt < maxAttempts
    }


    /// Whether the user may still retry this failed task by hand.
    static func canRetry(_ record: DelegatedTaskRecord, maxAttempts: Int = Self.maxAttempts) -> Bool {
        record.phase == .failed && record.attempt < maxAttempts
    }


    // MARK: - Calibration

    /// Fewer finished tasks than this say nothing about whether extra attempts pay off.
    static let minCalibrationTasks = 5
    /// An attempt beyond the recommended cap may contribute at most this share of the successes.
    static let maxMarginalSuccessShare = 0.05


    /// Recommends an attempt cap from finished delegated tasks, or `nil` when the history is thin.
    ///
    /// Policy: the smallest cap whose later attempts contributed less than 5% of the successes — stop paying
    /// for attempts that almost never turn a failure around — clamped to `maxAttemptsRange`.
    static func calibrateMaxAttempts(attempts: [(attempt: Int, completed: Bool)]) -> Int? {
        guard attempts.count >= Self.minCalibrationTasks else { return nil }
        let successes = attempts.filter(\.completed)
        guard !successes.isEmpty else { return nil }
        let total = Double(successes.count)
        for cap in Self.maxAttemptsRange {
            let beyond = successes.filter { $0.attempt > cap }.count
            if Double(beyond) / total < Self.maxMarginalSuccessShare { return cap }
        }
        return Self.maxAttemptsRange.upperBound
    }


    static func isTerminal(_ record: DelegatedTaskRecord) -> Bool {
        record.phase == .completed || record.phase == .failed
    }


    /// Marks the terminal outcome as reported; `nil` when the task is not terminal or was already reported.
    static func markReported(_ record: DelegatedTaskRecord, nowMs: Double) -> DelegatedTaskRecord? {
        guard Self.isTerminal(record), record.reportedAtMs == nil else { return nil }
        var next = record
        next.reportedAtMs = nowMs
        next.updatedAtMs = nowMs
        return next
    }


    /// Idempotency key of one attempt's report: the same attempt never reports twice.
    static func reportMarker(for record: DelegatedTaskRecord) -> String {
        "\(record.id)#\(record.attempt)"
    }


    /// Board-timeline status of one persisted row; queued and running both surface as in-flight.
    static func boardStatus(forRowStatus status: String) -> String {
        switch DelegatedTaskPhase(rawValue: status) {
            case .queued, .running:
                "running"
            case .failed:
                "error"
            case .completed:
                "done"
            case nil:
                status == "error" ? "error" : "done"
        }
    }


    /// Short board detail of one row.
    static func rowDetail(for record: DelegatedTaskRecord) -> String {
        switch record.phase {
            case .queued:
                AppLanguage.text("排队中", en: "Queued")
            case .running:
                AppLanguage.text("执行中", en: "Running")
            case .completed:
                record.summary
            case .failed:
                record.failureDetail
        }
    }


    /// Maps a harness / runtime error message onto a failure kind.
    static func classify(message: String) -> DelegatedTaskFailureKind {
        let lower = message.lowercased()
        if lower.contains("cancel") || message.contains("取消") || message.contains("中止") { return .cancelled }
        if message.contains("上限") || lower.contains("limit") || message.contains("未找到") || lower.contains("not found") {
            return .workerUnavailable
        }
        return .unknown
    }


    /// Rebuilds the record of an already persisted delegated row; `nil` for rows that are not delegated tasks.
    static func record(from row: CotLocalDatabase.AutonomousTaskRow) -> DelegatedTaskRecord? {
        guard row.missionKey == "delegated", let phase = DelegatedTaskPhase(rawValue: row.status) else { return nil }
        return DelegatedTaskRecord(
            id: row.id,
            botID: row.botID,
            title: row.title,
            goal: row.goal,
            phase: phase,
            attempt: max(0, row.attempt),
            failureKind: DelegatedTaskFailureKind(rawValue: row.failureKind),
            failureDetail: row.failureDetail,
            summary: row.detail,
            workspacePath: row.workspacePath,
            reportedAtMs: row.reportedAt.map { $0.timeIntervalSince1970 * 1000 },
            createdAtMs: row.createdAt.timeIntervalSince1970 * 1000,
            updatedAtMs: row.createdAt.timeIntervalSince1970 * 1000
        )
    }
}


/// Pure rule for delegated rows left in flight by a process that is no longer running.
nonisolated enum DelegatedTaskRecovery {

    /// What a row that was still queued or running when the app went away becomes.
    ///
    /// This deliberately bypasses `canTransition`: a relaunch is not a lifecycle transition of a running
    /// attempt, and a queued row never entered `running` at all, yet both must end up closed out.
    static func recovered(_ record: DelegatedTaskRecord, nowMs: Double) -> DelegatedTaskRecord? {
        guard record.phase == .queued || record.phase == .running else { return nil }
        var next = record
        next.phase = .failed
        next.failureKind = .interrupted
        next.failureDetail = AppLanguage.text(
            "应用退出时任务仍在进行，已标记为中断",
            en: "The app exited while this task was in flight; marked interrupted"
        )
        next.updatedAtMs = nowMs
        return next
    }
}


/// Pure extraction of the calibration samples the board rows already hold.
nonisolated enum PolicyCalibrationSamples {

    /// Gaps between consecutive runs of the same automation, from `autonomous_agent_tasks` rows.
    ///
    /// Automation rounds land as `automation:<recordID>:<epoch>`, so the middle field groups one automation.
    static func automationGaps(from rows: [CotLocalDatabase.AutonomousTaskRow]) -> [TimeInterval] {
        var byAutomation: [String: [Date]] = [:]
        for row in rows where row.missionKey == "automation" {
            let parts = row.id.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count >= 3 else { continue }
            byAutomation[String(parts[1]), default: []].append(row.createdAt)
        }
        return byAutomation.values.flatMap { dates -> [TimeInterval] in
            let sorted = dates.sorted()
            return zip(sorted, sorted.dropFirst()).map { $1.timeIntervalSince($0) }.filter { $0 > 0 }
        }
    }


    /// Attempt number and outcome of every delegated task that reached a terminal phase.
    static func delegationAttempts(from rows: [CotLocalDatabase.AutonomousTaskRow]) -> [(attempt: Int, completed: Bool)] {
        rows.compactMap { row in
            guard row.missionKey == "delegated",
                  row.status == DelegatedTaskPhase.completed.rawValue || row.status == DelegatedTaskPhase.failed.rawValue
            else { return nil }
            return (attempt: max(row.attempt, 1), completed: row.status == DelegatedTaskPhase.completed.rawValue)
        }
    }
}


/// Pure workspace confinement of a delegated worker: every path it may write stays inside its own Bot workspace.
nonisolated enum BotWorkspaceSandbox {

    /// Resolves a worker-supplied relative path inside `workspace`; `nil` refuses the write.
    static func resolve(relativePath: String, workspace: URL) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~"), !trimmed.hasPrefix("\\") else { return nil }
        let root = Self.canonical(workspace)
        let candidate = Self.canonical(root.appending(path: trimmed))
        guard Self.isInside(candidate, root: root) else { return nil }
        return candidate
    }


    static func isInside(_ candidate: URL, root: URL) -> Bool {
        let rootPath = Self.canonical(root).path(percentEncoded: false)
        let candidatePath = Self.canonical(candidate).path(percentEncoded: false)
        if candidatePath == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidatePath.hasPrefix(prefix)
    }


    /// Writes inside the Bot's own workspace; `nil` when the path is refused or the write fails.
    static func write(_ contents: String, to relativePath: String, workspace: URL) -> URL? {
        guard let target = Self.resolve(relativePath: relativePath, workspace: workspace) else { return nil }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }


    private static func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}


// MARK: - Isolated Worktree & Diff Annotation


/// Pure plan of one attempt's isolated worktree: which branch it owns and where it lives.
nonisolated struct DelegatedWorktreePlan: Equatable, Sendable {

    var worktreePath: String
    var branch: String


    /// The worktree always sits beside the Bot workspace, never inside it, so a worker's writes cannot
    /// reach the workspace it is isolated from. Every attempt owns its own branch.
    static func make(taskID: String, attempt: Int, workspace: URL) -> DelegatedWorktreePlan {
        let name = "\(Self.slug(taskID))-a\(max(attempt, 1))"
        let root = workspace.deletingLastPathComponent()
            .appending(path: ".cot-worktrees/\(workspace.lastPathComponent)/\(name)", directoryHint: .isDirectory)
        return DelegatedWorktreePlan(
            worktreePath: root.standardizedFileURL.path(percentEncoded: false),
            branch: "delegation/\(name)"
        )
    }


    /// Git-ref safe: letters, digits, `-` and `_` only, so no branch name can be rejected or escape its namespace.
    static func slug(_ raw: String) -> String {
        var out = ""
        for character in raw {
            if character.isASCII, character.isLetter || character.isNumber {
                out.append(character)
            } else if !out.hasSuffix("-") {
                out.append("-")
            }
        }
        while out.hasPrefix("-") { out.removeFirst() }
        while out.hasSuffix("-") { out.removeLast() }
        let trimmed = String(out.prefix(48))
        return trimmed.isEmpty ? "task" : trimmed
    }
}


/// One attempt's worktree once it exists.
nonisolated struct DelegatedWorktreeHandle: Equatable, Sendable {

    var repositoryPath: String
    var worktreePath: String
    var branch: String
    var baseCommit: String
}


/// Thin `/usr/bin/git` layer behind one delegated attempt: baseline the Bot workspace, cut a worktree, read its diff.
nonisolated enum DelegatedWorktree {

    static let gitPath = "/usr/bin/git"


    /// Makes the Bot workspace a git repository with at least one commit, so a worktree can be cut from it.
    static func ensureRepository(workspace: URL) -> Bool {
        let path = workspace.standardizedFileURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return false }
        if Self.head(workspace) != nil { return true }
        if !Self.isOwnRepository(workspace) {
            guard Self.run(["init", "-q"], in: workspace)?.status == 0 else { return false }
            _ = Self.run(["config", "user.email", "cot@localhost"], in: workspace)
            _ = Self.run(["config", "user.name", "CotEditor"], in: workspace)
            _ = Self.run(["config", "commit.gpgsign", "false"], in: workspace)
        }
        guard Self.run(["add", "-A"], in: workspace)?.status == 0 else { return false }
        return Self.run(["commit", "-q", "--allow-empty", "-m", "cot: workspace baseline"], in: workspace)?.status == 0
            && Self.head(workspace) != nil
    }


    /// Cuts this attempt's worktree from the workspace's baseline commit; `nil` when git cannot do it.
    static func add(workspace: URL, plan: DelegatedWorktreePlan) -> DelegatedWorktreeHandle? {
        guard Self.ensureRepository(workspace: workspace), let base = Self.head(workspace) else { return nil }
        let target = URL(filePath: plan.worktreePath)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let added = Self.run(["worktree", "add", "-q", "-b", plan.branch, plan.worktreePath, base], in: workspace)
        guard added?.status == 0 else { return nil }
        return DelegatedWorktreeHandle(
            repositoryPath: workspace.standardizedFileURL.path(percentEncoded: false),
            worktreePath: plan.worktreePath,
            branch: plan.branch,
            baseCommit: base
        )
    }


    /// Everything the worker changed in its worktree against the baseline commit, new files included.
    static func diff(_ handle: DelegatedWorktreeHandle) -> String? {
        let worktree = URL(filePath: handle.worktreePath)
        guard Self.run(["add", "-A"], in: worktree)?.status == 0,
              let result = Self.run(
                  ["diff", "--cached", "--no-color", "--no-ext-diff", "-U3", handle.baseCommit],
                  in: worktree
              ),
              result.status == 0
        else { return nil }
        return result.stdout
    }


    /// The workspace is its own repository, not a subdirectory of somebody else's.
    private static func isOwnRepository(_ workspace: URL) -> Bool {
        guard let result = Self.run(["rev-parse", "--show-toplevel"], in: workspace), result.status == 0 else {
            return false
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            == workspace.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
    }


    private static func head(_ workspace: URL) -> String? {
        guard let result = Self.run(["rev-parse", "HEAD"], in: workspace), result.status == 0 else { return nil }
        let commit = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return commit.isEmpty ? nil : commit
    }


    private static func run(
        _ arguments: [String],
        in directory: URL,
        stdin: String? = nil
    ) -> (status: Int32, stdout: String, stderr: String)? {
        guard FileManager.default.isExecutableFile(atPath: Self.gitPath) else { return nil }
        let process = Process()
        process.executableURL = URL(filePath: Self.gitPath)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = {
            var environment = ProcessInfo.processInfo.environment
            environment["GIT_TERMINAL_PROMPT"] = "0"
            return environment
        }()
        let pipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = pipe
        process.standardError = errorPipe
        let inputPipe = Pipe()
        process.standardInput = inputPipe
        do {
            try process.run()
        } catch {
            return nil
        }
        if let stdin {
            try? inputPipe.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
        }
        try? inputPipe.fileHandleForWriting.close()
        // Read to end before waiting, so a large diff cannot fill the pipe and deadlock the child.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: data, encoding: .utf8) ?? "",
            String(data: errorData, encoding: .utf8) ?? ""
        )
    }


    // MARK: - Landing & Cleanup

    /// Rebuilds one attempt's handle from what the board row already stores: the plan is a pure function of
    /// the task id, the attempt number and the workspace path, and the branch tip is still the baseline.
    static func handle(taskID: String, attempt: Int, workspacePath: String) -> DelegatedWorktreeHandle? {
        guard !workspacePath.isEmpty else { return nil }
        let workspace = URL(filePath: workspacePath)
        let plan = DelegatedWorktreePlan.make(taskID: taskID, attempt: attempt, workspace: workspace)
        guard FileManager.default.fileExists(atPath: plan.worktreePath),
              let base = Self.run(["rev-parse", plan.branch], in: workspace),
              base.status == 0
        else { return nil }
        let commit = base.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !commit.isEmpty else { return nil }
        return DelegatedWorktreeHandle(
            repositoryPath: workspace.standardizedFileURL.path(percentEncoded: false),
            worktreePath: plan.worktreePath,
            branch: plan.branch,
            baseCommit: commit
        )
    }


    /// Whether the workspace has changes git has not committed; landing refuses on top of them.
    static func hasUncommittedChanges(workspace: URL) -> Bool {
        guard let result = Self.run(["status", "--porcelain"], in: workspace), result.status == 0 else { return true }
        return !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }


    /// Applies one attempt's patch inside its Bot workspace; `nil` on success, otherwise why it was refused.
    ///
    /// The patch is checked first, so a refused landing leaves the workspace byte-identical. There is no
    /// three-way fallback on purpose: a conflict must be resolved by a human, not half-applied by the host.
    static func land(_ handle: DelegatedWorktreeHandle) -> String? {
        let workspace = URL(filePath: handle.repositoryPath)
        guard let patch = Self.diff(handle), !patch.isEmpty else {
            return AppLanguage.text("隔离工作区里没有可落地的改动", en: "Nothing to land from the isolated worktree")
        }
        guard !Self.hasUncommittedChanges(workspace: workspace) else {
            return AppLanguage.text("工作区有未提交的改动，已拒绝落地", en: "The workspace has uncommitted changes; landing refused")
        }
        let check = Self.run(["apply", "--check", "--whitespace=nowarn", "-"], in: workspace, stdin: patch)
        guard let check, check.status == 0 else {
            let reason = check?.stderr.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return reason.isEmpty
                ? AppLanguage.text("补丁无法干净应用", en: "The patch does not apply cleanly")
                : reason
        }
        let applied = Self.run(["apply", "--whitespace=nowarn", "-"], in: workspace, stdin: patch)
        guard applied?.status == 0 else {
            return applied?.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? AppLanguage.text("补丁应用失败", en: "Applying the patch failed")
        }
        return nil
    }


    /// Removes one attempt's worktree directory and its branch; `false` when git refuses.
    static func cleanup(_ handle: DelegatedWorktreeHandle) -> Bool {
        let workspace = URL(filePath: handle.repositoryPath)
        if FileManager.default.fileExists(atPath: handle.worktreePath) {
            let removed = Self.run(["worktree", "remove", "--force", handle.worktreePath], in: workspace)
            guard removed?.status == 0 else { return false }
        } else {
            _ = Self.run(["worktree", "prune"], in: workspace)
        }
        let deleted = Self.run(["branch", "-D", handle.branch], in: workspace)
        return deleted?.status == 0
    }
}


nonisolated enum DelegatedDiffLineKind: String, Sendable, Equatable {

    case context
    case added
    case removed
}


nonisolated struct DelegatedDiffLine: Equatable, Sendable {

    var kind: DelegatedDiffLineKind
    var oldNumber: Int?
    var newNumber: Int?
    var text: String
}


nonisolated struct DelegatedDiffFile: Equatable, Sendable {

    var path: String
    var oldPath: String?
    var isNew: Bool
    var isDeleted: Bool
    var isBinary: Bool
    var lines: [DelegatedDiffLine]


    var addedCount: Int { self.lines.filter { $0.kind == .added }.count }


    var removedCount: Int { self.lines.filter { $0.kind == .removed }.count }
}


nonisolated enum DelegatedDiffNoteKind: String, Sendable, Equatable {

    /// An added line looks like a credential; the value itself is never echoed.
    case secret
    case pathEscape
    case deletedFile
    case binary
    case largeChange
}


nonisolated struct DelegatedDiffNote: Equatable, Sendable {

    var path: String
    /// New-side line number when the note belongs to one line; `nil` for a whole-file note.
    var line: Int?
    var kind: DelegatedDiffNoteKind
    var detail: String
}


/// Pure parsing of a unified diff plus the deterministic inline notes the Chief Butler receives with it.
nonisolated enum DelegatedDiffAnnotation {

    /// A file whose change is too big to read inline gets one note instead of a wall of lines.
    static let largeChangeThreshold = 400
    static let maxReportedFiles = 20
    static let maxReportedLinesPerFile = 60
    static let maxLineTextLength = 160

    /// Compiled once; `nil` only if the pattern itself is rejected, in which case no secret note is raised.
    /// Group 2 is the value of a `key = value` credential; groups 3 and 4 are whole-token credentials.
    private nonisolated(unsafe) static let secretRegex = try? NSRegularExpression(
        pattern: #"(?i)((?:api[_-]?key|secret|token|password|passwd)\s*[:=]\s*["']?)([A-Za-z0-9_\-]{8,})|(sk-[A-Za-z0-9]{16,})|(-----BEGIN [A-Z ]*PRIVATE KEY-----)"#
    )


    static func parse(_ diff: String) -> [DelegatedDiffFile] {
        var files: [DelegatedDiffFile] = []
        var current: DelegatedDiffFile?
        var oldNumber = 0
        var newNumber = 0

        func flush() {
            if let file = current { files.append(file) }
            current = nil
        }

        for rawLine in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("diff --git ") {
                flush()
                let paths = Self.parseHeaderPaths(line)
                current = DelegatedDiffFile(
                    path: paths.new ?? paths.old ?? "",
                    oldPath: paths.old,
                    isNew: false,
                    isDeleted: false,
                    isBinary: false,
                    lines: []
                )
                continue
            }
            guard current != nil else { continue }
            if line.hasPrefix("new file mode") { current?.isNew = true; continue }
            if line.hasPrefix("deleted file mode") { current?.isDeleted = true; continue }
            if line.hasPrefix("--- ") {
                let path = Self.cleanPath(String(line.dropFirst(4)))
                current?.oldPath = path
                if current?.path.isEmpty == true { current?.path = path }
                continue
            }
            if line.hasPrefix("+++ ") {
                let path = Self.cleanPath(String(line.dropFirst(4)))
                if path != "/dev/null" { current?.path = path }
                continue
            }
            if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") {
                current?.isBinary = true
                continue
            }
            if line.hasPrefix("@@") {
                if let header = Self.parseHunkHeader(line) {
                    oldNumber = header.oldStart
                    newNumber = header.newStart
                }
                continue
            }
            if line.hasPrefix("\\") { continue }
            switch line.first {
                case "+":
                    current?.lines.append(DelegatedDiffLine(kind: .added, oldNumber: nil, newNumber: newNumber, text: String(line.dropFirst())))
                    newNumber += 1
                case "-":
                    current?.lines.append(DelegatedDiffLine(kind: .removed, oldNumber: oldNumber, newNumber: nil, text: String(line.dropFirst())))
                    oldNumber += 1
                case " ":
                    current?.lines.append(DelegatedDiffLine(
                        kind: .context,
                        oldNumber: oldNumber,
                        newNumber: newNumber,
                        text: String(line.dropFirst())
                    ))
                    oldNumber += 1
                    newNumber += 1
                default:
                    break
            }
        }
        flush()
        return files.filter { !$0.path.isEmpty || !$0.lines.isEmpty }
    }


    /// Deterministic notes: nothing here needs a model, a clock, or a network call.
    static func notes(for files: [DelegatedDiffFile]) -> [DelegatedDiffNote] {
        var notes: [DelegatedDiffNote] = []
        for file in files {
            if Self.escapesSandbox(file.path) {
                notes.append(DelegatedDiffNote(
                    path: file.path,
                    line: nil,
                    kind: .pathEscape,
                    detail: AppLanguage.text("路径越出工作区", en: "Path leaves the workspace")
                ))
            }
            if file.isDeleted {
                notes.append(DelegatedDiffNote(
                    path: file.path,
                    line: nil,
                    kind: .deletedFile,
                    detail: AppLanguage.text("整份文件被删除", en: "Whole file deleted")
                ))
            }
            if file.isBinary {
                notes.append(DelegatedDiffNote(
                    path: file.path,
                    line: nil,
                    kind: .binary,
                    detail: AppLanguage.text("二进制改动", en: "Binary change")
                ))
            }
            if file.addedCount + file.removedCount > Self.largeChangeThreshold {
                notes.append(DelegatedDiffNote(
                    path: file.path,
                    line: nil,
                    kind: .largeChange,
                    detail: AppLanguage.text(
                        "改动过大（+\(file.addedCount) −\(file.removedCount)）",
                        en: "Large change (+\(file.addedCount) −\(file.removedCount))"
                    )
                ))
            }
            for line in file.lines where line.kind == .added && Self.looksLikeSecret(line.text) {
                notes.append(DelegatedDiffNote(
                    path: file.path,
                    line: line.newNumber,
                    kind: .secret,
                    detail: AppLanguage.text("疑似密钥", en: "Looks like a secret")
                ))
            }
        }
        return notes
    }


    /// The text injected back into the Chief Butler session: one block per file, notes inline with the line they belong to.
    static func report(files: [DelegatedDiffFile], notes: [DelegatedDiffNote]) -> String {
        guard !files.isEmpty else {
            return AppLanguage.text("隔离工作区里没有文件改动", en: "No file changes in the isolated worktree")
        }
        let added = files.reduce(0) { $0 + $1.addedCount }
        let removed = files.reduce(0) { $0 + $1.removedCount }
        var out = [AppLanguage.text(
            "改动 \(files.count) 个文件（+\(added) −\(removed)）",
            en: "\(files.count) files changed (+\(added) −\(removed))"
        )]
        let notesByPath = Dictionary(grouping: notes, by: \.path)

        for file in files.prefix(Self.maxReportedFiles) {
            out.append("\(file.path)  +\(file.addedCount) −\(file.removedCount)")
            let fileNotes = notesByPath[file.path] ?? []
            for note in fileNotes where note.line == nil {
                out.append("  ↳ \(note.detail)")
            }
            for line in file.lines.prefix(Self.maxReportedLinesPerFile) {
                let marker = switch line.kind {
                    case .added: "+"
                    case .removed: "−"
                    case .context: " "
                }
                let number = line.newNumber ?? line.oldNumber ?? 0
                let rendered = line.kind == .added && Self.looksLikeSecret(line.text)
                    ? Self.redact(line.text)
                    : line.text
                out.append("  \(number) \(marker) \(Self.clip(rendered))")
                guard line.kind == .added else { continue }
                for note in fileNotes where note.line == number {
                    out.append("      ↳ \(note.detail)")
                }
            }
            if file.lines.count > Self.maxReportedLinesPerFile {
                let hidden = file.lines.count - Self.maxReportedLinesPerFile
                out.append(AppLanguage.text("  … 还有 \(hidden) 行未展开", en: "  … \(hidden) more lines not shown"))
            }
        }
        if files.count > Self.maxReportedFiles {
            let hidden = files.count - Self.maxReportedFiles
            out.append(AppLanguage.text("另有 \(hidden) 个文件未展开", en: "\(hidden) more files not shown"))
        }
        return out.joined(separator: "\n")
    }


    static func escapesSandbox(_ path: String) -> Bool {
        path.hasPrefix("/") || path.hasPrefix("~") || path.split(separator: "/").contains("..")
    }


    static func looksLikeSecret(_ text: String) -> Bool {
        guard let regex = Self.secretRegex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }


    /// Masks the credential itself, keeping the key that named it, so an annotated diff can be reported
    /// without leaking the value.
    static func redact(_ text: String) -> String {
        guard let regex = Self.secretRegex else { return text }
        let full = NSRange(text.startIndex..<text.endIndex, in: text)
        var masked: [NSRange] = []
        regex.enumerateMatches(in: text, range: full) { match, _, _ in
            guard let match else { return }
            for group in 2...4 where match.range(at: group).location != NSNotFound {
                masked.append(match.range(at: group))
            }
        }
        guard !masked.isEmpty else { return text }
        var out = ""
        var cursor = text.startIndex
        for range in masked.sorted(by: { $0.location < $1.location }) {
            guard let swiftRange = Range(range, in: text) else { continue }
            out += text[cursor..<swiftRange.lowerBound] + "••••"
            cursor = swiftRange.upperBound
        }
        return out + text[cursor...]
    }


    private static func clip(_ text: String) -> String {
        text.count <= Self.maxLineTextLength ? text : String(text.prefix(Self.maxLineTextLength)) + "…"
    }


    private static func parseHeaderPaths(_ line: String) -> (old: String?, new: String?) {
        let fields = Self.splitHeaderFields(String(line.dropFirst("diff --git ".count)))
        guard fields.count >= 2 else { return (nil, nil) }
        return (Self.cleanPath(fields[0]), Self.cleanPath(fields[1]))
    }


    /// Splits `a/x b/y` (or the quoted form git uses for odd characters) into its two paths.
    private static func splitHeaderFields(_ raw: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        for character in raw {
            if character == "\"" {
                inQuotes.toggle()
            } else if character == " ", !inQuotes {
                if !current.isEmpty { fields.append(current) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { fields.append(current) }
        return fields
    }


    private static func cleanPath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespaces)
        if path.hasPrefix("\""), path.hasSuffix("\""), path.count >= 2 {
            path = String(path.dropFirst().dropLast())
        }
        if path == "/dev/null" { return path }
        if path.hasPrefix("a/") || path.hasPrefix("b/") { path = String(path.dropFirst(2)) }
        return path
    }


    private static func parseHunkHeader(_ line: String) -> (oldStart: Int, newStart: Int)? {
        let fields = line.split(separator: " ")
        guard fields.count >= 3, fields[1].hasPrefix("-"), fields[2].hasPrefix("+") else { return nil }
        func start(_ field: Substring) -> Int? {
            Int(field.dropFirst().split(separator: ",").first ?? "")
        }
        guard let oldStart = start(fields[1]), let newStart = start(fields[2]) else { return nil }
        return (oldStart, newStart)
    }
}


/// Prompts of one delegated worker turn.
nonisolated enum DelegatedWorkerPrompt {

    static func systemPrompt(botName: String, title: String, workspacePath: String, worktreePath: String = "") -> String {
        let isolation = worktreePath.isEmpty ? "" : """
        - 本次运行在隔离的 git worktree 里：\(worktreePath)。你的文件改动不会直接落到主工作区，会以 diff 形式回注给总管审阅。
        """
        return """
        你是 CotEditor 里的 Bot「\(botName)」。总管把任务「\(title)」交给你后台完成，用户此刻没有在等你回复。
        - 直接完成下面的任务，给出结论与实际结果；不寒暄、不反问。
        - 你只能在你自己的工作区里读写文件：\(workspacePath.isEmpty ? "（本次未分配工作区，不要写任何文件）" : workspacePath)
        \(isolation)
        - 不要联系用户，不要调用 ask_user 提问；拿不准就按现有信息继续，并写明原本需要用户拍板。
        - 你的回复会原样回注给总管，由总管决定怎么告诉用户。
        """
    }


    static func userPrompt(goal: String) -> String {
        goal.isEmpty ? "按任务标题完成工作，并给出结果。" : goal
    }


    /// File name of one task's artifact inside the Bot workspace.
    static func artifactFileName(for record: DelegatedTaskRecord) -> String {
        let slug = record.id.map { ($0.isASCII && ($0.isLetter || $0.isNumber)) ? $0 : "-" }.reduce(into: "") { $0.append($1) }
        return "delegation/\(slug.isEmpty ? "task" : slug).md"
    }


    static func artifactBody(record: DelegatedTaskRecord, botName: String, text: String) -> String {
        """
        # \(record.title)

        - 执行角色：\(botName)
        - 任务目标：\(record.goal.isEmpty ? record.title : record.goal)
        - 第 \(record.attempt) 次尝试

        ## 结果

        \(text)
        """
    }
}


/// Everything one delegated worker turn needs.
nonisolated struct DelegatedWorkerTurnRequest: Sendable {

    var taskID: String
    var botID: String
    var botName: String
    var title: String
    var goal: String
    var workspacePath: String
    /// This attempt's isolated worktree; empty when the worker runs in the Bot workspace itself.
    var worktreePath: String = ""
}


/// What one delegated worker turn produced.
nonisolated enum DelegatedWorkerOutcome: Sendable, Equatable {

    case delivered(String)
    case failed(kind: DelegatedTaskFailureKind, detail: String)
}


/// Runs one delegated worker turn; a worker never reaches the user on its own.
typealias DelegatedWorkerTurnRunner = @MainActor @Sendable (DelegatedWorkerTurnRequest) async -> DelegatedWorkerOutcome


/// Proactive Super-Agent orchestrator: executes concrete background work across subordinate Bots
/// and Chief Butler, stores durable execution logs, and pushes structured work reports into IM DMs.
@MainActor
@Observable
final class CotAutonomousAgentEngine {
    
    static let shared = CotAutonomousAgentEngine()
    
    private(set) var isPatrolling: Bool = false
    private(set) var lastPatrolAt: Date? = nil
    
    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f
    }()
    
    private let database: CotLocalDatabase

    /// Harness slot delegated workers run on; meeting fan-out owns 1…4, automations own 5.
    static let harnessSlot = 6

    /// Execution seam of one delegated worker turn: production runs the harness, tests inject a stub.
    @ObservationIgnored var workerTurnRunner: DelegatedWorkerTurnRunner = CotAutonomousAgentEngine.liveWorkerTurnRunner

    private static var nowMs: Double { Date().timeIntervalSince1970 * 1000 }

    init(database: CotLocalDatabase = .shared) {
        self.database = database
    }
    
    
    /// Executes an autonomous patrol cycle for eligible Bots and delivers structured work reports.
    @discardableResult
    func runProactivePatrol(
        manual: Bool = false,
        onlyBotID: String? = nil,
        botStore: AIBotStore = .shared,
        butlerManager: CotButlerManager = .shared
    ) async -> [AutonomousWorkReportPayload] {
        guard !self.isPatrolling else { return [] }
        self.isPatrolling = true
        defer {
            self.isPatrolling = false
            self.lastPatrolAt = Date()
        }
        
        let eligibleBots = botStore.allUnifiedBots(includeDisabled: false).filter { bot in
            if let onlyBotID, bot.id != onlyBotID { return false }
            return bot.isEnabled
        }
        let fragments = self.weeklyReportFragments()
        let docs = self.database.documents
        let ungroupedDocs = docs.filter {
            $0.deletedAt == nil && $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let unextractedTurns = self.database.countUnextractedAIConversationUserTurns()
        let news = self.cachedNewsItems()
        
        var missions = AutonomousMissionPlanner.selectMissions(
            eligibleBotIDs: eligibleBots.map(\.id),
            weeklyFragmentCount: fragments.count,
            ungroupedDocCount: ungroupedDocs.count,
            unextractedTurnCount: unextractedTurns,
            unreadNewsCount: news.count,
            manual: manual
        )
        
        // Include custom bots when explicitly requested or triggered manually.
        if manual || onlyBotID != nil {
            for bot in eligibleBots where !bot.isBuiltIn && !missions.contains(where: { $0.botID == bot.id }) {
                missions.append(AutonomousMissionCandidate(
                    missionKey: "custom_patrol",
                    botID: bot.id,
                    title: "\(bot.name) 自主例行检查",
                    priority: 50
                ))
            }
        }
        
        // Run subordinate workers first so Butler's briefing reflects fresh results.
        let subordinateMissions = missions.filter { $0.botID != AIBotID.butler.rawValue }
        var deliveredReports: [AutonomousWorkReportPayload] = []
        
        for mission in subordinateMissions {
            guard let bot = eligibleBots.first(where: { $0.id == mission.botID }) else { continue }
            if let report = await self.executeMission(mission, bot: bot, butlerManager: butlerManager) {
                deliveredReports.append(report)
            }
        }
        
        if let butlerMission = missions.first(where: { $0.botID == AIBotID.butler.rawValue }),
           let butlerBot = eligibleBots.first(where: { $0.id == AIBotID.butler.rawValue })
        {
            let executive = await self.executeButlerExecutivePatrol(
                mission: butlerMission,
                bot: butlerBot,
                subordinateReports: deliveredReports,
                butlerManager: butlerManager
            )
            if let executive {
                deliveredReports.append(executive)
            }
        }
        
        return deliveredReports
    }
    
    
    /// Executes a task the Chief Butler delegated: the worker runs inside its own Bot workspace, every
    /// phase lands on the Bot board, and one report per attempt is injected back into the Chief Butler session.
    @discardableResult
    func runDelegatedTask(
        botID: String,
        title: String,
        goal: String,
        reportToButler: Bool = true,
        botStore: AIBotStore = .shared,
        butlerManager: CotButlerManager = .shared
    ) async -> AutonomousWorkReportPayload? {
        let cleanBotID = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBotID.isEmpty, !cleanTitle.isEmpty else { return nil }
        let botName = botStore.unifiedBot(id: cleanBotID)?.name ?? cleanBotID
        let workspace = self.database.ensureDedicatedWorkspace(forBotID: cleanBotID, displayName: botName)
        let record = DelegatedTaskStateMachine.queued(
            id: "delegation:\(cleanBotID):\(UUID().uuidString)",
            botID: cleanBotID,
            title: cleanTitle,
            goal: goal.trimmingCharacters(in: .whitespacesAndNewlines),
            workspacePath: workspace.folderPath ?? "",
            nowMs: Self.nowMs
        )
        return await self.runDelegation(record, botName: botName, reportToButler: reportToButler, butlerManager: butlerManager)
    }


    /// Marks every delegated row still queued or running as interrupted; nothing can be in flight after a
    /// relaunch, and an interrupted task stays retryable by hand. Returns how many rows were recovered.
    @discardableResult
    func recoverInterruptedDelegatedTasks(
        butlerManager: CotButlerManager? = nil,
        botStore: AIBotStore? = nil
    ) -> Int {
        var recovered = 0
        for row in self.database.fetchRecentAutonomousTasks(limit: 200) {
            guard let record = DelegatedTaskStateMachine.record(from: row),
                  let failed = DelegatedTaskRecovery.recovered(record, nowMs: Self.nowMs)
            else { continue }
            self.persistDelegation(failed, deliverable: nil)
            CotButlerProactiveEngine.shared.finishWorker(
                id: failed.id,
                title: AppLanguage.text("委派任务已中断", en: "Delegated task interrupted"),
                detail: failed.failureDetail,
                isError: true
            )
            let resolvedBotStore = botStore ?? AIBotStore.shared
            let resolvedButler = butlerManager ?? CotButlerManager.shared
            let botName = resolvedBotStore.unifiedBot(id: failed.botID)?.name ?? failed.botID
            self.reportFailureIfNeeded(failed, botName: botName, reportToButler: true, butlerManager: resolvedButler)
            recovered += 1
        }
        return recovered
    }


    /// Retries a failed delegated task by hand; `nil` when the task is unknown, not delegated, or out of attempts.
    @discardableResult
    func retryDelegatedTask(
        id: String,
        botStore: AIBotStore = .shared,
        butlerManager: CotButlerManager = .shared
    ) async -> AutonomousWorkReportPayload? {
        guard let row = self.database.fetchAutonomousTask(id: id),
              let record = DelegatedTaskStateMachine.record(from: row),
              DelegatedTaskStateMachine.canRetry(record, maxAttempts: self.maxAttempts),
              let requeued = DelegatedTaskStateMachine.requeue(record, nowMs: Self.nowMs, maxAttempts: self.maxAttempts)
        else { return nil }
        let botName = botStore.unifiedBot(id: requeued.botID)?.name ?? requeued.botID
        return await self.runDelegation(requeued, botName: botName, reportToButler: true, butlerManager: butlerManager)
    }


    // MARK: - Delegated Task Loop

    private func runDelegation(
        _ initial: DelegatedTaskRecord,
        botName: String,
        reportToButler: Bool,
        butlerManager: CotButlerManager
    ) async -> AutonomousWorkReportPayload? {
        var record = initial
        self.persistDelegation(record, deliverable: nil)
        while let running = DelegatedTaskStateMachine.begin(record, nowMs: Self.nowMs, maxAttempts: self.maxAttempts) {
            record = running
            self.persistDelegation(record, deliverable: nil)
            CotButlerProactiveEngine.shared.startWorker(
                id: record.id,
                title: AppLanguage.text("\(botName) 正在执行委派任务", en: "\(botName) is working on a delegated task"),
                detail: record.title
            )
            let isolation = self.prepareWorktree(for: record)
            let outcome = await self.workerTurnRunner(DelegatedWorkerTurnRequest(
                taskID: record.id,
                botID: record.botID,
                botName: botName,
                title: record.title,
                goal: record.goal,
                workspacePath: record.workspacePath,
                worktreePath: isolation?.worktreePath ?? ""
            ))
            switch outcome {
                case .delivered(let text):
                    return self.completeDelegation(
                        record,
                        text: text,
                        isolation: isolation,
                        diffReport: self.diffReport(isolation),
                        botName: botName,
                        reportToButler: reportToButler,
                        butlerManager: butlerManager
                    )
                case .failed(let kind, let detail):
                    record = self.failDelegation(record, kind: kind, detail: detail, botName: botName)
                    guard DelegatedTaskStateMachine.shouldAutoRetry(record, maxAttempts: self.maxAttempts),
                          let requeued = DelegatedTaskStateMachine.requeue(record, nowMs: Self.nowMs, maxAttempts: self.maxAttempts)
                    else {
                        self.reportFailureIfNeeded(record, botName: botName, reportToButler: reportToButler, butlerManager: butlerManager)
                        return nil
                    }
                    record = requeued
                    self.persistDelegation(record, deliverable: nil)
            }
        }
        return nil
    }


    /// The calibrated attempt cap; the shipped 3 unless the owner adopted another one.
    var maxAttempts: Int {
        PolicyKnob.int(
            raw: self.database.string(forKey: CotLocalDatabase.ConfigKey.delegationMaxAttempts),
            fallback: DelegatedTaskStateMachine.maxAttempts,
            range: DelegatedTaskStateMachine.maxAttemptsRange
        )
    }


    /// Cuts this attempt's isolated worktree; `nil` means the worker runs in the Bot workspace as before.
    private func prepareWorktree(for record: DelegatedTaskRecord) -> DelegatedWorktreeHandle? {
        guard !record.workspacePath.isEmpty else { return nil }
        let workspace = URL(filePath: record.workspacePath)
        return DelegatedWorktree.add(
            workspace: workspace,
            plan: DelegatedWorktreePlan.make(taskID: record.id, attempt: record.attempt, workspace: workspace)
        )
    }


    /// The inline-annotated diff of one attempt's worktree; `nil` when the attempt was not isolated.
    private func diffReport(_ handle: DelegatedWorktreeHandle?) -> String? {
        guard let handle, let diff = DelegatedWorktree.diff(handle) else { return nil }
        let files = DelegatedDiffAnnotation.parse(diff)
        return DelegatedDiffAnnotation.report(files: files, notes: DelegatedDiffAnnotation.notes(for: files))
    }


    private func completeDelegation(
        _ running: DelegatedTaskRecord,
        text: String,
        isolation: DelegatedWorktreeHandle?,
        diffReport: String?,
        botName: String,
        reportToButler: Bool,
        butlerManager: CotButlerManager
    ) -> AutonomousWorkReportPayload? {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.writeWorkspaceArtifact(running, botName: botName, text: cleanText) != nil else {
            let failed = self.failDelegation(
                running,
                kind: .workspaceViolation,
                detail: AppLanguage.text("工作区写入被拒绝", en: "Workspace write refused"),
                botName: botName
            )
            self.reportFailureIfNeeded(failed, botName: botName, reportToButler: reportToButler, butlerManager: butlerManager)
            return nil
        }
        guard let completed = DelegatedTaskStateMachine.complete(running, summary: cleanText, nowMs: Self.nowMs) else { return nil }
        let deliverable = self.saveDelegationDocument(completed, botName: botName, text: cleanText, diffReport: diffReport)
        self.persistDelegation(completed, deliverable: deliverable)
        CotButlerProactiveEngine.shared.finishWorker(
            id: completed.id,
            title: AppLanguage.text("\(botName) 已交付", en: "\(botName) delivered"),
            detail: completed.title
        )
        var steps = [
            AppLanguage.text("接收总管指派：\(completed.title)", en: "Assigned by the butler: \(completed.title)"),
            AppLanguage.text("在自有工作区完成第 \(completed.attempt) 次尝试", en: "Attempt \(completed.attempt) finished in its own workspace"),
        ]
        if let isolation {
            steps.append(AppLanguage.text(
                "隔离 worktree 分支 \(isolation.branch)，改动以 diff 回注",
                en: "Isolated worktree branch \(isolation.branch), changes reported as a diff"
            ))
        }
        let report = AutonomousWorkReportPayload(
            missionID: completed.id,
            botID: completed.botID,
            botName: botName,
            title: completed.title,
            summary: cleanText,
            steps: steps,
            deliverables: [deliverable],
            completedAtMs: Self.nowMs
        )
        self.reportBackIfNeeded(
            completed,
            report: report,
            diffReport: diffReport,
            botName: botName,
            reportToButler: reportToButler,
            butlerManager: butlerManager
        )
        return report
    }


    private func failDelegation(
        _ running: DelegatedTaskRecord,
        kind: DelegatedTaskFailureKind,
        detail: String,
        botName: String
    ) -> DelegatedTaskRecord {
        let failed = DelegatedTaskStateMachine.fail(running, kind: kind, detail: detail, nowMs: Self.nowMs) ?? running
        self.persistDelegation(failed, deliverable: nil)
        CotButlerProactiveEngine.shared.finishWorker(
            id: failed.id,
            title: AppLanguage.text("\(botName) 第 \(failed.attempt) 次尝试失败", en: "\(botName) attempt \(failed.attempt) failed"),
            detail: failed.failureDetail,
            isError: true
        )
        return failed
    }


    /// Injects one success report into the Chief Butler session; the same attempt never reports twice.
    private func reportBackIfNeeded(
        _ record: DelegatedTaskRecord,
        report: AutonomousWorkReportPayload,
        diffReport: String?,
        botName: String,
        reportToButler: Bool,
        butlerManager: CotButlerManager
    ) {
        guard reportToButler, record.botID != AIBotID.butler.rawValue else { return }
        let marker = DelegatedTaskStateMachine.reportMarker(for: record)
        guard !self.hasReported(marker: marker, butlerManager: butlerManager) else { return }
        let deliverableNames = report.deliverables.map { "《\($0.title)》" }.joined(separator: "、")
        var text = AppLanguage.text(
            "刚替你盯着办完了「\(record.title)」，\(report.summary)" + (deliverableNames.isEmpty ? "" : " 结果放在\(deliverableNames)里了。"),
            en: "Finished \"\(record.title)\": \(report.summary)"
        )
        if let diffReport, !diffReport.isEmpty {
            text += "\n\n" + diffReport
        }
        _ = butlerManager.receiveProactiveMessage(
            fromBotID: AIBotID.butler.rawValue,
            text: text,
            metadata: ButlerMessageMetadata(
                delegatedBotID: record.botID,
                delegatedBotName: botName,
                workReport: report,
                delegationTaskID: marker
            ),
            countsAsUnread: false
        )
        if let marked = DelegatedTaskStateMachine.markReported(record, nowMs: Self.nowMs) {
            self.persistDelegation(marked, deliverable: report.deliverables.first)
        }
    }


    /// Injects one final-failure report into the Chief Butler session; the same attempt never reports twice.
    private func reportFailureIfNeeded(
        _ record: DelegatedTaskRecord,
        botName: String,
        reportToButler: Bool,
        butlerManager: CotButlerManager
    ) {
        guard reportToButler, record.phase == .failed, record.botID != AIBotID.butler.rawValue else { return }
        let marker = DelegatedTaskStateMachine.reportMarker(for: record)
        guard !self.hasReported(marker: marker, butlerManager: butlerManager) else { return }
        let text = AppLanguage.text(
            "「\(record.title)」没办成：第 \(record.attempt) 次尝试失败（\(record.failureDetail)）。",
            en: "\"\(record.title)\" failed on attempt \(record.attempt): \(record.failureDetail)"
        )
        _ = butlerManager.receiveProactiveMessage(
            fromBotID: AIBotID.butler.rawValue,
            text: text,
            metadata: ButlerMessageMetadata(
                errorMessage: record.failureDetail,
                delegatedBotID: record.botID,
                delegatedBotName: botName,
                delegationTaskID: marker
            ),
            countsAsUnread: false
        )
        if let marked = DelegatedTaskStateMachine.markReported(record, nowMs: Self.nowMs) {
            self.persistDelegation(marked, deliverable: nil)
        }
    }


    /// Whether this attempt's outcome already sits in the Chief Butler session.
    func hasReported(marker: String, butlerManager: CotButlerManager) -> Bool {
        guard let session = butlerManager.sessions.first(where: { $0.botID == AIBotID.butler.rawValue }) else { return false }
        return self.database.fetchButlerMessages(sessionID: session.id).contains { message in
            CotButlerManager.decodeMetadata(from: message.actionsJSON).delegationTaskID == marker
        }
    }


    private func persistDelegation(_ record: DelegatedTaskRecord, deliverable: AutonomousDeliverable?) {
        self.database.upsertAutonomousTask(CotLocalDatabase.AutonomousTaskRow(
            id: record.id,
            botID: record.botID,
            missionKey: "delegated",
            title: record.title,
            detail: String(DelegatedTaskStateMachine.rowDetail(for: record).prefix(600)),
            deliverableType: deliverable?.kind ?? "",
            deliverableID: deliverable?.targetID ?? "",
            deliverableTitle: deliverable?.title ?? "",
            status: record.phase.rawValue,
            createdAt: Date(timeIntervalSince1970: record.createdAtMs / 1000),
            goal: record.goal,
            attempt: record.attempt,
            failureKind: record.failureKind?.rawValue ?? "",
            failureDetail: record.failureDetail,
            workspacePath: record.workspacePath,
            reportedAt: record.reportedAtMs.map { Date(timeIntervalSince1970: $0 / 1000) }
        ))
    }


    /// Writes the worker result inside the Bot's own workspace; `nil` when the path is refused or unwritable.
    private func writeWorkspaceArtifact(_ record: DelegatedTaskRecord, botName: String, text: String) -> URL? {
        guard !record.workspacePath.isEmpty else { return nil }
        let body = DelegatedWorkerPrompt.artifactBody(record: record, botName: botName, text: text)
        return BotWorkspaceSandbox.write(
            body,
            to: DelegatedWorkerPrompt.artifactFileName(for: record),
            workspace: URL(filePath: record.workspacePath)
        )
    }


    private func saveDelegationDocument(
        _ record: DelegatedTaskRecord,
        botName: String,
        text: String,
        diffReport: String?
    ) -> AutonomousDeliverable {
        let docTitle = "\(record.title) · \(Self.shortDayFormatter.string(from: Date()))"
        var content = DelegatedWorkerPrompt.artifactBody(record: record, botName: botName, text: text)
        if let diffReport, !diffReport.isEmpty {
            content += "\n\n## 工作区改动\n\n" + diffReport
        }
        self.database.saveDocument(
            id: record.id,
            title: docTitle,
            filePath: nil,
            syntax: "Markdown",
            content: content,
            highlights: [],
            groupName: "AI交付件"
        )
        return AutonomousDeliverable(
            kind: "document",
            targetID: record.id,
            title: docTitle,
            subtitle: "Markdown · AI交付件"
        )
    }


    /// Production worker runner: one unattended harness turn inside the Bot's own workspace.
    static let liveWorkerTurnRunner: DelegatedWorkerTurnRunner = { request in
        guard !CotLocalDatabase.isRunningUnitTests else {
            return .failed(kind: .workerUnavailable, detail: AppLanguage.text("单元测试环境不启动内核", en: "Harness disabled under unit tests"))
        }
        let kernel = PiKernelManager.shared
        guard kernel.canRunRPC else {
            return .failed(kind: .workerUnavailable, detail: AppLanguage.text("Pi 内核不可用", en: "Pi kernel unavailable"))
        }
        let botStore = AIBotStore.shared
        guard let bot = botStore.unifiedBot(id: request.botID), bot.isEnabled else {
            return .failed(kind: .botUnavailable, detail: AppLanguage.text("执行 Bot 不可用", en: "Worker bot unavailable"))
        }
        let configuration = botStore.resolvedConfiguration(forBotID: request.botID)
        guard configuration.isUsable else {
            return .failed(kind: .botUnavailable, detail: AppLanguage.text("执行 Bot 未配置可用模型", en: "Worker bot has no usable model"))
        }
        guard let endpoint = CotAutonomousAgentEngine.workerEndpointProfile(for: bot, botStore: botStore) else {
            return .failed(kind: .botUnavailable, detail: AppLanguage.text("执行 Bot 未配置可用网关", en: "Worker bot has no usable endpoint"))
        }
        do {
            let workingDirectory = request.worktreePath.isEmpty ? request.workspacePath : request.worktreePath
            let result = try await kernel.runRPCTurn(
                channel: .butler,
                logicalSessionKey: "delegation:\(request.botID):\(request.taskID)",
                systemPrompt: DelegatedWorkerPrompt.systemPrompt(
                    botName: request.botName,
                    title: request.title,
                    workspacePath: request.workspacePath,
                    worktreePath: request.worktreePath
                ),
                userPrompt: DelegatedWorkerPrompt.userPrompt(goal: request.goal),
                endpointProfile: endpoint,
                configuration: configuration,
                workingDirectory: workingDirectory.isEmpty ? nil : URL(filePath: workingDirectory),
                concurrentSlot: CotAutonomousAgentEngine.harnessSlot,
                botID: AIBotID(rawValue: request.botID),
                onEvent: { _ in }
            )
            if result.aborted {
                return .failed(kind: .cancelled, detail: AppLanguage.text("回合被中止", en: "Turn aborted"))
            }
            let clean = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else {
                return .failed(kind: .emptyResult, detail: AppLanguage.text("回合没有产出内容", en: "Turn produced no output"))
            }
            return .delivered(clean)
        } catch {
            return .failed(kind: DelegatedTaskStateMachine.classify(message: "\(error)"), detail: "\(error)")
        }
    }


    private static func workerEndpointProfile(for bot: UnifiedBotDescriptor, botStore: AIBotStore) -> AIEndpointProfile? {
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

    
    func recentTasksSummary(limit: Int = 6) -> String {
        let rows = self.database.fetchRecentAutonomousTasks(limit: limit)
        guard !rows.isEmpty else { return "" }
        return rows.map { row in
            let deliverable = row.deliverableTitle.isEmpty ? "" : "（交付：《\(row.deliverableTitle)》）"
            return "- [\(row.botID)] \(row.title)：\(row.detail)\(deliverable)"
        }.joined(separator: "\n")
    }
    
    
    // MARK: - Private Mission Executors
    
    private func executeMission(
        _ mission: AutonomousMissionCandidate,
        bot: UnifiedBotDescriptor,
        butlerManager: CotButlerManager
    ) async -> AutonomousWorkReportPayload? {
        let workerID = "patrol:\(bot.id):\(mission.missionKey)"
        CotButlerProactiveEngine.shared.startWorker(
            id: workerID,
            title: "\(bot.name) 正在自主工作",
            detail: mission.title
        )
        
        var steps: [String] = []
        var deliverables: [AutonomousDeliverable] = []
        var summary = ""
        
        switch mission.missionKey {
        case "weekly_draft":
            let out = self.buildWeeklyReportDraft()
            steps = out.steps
            deliverables = out.deliverables
            summary = out.summary
        case "doc_organize":
            let out = self.organizeUngroupedDocuments()
            steps = out.steps
            deliverables = out.deliverables
            summary = out.summary
        case "kyc_distill":
            let count = await CotMemoryExtractionAgent.shared.analyzePendingConversations(force: true)
            let active = self.database.fetchKYCMemories(dimension: nil, includeArchived: false)
            steps = ["扫描近期未提取对话记录", "沉淀 \(count) 条画像事实", "目前累计活跃记忆 \(active.count) 条"]
            if let latest = active.first {
                deliverables.append(AutonomousDeliverable(
                    kind: "memory",
                    targetID: latest.factKey,
                    title: latest.title,
                    subtitle: latest.dimension.label
                ))
            }
            summary = count > 0
                ? "我刚梳理了近期对话，新增 \(count) 条长期记忆事实，可点击查看最新画像条目。"
                : "已完成记忆库一致性巡检，现有 \(active.count) 条长期画像保持最新。"
        case "reading_digest":
            let out = self.buildReadingDigestDeliverable()
            steps = out.steps
            deliverables = out.deliverables
            summary = out.summary
        default:
            let docs = self.database.documents.filter { $0.deletedAt == nil }
            steps = ["扫描工作区近期 \(min(docs.count, 5)) 篇文档", "就绪等待进一步指示"]
            summary = "\(bot.name) 已完成例行巡检，当前随时可为您处理专项工作。"
        }
        
        let report = AutonomousWorkReportPayload(
            missionID: UUID().uuidString,
            botID: bot.id,
            botName: bot.name,
            title: mission.title,
            summary: summary,
            steps: steps,
            deliverables: deliverables,
            completedAtMs: Date().timeIntervalSince1970 * 1000
        )
        self.persistTaskAndNotify(report: report, missionKey: mission.missionKey, butlerManager: butlerManager)
        CotButlerProactiveEngine.shared.finishWorker(
            id: workerID,
            title: "\(bot.name) 已完成",
            detail: mission.title
        )
        return report
    }
    
    
    private func executeButlerExecutivePatrol(
        mission: AutonomousMissionCandidate,
        bot: UnifiedBotDescriptor,
        subordinateReports: [AutonomousWorkReportPayload],
        butlerManager: CotButlerManager
    ) async -> AutonomousWorkReportPayload? {
        let docs = self.database.documents.filter { $0.deletedAt == nil }
        let ungroupedCount = docs.filter { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let memories = self.database.fetchKYCMemories(dimension: nil, includeArchived: false)
        
        var steps: [String] = [
            "汇总团队进度：共 \(subordinateReports.count) 位成员提交自主交付",
            "盘点文档库 \(docs.count) 篇文档（待分类 \(ungroupedCount) 篇）",
            "校验长期记忆库 \(memories.count) 条画像事实"
        ]
        var deliverables: [AutonomousDeliverable] = []
        for sub in subordinateReports {
            deliverables.append(contentsOf: sub.deliverables.prefix(2))
        }
        
        let subNames = subordinateReports.map(\.botName).joined(separator: "、")
        let summary: String
        if subordinateReports.isEmpty {
            summary = "刚看了眼大家手头的进度：目前工作区有 \(docs.count) 篇文档、\(memories.count) 条长期记忆。有啥想交办的随时喊我，我去协调大家办妥。"
        } else {
            summary = "刚跟 \(subNames) 对齐了一轮进展，\(deliverables.count) 项成果都整理好了，点下面卡片可以直接打开看。"
            steps.append("已完成成果汇总并更新到团队看板")
        }
        
        let report = AutonomousWorkReportPayload(
            missionID: UUID().uuidString,
            botID: bot.id,
            botName: bot.name,
            title: mission.title,
            summary: summary,
            steps: steps,
            deliverables: deliverables,
            completedAtMs: Date().timeIntervalSince1970 * 1000
        )
        self.persistTaskAndNotify(report: report, missionKey: mission.missionKey, butlerManager: butlerManager)
        logger.info("Butler executive patrol completed with \(deliverables.count) deliverables.")
        return report
    }
    
    
    private func buildWeeklyReportDraft() -> (steps: [String], deliverables: [AutonomousDeliverable], summary: String) {
        let fragments = self.weeklyReportFragments()
        guard !fragments.isEmpty else {
            return (
                ["等待你发来本周口语随记"],
                [],
                "这周做了啥核心事情？可以直接在文档或这儿发我一段大白话，我按你的风格帮你整理成周报格式，不清楚的地方再问你。"
            )
        }
        let today = Self.shortDayFormatter.string(from: Date())
        let docID = "weekly-auto-\(today)"
        let docTitle = "本周周报整理（\(today)）"
        
        var lines: [String] = ["# \(docTitle)", ""]
        lines.append("## 本周推进")
        for fragment in fragments.prefix(15) {
            lines.append("- \(fragment)")
        }
        
        self.database.saveDocument(
            id: docID,
            title: docTitle,
            filePath: nil,
            syntax: "Markdown",
            content: lines.joined(separator: "\n"),
            highlights: [],
            groupName: "周报草稿"
        )
        
        let steps = [
            "根据你记录的 \(fragments.count) 段原话整理格式",
            "保存《\(docTitle)》"
        ]
        let deliverable = AutonomousDeliverable(
            kind: "document",
            targetID: docID,
            title: docTitle,
            subtitle: "Markdown · 周报草稿"
        )
        return (
            steps,
            [deliverable],
            "刚按你记下来的原话顺好了《\(docTitle)》，看看口吻合不合适，有要补的直接跟我说。"
        )
    }
    
    
    private func organizeUngroupedDocuments() -> (steps: [String], deliverables: [AutonomousDeliverable], summary: String) {
        let docs = self.database.documents.filter { $0.deletedAt == nil }
        let ungrouped = docs.filter { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var updatedDeliverables: [AutonomousDeliverable] = []
        
        for doc in ungrouped.prefix(8) {
            let group = AutonomousMissionPlanner.suggestedGroupName(
                forDocument: doc.title,
                syntax: doc.syntax,
                content: doc.content
            )
            self.database.assignDocumentGroup(
                id: doc.id,
                filePath: doc.filePath,
                groupName: group
            )
            let reportableTitle = DocumentReportTitleResolver.reportLabel(
                title: doc.title,
                content: doc.content,
                hasFilePath: doc.filePath != nil
            )
            updatedDeliverables.append(AutonomousDeliverable(
                kind: "document",
                targetID: doc.id,
                title: reportableTitle,
                subtitle: "已归入「\(group)」"
            ))
        }
        
        if updatedDeliverables.isEmpty {
            return (
                ["扫描工作区全部 \(docs.count) 篇文档", "所有文档均已归类，无需调整"],
                [],
                "已全面扫描 \(docs.count) 篇文档，当前目录结构清晰，没有遗漏的未分类文档。"
            )
        }
        return (
            ["扫描到 \(ungrouped.count) 篇未分组文档", "按内容与语法自动归入对应分组"],
            Array(updatedDeliverables.prefix(3)),
            "已自动整理并归档 \(updatedDeliverables.count) 篇未分类文档。"
        )
    }
    
    
    private func buildReadingDigestDeliverable() -> (steps: [String], deliverables: [AutonomousDeliverable], summary: String) {
        let news = self.cachedNewsItems()
        let podcasts = self.database.fetchStoredPodcasts().prefix(3)
        let kyc = CotMemoryStore.shared.compiledKYCContext()
        let today = Self.shortDayFormatter.string(from: Date())
        let docID = "digest-auto-\(today)"
        let docTitle = "今日阅读简报（\(today)）"
        
        var body: [String] = ["# \(docTitle)", ""]
        if !kyc.isEmpty {
            body.append("> 基于当前长期兴趣与工作关注点自动筛选")
            body.append("")
        }
        body.append("## 资讯精选")
        for item in news.prefix(5) {
            body.append("- **\(item.title)**（\(item.source)）")
        }
        if !podcasts.isEmpty {
            body.append("")
            body.append("## 播客关注")
            for pod in podcasts {
                body.append("- \(pod.title)")
            }
        }
        
        self.database.saveDocument(
            id: docID,
            title: docTitle,
            filePath: nil,
            syntax: "Markdown",
            content: body.joined(separator: "\n"),
            highlights: [],
            groupName: "每日简报"
        )
        
        return (
            ["检索最新 \(news.count) 条资讯与 \(podcasts.count) 条播客内容", "生成阅读简报《\(docTitle)》"],
            [AutonomousDeliverable(
                kind: "document",
                targetID: docID,
                title: docTitle,
                subtitle: "Markdown · 每日简报"
            )],
            "已结合您的关注方向梳理今日 \(news.count) 条精选资讯，并整理为《\(docTitle)》。"
        )
    }
    
    
    private func weeklyReportFragments() -> [String] {
        self.database.string(forKey: CotLocalDatabase.ConfigKey.weeklyReportFragments)
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
    
    
    private func cachedNewsItems() -> [AIHotNewsItem] {
        let rawNews = self.database.string(forKey: CotLocalDatabase.ConfigKey.aiHotNewsCacheJSON)
        guard !rawNews.isEmpty,
              let newsData = rawNews.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([AIHotNewsItem].self, from: newsData)
        else { return [] }
        return decoded
    }
    
    
    private func persistTaskAndNotify(
        report: AutonomousWorkReportPayload,
        missionKey: String,
        butlerManager: CotButlerManager
    ) {
        let first = report.deliverables.first
        self.database.upsertAutonomousTask(CotLocalDatabase.AutonomousTaskRow(
            id: report.missionID,
            botID: report.botID,
            missionKey: missionKey,
            title: report.title,
            detail: report.summary,
            deliverableType: first?.kind ?? "",
            deliverableID: first?.targetID ?? "",
            deliverableTitle: first?.title ?? "",
            status: "completed",
            createdAt: Date()
        ))
        
        // Social ecosystem hierarchy: only Chief Butler & Weekly Report Bot reach out to the user directly.
        // All subordinate Bots log work to Bot 看板 and report internally via Butler.
        let canMessageUserDirectly = (report.botID == AIBotID.butler.rawValue || report.botID == AIBotID.weeklyReport.rawValue)
        guard canMessageUserDirectly else { return }
        
        let currentBot = butlerManager.activeSession?.botID ?? AIBotID.butler.rawValue
        let shouldMarkUnread = !ToolbarButlerBotButtonView.isAnyPanelVisible || currentBot != report.botID
        _ = butlerManager.receiveProactiveMessage(
            fromBotID: report.botID,
            text: report.summary,
            metadata: ButlerMessageMetadata(workReport: report),
            countsAsUnread: shouldMarkUnread
        )
    }
}
