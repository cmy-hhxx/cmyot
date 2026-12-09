//
//  PiRPCSession.swift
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

import Darwin
import Foundation

/// Logical warm Pi RPC channel isolating session history and tool exposure.
nonisolated enum PiAgentChannel: String, Sendable, CaseIterable {
    /// Chief Butler: full Cot tools + Pi workspace coding tools.
    case butler
    /// NEWS AI companion: Cot data/search/note tools only (`--no-builtin-tools`).
    case news
    
    var allowsBuiltinTools: Bool {
        switch self {
            case .butler: true
            case .news: false
        }
    }
}


/// Composite key of one warm harness daemon: a logical channel plus a concurrency slot.
///
/// Slot `0` is the channel's main daemon and keeps the single-daemon path byte-identical; slots `>= 1` are
/// opt-in extra daemons, one per concurrently running turn.
nonisolated struct PiDaemonKey: Hashable, Sendable {

    let channel: PiAgentChannel
    let slot: Int

    static func main(_ channel: PiAgentChannel) -> PiDaemonKey {
        PiDaemonKey(channel: channel, slot: 0)
    }

    var isMain: Bool { self.slot == 0 }

    /// `<channel><slot suffix>`: the stem every per-daemon runtime file shares (session dir, system prompt, bot marker).
    var fileStem: String {
        self.channel.rawValue + (self.isMain ? "" : "-s\(self.slot)")
    }

    /// Host-side identity of one blocking dialog raised on this daemon.
    ///
    /// The main daemon keeps Pi's raw request id byte-identical; a slot daemon gets a slot-qualified id so two
    /// daemons can never collide inside the one shared Needs-you queue, and an answer always names its daemon.
    func needsYouRequestID(_ rawRequestID: String) -> String {
        self.isMain ? rawRequestID : "\(rawRequestID)#slot\(self.slot)"
    }
}


/// Harness dialect describing the frame-level differences between the `pi` and `omp` RPC families.
///
/// Pure descriptor: argv construction, handshake requirement, settle signals, and command names are
/// all unit-testable without spawning a process. `pi` stays the default family.
nonisolated enum PiHarnessDialect: String, Sendable, CaseIterable {

    /// `pi` (`@earendil-works/pi-coding-agent`) — the default family.
    case pi
    /// `omp` (`@oh-my-pi/pi-coding-agent`) — same JSONL framing, different handshake and settle signals.
    case omp

    /// Executable base name used by binary discovery.
    var executableName: String { self.rawValue }

    /// omp pushes a `ready` frame before it accepts commands; pi has no startup handshake.
    var requiresReadyHandshake: Bool { self == .omp }

    /// Frame marking the daemon ready to accept commands (`nil` when the family has no handshake).
    var readyEventName: String? { self == .omp ? "ready" : nil }

    /// Frame completing one submitted prompt (`nil` when the family settles through another signal).
    var promptResultEventName: String? { self == .omp ? "prompt_result" : nil }

    /// Frames marking the turn / session quiet again.
    var settledEventNames: Set<String> {
        switch self {
            case .pi: ["agent_settled"]
            case .omp: ["session_settled"]
        }
    }

    /// Command returning the slash-command catalog.
    var commandsCatalogCommand: String {
        switch self {
            case .pi: "get_commands"
            case .omp: "get_available_commands"
        }
    }

    /// Command returning the harness's own model catalog (`nil` when the family takes its model from argv).
    var modelCatalogCommand: String? { self == .omp ? "get_available_models" : nil }

    /// Whether this family resolves its model against its own catalog at runtime instead of trusting argv:
    /// omp exits on a `--model` it does not know and fuzzy-matches the ones it does, so the requested model is
    /// resolved exactly and applied through `set_model` after the handshake.
    var resolvesModelAtRuntime: Bool { self.modelCatalogCommand != nil }

    /// One entry of a harness model catalog.
    struct ModelEntry: Sendable, Equatable {
        var provider: String
        var id: String
    }

    /// Resolves one requested model against a harness catalog. An exact `provider/id` wins; otherwise an exact
    /// `id` wins, preferring the requested provider when several providers offer it. `nil` means the catalog has
    /// no such model — the caller must fail loudly rather than run another one.
    func resolveModel(providerID: String, modelID: String, in catalog: [ModelEntry]) -> ModelEntry? {
        let wantedID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wantedID.isEmpty else { return nil }
        if let qualified = catalog.first(where: { $0.id == wantedID && $0.provider == providerID }) {
            return qualified
        }
        let sameID = catalog.filter { $0.id == wantedID }
        return sameID.first { $0.provider == providerID } ?? sameID.first
    }

    /// Whether one tool frame of this family is (or wraps) an `ask_user` call.
    ///
    /// pi exposes the extension's tools to the model directly, so the tool name is enough. omp keeps extension
    /// tools on demand behind its built-in `eval` bridge (`await tool.ask_user({...})`), so an outer tool call
    /// whose arguments mention `ask_user` counts as one too.
    func isAskUserToolCall(toolName: String, args: [String: Any]?) -> Bool {
        if toolName == "ask_user" { return true }
        guard self == .omp, let args, !args.isEmpty else { return false }
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let text = String(data: data, encoding: .utf8)
        else { return false }
        return text.contains("ask_user")
    }

    /// Builds the daemon argv for this family. `pi`'s list is byte-identical to the pre-dialect runtime.
    func launchArguments(
        extensionPath: String,
        providerID: String,
        modelID: String,
        sessionDirectoryPath: String,
        systemPromptFilePath: String,
        allowsBuiltinTools: Bool,
        allowsHostDialogs: Bool = false,
        asksToolApproval: Bool = false,
        thinkingLevel: String?
    ) -> [String] {
        var args: [String] = ["--mode", "rpc", "--offline", "--no-extensions", "-e", extensionPath]

        switch self {
            case .pi:
                args += [
                    "--no-mcp",
                    "--no-skills",
                    "--no-prompt-templates",
                    "--no-themes",
                    "--no-context-files",
                    "--no-approve",
                    "--provider", providerID,
                ]
            case .omp:
                // omp has no `--no-mcp` / `--no-approve` / `--no-prompt-templates` / `--no-themes`, and exits
                // immediately on a `--model` it does not know, so no model is passed here: it is resolved exactly
                // against `get_available_models` and applied with `set_model` after the handshake.
                args += ["--no-skills", "--no-context-files"]
                // Without this flag omp follows its own `tools.approvalMode` and runs `bash` unapproved; with it
                // every tool call raises an `extension_ui_request` the host can turn into an answerable card.
                if asksToolApproval {
                    args += ["--approval-mode", "always-ask"]
                }
                // `--no-ui` runs extensions headless (`ctx.hasUI == false`), which silences `ask_user` entirely;
                // it is only kept where the host never answers a dialog. An approval prompt needs a UI to reach.
                if !allowsHostDialogs, !asksToolApproval {
                    args.append("--no-ui")
                }
        }

        if self == .pi {
            args += ["--model", modelID]
        }
        args += ["--session-dir", sessionDirectoryPath, "--system-prompt", systemPromptFilePath]

        // pi drops its built-in tools by flag; omp has no such switch (`--no-tools` also drops the Cot
        // extension), so it narrows by name to exactly the tools that extension registers.
        if !allowsBuiltinTools {
            if self == .pi {
                args.append("--no-builtin-tools")
            } else {
                args += ["--tools", PiCotToolsExtension.toolNames.joined(separator: ",")]
            }
        }
        if let thinkingLevel {
            args += ["--thinking", thinkingLevel]
        }

        return args
    }
}


/// Idle-reclaim rule for warm harness daemons.
///
/// Pure decision surface: no timers, no child processes, no actor state — the whole rule is unit-testable.
nonisolated enum PiDaemonIdleReclaim {

    /// Seconds a channel must stay completely quiet before its daemon is reclaimed.
    static let defaultIdleThresholdSeconds: Double = 300.0

    /// Floor for a re-armed wait so a quiet channel never spins on a sub-millisecond remainder.
    static let minimumRecheckSeconds: Double = 0.5

    /// Everything the rule needs to know about one channel at one instant.
    struct Snapshot: Sendable, Equatable {
        /// Monotonic seconds since the channel last did anything.
        var idleSeconds: Double
        /// The channel still owns a live child process.
        var isDaemonRunning: Bool
        /// A turn is registered, or the daemon still reports a running turn (a blocked tool call included).
        var hasInFlightTurn: Bool
        /// A blocking `extension_ui_request` is waiting for the host to answer.
        var hasPendingExtensionUI: Bool
        /// A command response has not arrived yet.
        var hasPendingResponses: Bool

        /// Any work that must keep the daemon alive.
        var hasInFlightWork: Bool {
            self.hasInFlightTurn || self.hasPendingExtensionUI || self.hasPendingResponses
        }
    }

    /// Reclaims only a still-running daemon that has been quiet for at least `idleThresholdSeconds`.
    static func shouldReclaim(
        _ snapshot: Snapshot,
        idleThresholdSeconds: Double = PiDaemonIdleReclaim.defaultIdleThresholdSeconds
    ) -> Bool {
        guard snapshot.isDaemonRunning, !snapshot.hasInFlightWork else { return false }
        return snapshot.idleSeconds >= max(0, idleThresholdSeconds)
    }
}


/// Fine-grained event emitted while a warm Pi RPC turn is streaming.
nonisolated enum PiAgentStreamEvent: Sendable {
    case status(String)
    case thinkingStart(startedAtMs: Double)
    case thinkingDelta(String)
    case thinkingEnd(String, durationMs: Int?)
    case toolStart(id: String, name: String, label: String, detail: String?, startedAtMs: Double)
    case toolUpdate(id: String, outputPreview: String)
    case toolEnd(id: String, name: String, isError: Bool, durationMs: Int?, outputPreview: String?)
    case textDelta(String)
    case textEnd(String)
    case error(String)
    /// A blocking extension-UI dialog raised by `ask_user`; the host must answer it or the tool call never returns.
    case needsYou(PiExtensionUIRequest)
    /// A pending dialog can no longer be answered (turn aborted, daemon recycled, or process gone).
    case needsYouClosed(id: String)
    case settled
}


/// Pure mapping of one user answer on a tool-approval card onto the `extension_ui_response` the harness expects.
///
/// Only an answer that starts with `Approve` (omp's own option label, including its "for this session" variant)
/// approves; everything else — `Deny`, free text, an empty answer — is denied, so a stray reply can never run a tool.
nonisolated enum PiToolApprovalAnswer {

    static func reply(for answer: String?) -> (value: String?, cancelled: Bool) {
        let trimmed = answer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard trimmed.lowercased().hasPrefix("approve") else { return (nil, true) }
        return (trimmed, false)
    }
}


/// One blocking extension-UI dialog raised by the `ask_user` tool, or one tool-approval prompt.
nonisolated struct PiExtensionUIRequest: Sendable, Equatable {

    var id: String
    var channel: PiAgentChannel
    /// `"select" | "input" | "confirm" | "editor"`
    var method: String
    var question: String
    var options: [String]
    var placeholder: String?
    var message: String?
    var createdAtMs: Double
    /// A tool-approval prompt rather than a question: only an `Approve…` answer allows the tool to run.
    var isToolApproval: Bool = false
}


/// Final aggregated result of one Pi RPC conversation turn.
nonisolated struct PiAgentRunResult: Sendable {
    var text: String
    var thinking: String
    var thinkingDurationMs: Int
    var steps: [BeautifulAgentThinkingStep]
    var toolNames: [String]
    var aborted: Bool
}


/// Human-friendly labels & argument summaries for Pi tool calls rendered inside `ThinkingState`.
nonisolated enum PiToolDisplayMeta {
    
    static func label(for toolName: String) -> String {
        switch toolName {
            case "lookup_stock_quote": AppLanguage.text("查询实时行情", en: "Lookup Stock Quote")
            case "search_news": AppLanguage.text("检索资讯热点", en: "Search News")
            case "web_search": AppLanguage.text("全网搜索", en: "Web Search")
            case "web_fetch": AppLanguage.text("读取网页正文", en: "Fetch Web Page")
            case "get_workspace_context": AppLanguage.text("感知当前工作区", en: "Inspect Workspace")
            case "search_documents": AppLanguage.text("检索本地笔记", en: "Search Documents")
            case "read_document": AppLanguage.text("读取文档全文", en: "Read Document")
            case "read_memory": AppLanguage.text("读取长期记忆", en: "Read Memory")
            case "editor_action": AppLanguage.text("执行编辑器操作", en: "Editor Action")
            case "read": AppLanguage.text("读取文件", en: "Read File")
            case "grep": AppLanguage.text("搜索代码/文本", en: "Search Text")
            case "find", "ls": AppLanguage.text("浏览目录", en: "List Files")
            case "bash": AppLanguage.text("执行命令", en: "Run Command")
            case "edit", "write": AppLanguage.text("编辑文件", en: "Edit File")
            default: toolName
        }
    }
    
    
    static func summarizeArgs(_ toolName: String, args: [String: Any]?) -> String? {
        guard let args, !args.isEmpty else { return nil }
        switch toolName {
            case "lookup_stock_quote":
                let q = (args["query"] as? String) ?? ""
                let period = (args["period"] as? String) ?? ""
                return period.isEmpty || period == "day" ? q : "\(q) (\(period))"
            case "search_news", "web_search", "search_documents":
                return args["query"] as? String
            case "web_fetch":
                return args["url"] as? String
            case "read_document":
                return args["idOrTitle"] as? String
            case "editor_action":
                let parts = [
                    args["type"] as? String,
                    args["board"] as? String,
                    args["query"] as? String,
                    args["title"] as? String,
                    args["name"] as? String,
                ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                return parts.joined(separator: " · ")
            case "read", "edit", "write":
                return (args["path"] as? String) ?? (args["file_path"] as? String)
            case "bash":
                return (args["command"] as? String).map { String($0.prefix(120)) }
            case "grep":
                return args["pattern"] as? String
            default:
                if let data = try? JSONSerialization.data(withJSONObject: args),
                   let str = String(data: data, encoding: .utf8)
                {
                    return String(str.prefix(120))
                }
                return nil
        }
    }
    
    
    static func extractToolOutputText(from raw: Any?) -> String? {
        guard let raw else { return nil }
        if let str = raw as? String {
            let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : String(clean.prefix(600))
        }
        if let dict = raw as? [String: Any] {
            if let content = dict["content"] as? [[String: Any]] {
                let joined = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { return String(joined.prefix(600)) }
            }
            if let text = dict["text"] as? String, !text.isEmpty {
                return String(text.prefix(600))
            }
        }
        return nil
    }
}


/// Configuration snapshot passed into a warm Pi RPC turn.
nonisolated struct PiRPCTurnRequest: Sendable {
    var channel: PiAgentChannel
    var dialect: PiHarnessDialect = .pi
    var binaryPath: String
    var agentDirectoryURL: URL
    var databasePath: String
    var workspaceConfigStamp: String
    var workingDirectoryURL: URL?
    var logicalSessionKey: String
    var providerID: String
    var modelID: String
    var thinkingLevel: String?
    var systemPrompt: String
    var userPrompt: String
    var priorHistoryContext: String?
    /// Explicit opt-in concurrency: this turn runs on its own daemon keyed by `(channel, concurrentSlot)` and
    /// never cancels the channel's in-flight turn. `nil` keeps today's single-daemon semantics; values `>= 1`
    /// name a stable slot so one bot keeps one warm daemon across its turns.
    var concurrentSlot: Int?
}


/// Manages warm, persistent `pi --mode rpc` child processes keyed by `PiAgentChannel`.
///
/// Keeps processes alive between turns so follow-ups start in milliseconds, dynamically refreshes
/// per-turn system prompts via `COT_DYNAMIC_SYSTEM_PROMPT_FILE`, hot-switches models via `set_model`,
/// enforces strict per-tool and per-turn timeouts with automatic wedged-daemon recycling,
/// responds instantly to Swift Task cancellation, and immediately drains CotEditor's SQLite action
/// queue whenever `editor_action` completes.
actor PiRPCRuntime {
    
    /// Configurable timeouts governing prompt acknowledgement, per-tool execution, idle stalls, and overall turn cap.
    nonisolated struct TimeoutPolicy: Sendable {
        var promptAckSeconds: Double = 12.0
        var cotToolTimeoutSeconds: Double = 25.0
        var workspaceToolTimeoutSeconds: Double = 45.0
        var idleTurnTimeoutSeconds: Double = 55.0
        var maxTurnDurationSeconds: Double = 180.0
        var abortGraceMilliseconds: Int = 600
        /// Quiet window a warm daemon may stay alive before the idle reaper reclaims it.
        var idleReclaimSeconds: Double = PiDaemonIdleReclaim.defaultIdleThresholdSeconds
        /// Extra opt-in slot daemons one channel may keep alive at the same time.
        var maxConcurrentSlotDaemons: Int = 4

        static let `default` = TimeoutPolicy()
    }
    
    static let shared = PiRPCRuntime()
    
    private static let fastCotToolNames: Set<String> = [
        "lookup_stock_quote", "search_news", "web_search", "web_fetch",
        "get_workspace_context", "search_documents", "read_document", "read_memory", "editor_action",
        "read_topic_note", "write_topic_note",
    ]
    
    private final class ChannelDaemon: @unchecked Sendable {
        let id = UUID()
        let channel: PiAgentChannel
        /// Daemon key this process is registered under (`slot == 0` for the channel's main daemon).
        let key: PiDaemonKey
        let dialect: PiHarnessDialect
        let process: Process
        let stdinHandle: FileHandle
        let stdoutHandle: FileHandle
        let stderrHandle: FileHandle
        let systemPromptFileURL: URL
        let workingDirectoryURL: URL
        let workspaceConfigStamp: String
        var currentProviderID: String
        var currentModelID: String
        var currentThinkingLevel: String?
        /// `provider/model` this daemon actually applied through `set_model` (only families that resolve their
        /// model at runtime keep it; `nil` until the first resolution).
        var resolvedModelKey: String?
        var activeLogicalSessionKey: String?
        var isRunningTurn: Bool = false
        /// Set once the family that requires a startup handshake emitted its `ready` frame.
        var isReady: Bool = false
        /// Protocol versions this daemon advertised in `ready` (empty until the handshake).
        var supportedProtocolVersions: [Int] = []
        /// Intact-frame ceiling this daemon advertised in `ready`.
        var maxFrameBytes: Int?
        /// Reassembled-frame ceiling this daemon advertised in `ready`.
        var maxReassembledFrameBytes: Int?
        /// Version this daemon accepted through `negotiate_protocol` (`nil` while it still speaks version 1).
        var negotiatedProtocolVersion: Int?
        /// Subagent subscription level this daemon accepted (`nil` until subscribed).
        var subagentSubscriptionLevel: String?
        /// Reassembles this daemon's `rpc_chunk` sequences; state is per daemon, so a recycled process never
        /// inherits half a sequence.
        var chunkReassembler = PiRPCChunkReassembler()
        var stdoutTask: Task<Void, Never>?
        var stderrTask: Task<Void, Never>?
        var finishStreams: (@Sendable () -> Void)?
        var stderrBuffer: String = ""
        
        init(
            channel: PiAgentChannel,
            dialect: PiHarnessDialect = .pi,
            slot: Int = 0,
            process: Process,
            stdinHandle: FileHandle,
            stdoutHandle: FileHandle,
            stderrHandle: FileHandle,
            systemPromptFileURL: URL,
            workingDirectoryURL: URL,
            workspaceConfigStamp: String,
            providerID: String,
            modelID: String
        ) {
            self.channel = channel
            self.key = PiDaemonKey(channel: channel, slot: slot)
            self.dialect = dialect
            self.process = process
            self.stdinHandle = stdinHandle
            self.stdoutHandle = stdoutHandle
            self.stderrHandle = stderrHandle
            self.systemPromptFileURL = systemPromptFileURL
            self.workingDirectoryURL = workingDirectoryURL
            self.workspaceConfigStamp = workspaceConfigStamp
            self.currentProviderID = providerID
            self.currentModelID = modelID
        }
    }
    
    private struct PendingResponseEntry {
        let key: PiDaemonKey
        let daemonID: UUID
        let continuation: CheckedContinuation<[String: Any], Error>
        var timeoutTask: Task<Void, Never>?
    }

    /// One submitted `prompt` command awaiting its acknowledgement on a specific daemon key.
    private struct PromptCommandMeta {
        let key: PiDaemonKey
        let turnID: UUID
        let daemonID: UUID
    }

    /// One blocking dialog awaiting a host answer: the daemon key that owns it, the id that daemon assigned (what
    /// goes back on the wire), and the raising turn's event sink so closing it can always notify the host.
    private struct PendingExtensionUIEntry {
        let key: PiDaemonKey
        let daemonID: UUID
        let daemonRequestID: String
        let onEvent: @MainActor @Sendable (PiAgentStreamEvent) -> Void
    }
    
    private struct ActiveTurn {
        let id = UUID()
        let daemonID: UUID
        let logicalSessionKey: String
        let continuation: CheckedContinuation<PiAgentRunResult, Error>
        let onEvent: @MainActor @Sendable (PiAgentStreamEvent) -> Void
        let startedAt: Date
        var lastActivityUptime: TimeInterval
        var promptAcked: Bool = false
        var textBlocks: [Int: String] = [:]
        var thinkingBlocks: [Int: String] = [:]
        var accumulatedThinkingRounds: [String] = []
        var finalAssistantText: String?
        
        var currentRoundThinking: String {
            self.thinkingBlocks.keys.sorted().compactMap { self.thinkingBlocks[$0] }.joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        var allThinkingText: String {
            var parts = self.accumulatedThinkingRounds.filter { !$0.isEmpty }
            let current = self.currentRoundThinking
            if !current.isEmpty {
                parts.append(current)
            }
            return parts.joined(separator: "\n\n")
        }
        var steps: [BeautifulAgentThinkingStep] = []
        var toolNames: [String] = []
        var errorMessage: String?
        var aborted: Bool = false
        var thinkingStepID: String?
        var thinkingStartedAt: Date?
        var firstAnswerTextAt: Date?
        var toolStartedAt: [String: Date] = [:]
        /// In-flight `ask_user` tool calls: toolCallID → question text used to attribute dialogs.
        var inFlightAskUser: [String: String] = [:]
        var toolTimeoutTasks: [String: Task<Void, Never>] = [:]
        var promptAckTask: Task<Void, Never>?
        var turnWatchdogTask: Task<Void, Never>?
        var settleFallbackTask: Task<Void, Never>?
        var lastTextEmitUptime: TimeInterval = 0
        
        mutating func cancelAllWatchdogs() {
            self.promptAckTask?.cancel()
            self.promptAckTask = nil
            self.turnWatchdogTask?.cancel()
            self.turnWatchdogTask = nil
            self.settleFallbackTask?.cancel()
            self.settleFallbackTask = nil
            for task in self.toolTimeoutTasks.values {
                task.cancel()
            }
            self.toolTimeoutTasks.removeAll()
        }

        /// Closes the running reasoning step (if any) and returns its measured duration.
        mutating func closeActiveThinkingStepIfNeeded(now: Date = Date()) -> Int? {
            guard let thinkID = self.thinkingStepID,
                  let idx = self.steps.firstIndex(where: { $0.id == thinkID && $0.status == "running" })
            else { return nil }
            let durMs = self.thinkingStartedAt.map { max(1, Int((now.timeIntervalSince($0) * 1000.0).rounded())) }
            self.steps[idx].status = "done"
            if let durMs {
                self.steps[idx].durationMs = durMs
            }
            self.thinkingStartedAt = nil
            return durMs
        }
    }
    
    private let timeoutPolicy: TimeoutPolicy
    /// The channel's main daemon — the single-daemon path every existing caller keeps using.
    private var daemons: [PiAgentChannel: ChannelDaemon] = [:]
    /// Opt-in extra daemons keyed by `(channel, slot)`.
    private var slotDaemons: [PiDaemonKey: ChannelDaemon] = [:]
    private var pendingResponses: [String: PendingResponseEntry] = [:]
    private var promptCommands: [String: PromptCommandMeta] = [:]
    /// The channel's main in-flight turn; slot turns live in `slotTurns`.
    private var activeTurns: [PiAgentChannel: ActiveTurn] = [:]
    private var slotTurns: [PiDaemonKey: ActiveTurn] = [:]
    /// Blocking extension-UI dialogs awaiting a host answer, keyed by the host-side request id (unique across
    /// daemon keys) and owned by exactly one daemon key: main and opt-in slots alike.
    private var pendingExtensionUI: [String: PendingExtensionUIEntry] = [:]
    /// Subagents each daemon key has reported, newest state per id; mirrored into that daemon's marker file.
    private var subagentSnapshots: [PiDaemonKey: [String: PiSubagentControl.Snapshot]] = [:]
    /// Monotonic "last activity" stamp per daemon key feeding the pure idle-reclaim rule.
    private var lastDaemonActivityUptime: [PiDaemonKey: TimeInterval] = [:]
    /// The single armed one-shot reclaim timer per daemon key (never a resident poll).
    private var idleReclaimTasks: [PiDaemonKey: Task<Void, Never>] = [:]
    private var nextCommandSeq: Int = 1
    
    
    init(timeoutPolicy: TimeoutPolicy = .default) {
        self.timeoutPolicy = timeoutPolicy
    }


    // MARK: - Daemon Key Access

    private func daemon(for key: PiDaemonKey) -> ChannelDaemon? {
        key.isMain ? self.daemons[key.channel] : self.slotDaemons[key]
    }


    private func setDaemon(_ daemon: ChannelDaemon?, for key: PiDaemonKey) {
        if key.isMain {
            self.daemons[key.channel] = daemon
        } else {
            self.slotDaemons[key] = daemon
        }
    }


    @discardableResult
    private func removeDaemon(for key: PiDaemonKey) -> ChannelDaemon? {
        key.isMain ? self.daemons.removeValue(forKey: key.channel) : self.slotDaemons.removeValue(forKey: key)
    }


    private func turn(for key: PiDaemonKey) -> ActiveTurn? {
        key.isMain ? self.activeTurns[key.channel] : self.slotTurns[key]
    }


    private func setTurn(_ turn: ActiveTurn?, for key: PiDaemonKey) {
        if key.isMain {
            self.activeTurns[key.channel] = turn
        } else {
            self.slotTurns[key] = turn
        }
    }


    @discardableResult
    private func removeTurn(for key: PiDaemonKey) -> ActiveTurn? {
        key.isMain ? self.activeTurns.removeValue(forKey: key.channel) : self.slotTurns.removeValue(forKey: key)
    }


    /// Every key that currently owns a daemon, main and opt-in slots alike.
    private func allDaemonKeys() -> [PiDaemonKey] {
        Array(self.daemons.keys).map { PiDaemonKey.main($0) } + Array(self.slotDaemons.keys)
    }


    /// Caps how many extra daemons one channel may keep alive so an opt-in caller can never fork without bound.
    private func enforceSlotBudget(channel: PiAgentChannel, slot: Int) throws {
        let siblingSlots = self.slotDaemons.keys.filter { $0.channel == channel && $0.slot != slot }.count
        guard siblingSlots < self.timeoutPolicy.maxConcurrentSlotDaemons else {
            throw AIError.http(
                status: 503,
                message: AppLanguage.text("并发内核数量已达上限", en: "Concurrent harness daemon limit reached")
            )
        }
    }
    
    
    // MARK: - Public Control
    
    func runTurn(
        _ request: PiRPCTurnRequest,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
    ) async throws -> PiAgentRunResult {
        try Task.checkCancellation()

        // Explicit opt-in: a slot turn runs on its own daemon and never cancels the channel's in-flight turn.
        if let slot = request.concurrentSlot {
            guard slot >= 1 else {
                throw AIError.http(
                    status: 400,
                    message: AppLanguage.text("并发槽位编号必须大于 0", en: "Concurrent slot must be greater than 0")
                )
            }
            return try await self.runSlotTurn(
                request,
                key: PiDaemonKey(channel: request.channel, slot: slot),
                onEvent: onEvent
            )
        }

        let key = PiDaemonKey.main(request.channel)
        // A new turn is in-flight work: stop the idle reaper and re-arm it whenever this turn leaves, so a
        // warm daemon can never be reclaimed while the channel is busy.
        self.markDaemonBusy(key)
        defer { self.markDaemonQuiet(key) }

        let prepared = try await self.prepareTurn(key: key, request: request)
        return try await self.submitTurn(
            key: key,
            request: request,
            daemon: prepared.daemon,
            effectivePrompt: prepared.effectivePrompt,
            onEvent: onEvent
        )
    }
    
    
    /// Runs one turn on an opt-in slot daemon: same preparation and settling as the main path, but scoped to
    /// `(channel, slot)` so sibling slots and the channel's main turn keep running.
    private func runSlotTurn(
        _ request: PiRPCTurnRequest,
        key: PiDaemonKey,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
    ) async throws -> PiAgentRunResult {
        try self.enforceSlotBudget(channel: key.channel, slot: key.slot)
        self.markDaemonBusy(key)
        defer { self.markDaemonQuiet(key) }

        let prepared = try await self.prepareTurn(key: key, request: request)
        return try await self.submitTurn(
            key: key,
            request: request,
            daemon: prepared.daemon,
            effectivePrompt: prepared.effectivePrompt,
            onEvent: onEvent
        )
    }
    
    
    /// Cancels the previous turn of the same daemon key, recycles a wedged daemon, then syncs the warm daemon
    /// (dynamic system prompt, logical session, model, thinking level, startup handshake) for this turn.
    private func prepareTurn(
        key: PiDaemonKey,
        request: PiRPCTurnRequest
    ) async throws -> (daemon: ChannelDaemon, effectivePrompt: String) {
        // 1. Force-clear any previous stuck or in-flight turn on this key without leaking its continuation
        if let priorTurn = self.turn(for: key) {
            self.cancelActiveTurn(key: key, turnID: priorTurn.id, sendAbort: true)
        }
        if let existingDaemon = self.daemon(for: key), existingDaemon.isRunningTurn {
            let settled = await self.waitForDaemonIdle(
                key: key,
                daemonID: existingDaemon.id,
                maxWaitMs: self.timeoutPolicy.abortGraceMilliseconds
            )
            if !settled {
                self.terminateDaemon(
                    key: key,
                    expectedDaemonID: existingDaemon.id,
                    reason: AppLanguage.text("上一次工具执行未及时退出，已自动重启内核", en: "Previous run wedged; recycled Pi daemon")
                )
            }
        }
        
        try Task.checkCancellation()
        
        var daemon = try self.ensureDaemon(for: request, key: key)
        
        // Write fresh per-turn dynamic system prompt read by `cot-tools.ts`'s `before_agent_start` hook
        try Data(request.systemPrompt.utf8).write(to: daemon.systemPromptFileURL, options: .atomic)

        // Optional wire features of this family (chunked transport, subagent frames) before any other command.
        await self.bootstrapDialect(daemon: daemon)
        if let current = self.daemon(for: key), current.id == daemon.id {
            daemon = current
        } else {
            // Bootstrapping recycled the daemon (handshake timeout); start over on the fresh one.
            daemon = try self.ensureDaemon(for: request, key: key)
            try Data(request.systemPrompt.utf8).write(to: daemon.systemPromptFileURL, options: .atomic)
            await self.bootstrapDialect(daemon: daemon)
        }
        
        // Switch logical session if user switched chat thread or NEWS article
        var effectivePrompt = request.userPrompt
        let needsSessionReset = daemon.activeLogicalSessionKey != request.logicalSessionKey
        if needsSessionReset {
            if daemon.activeLogicalSessionKey != nil {
                do {
                    _ = try await self.sendCommand(to: daemon, payload: ["type": "new_session"], timeoutSec: 5)
                } catch {
                    // If warm daemon refuses or stalls on `new_session`, recycle cleanly rather than hanging
                    self.terminateDaemon(
                        key: key,
                        expectedDaemonID: daemon.id,
                        reason: AppLanguage.text("切换会话超时，正在重启 Pi 内核", en: "Session reset timed out; restarting Pi daemon")
                    )
                    daemon = try self.ensureDaemon(for: request, key: key)
                    try Data(request.systemPrompt.utf8).write(to: daemon.systemPromptFileURL, options: .atomic)
                }
            }
            daemon.activeLogicalSessionKey = request.logicalSessionKey
            if let prior = request.priorHistoryContext?.trimmingCharacters(in: .whitespacesAndNewlines),
               !prior.isEmpty
            {
                effectivePrompt = """
                <previous_conversation_context>
                \(prior)
                </previous_conversation_context>

                当前用户新消息：
                \(request.userPrompt)
                """
            }
        }
        
        // Sync model & thinking level on warm daemon; recycle if model catalog refreshed or `set_model` fails
        if daemon.dialect.resolvesModelAtRuntime {
            try await self.syncRuntimeResolvedModel(daemon: daemon, request: request)
        } else if daemon.currentProviderID != request.providerID || daemon.currentModelID != request.modelID {
            let modelSwitched: Bool
            do {
                let resp = try await self.sendCommand(
                    to: daemon,
                    payload: [
                        "type": "set_model",
                        "provider": request.providerID,
                        "modelId": request.modelID,
                    ],
                    timeoutSec: 6
                )
                modelSwitched = (resp["success"] as? Bool) == true
            } catch {
                modelSwitched = false
            }
            if modelSwitched {
                daemon.currentProviderID = request.providerID
                daemon.currentModelID = request.modelID
            } else {
                self.terminateDaemon(
                    key: key,
                    expectedDaemonID: daemon.id,
                    reason: AppLanguage.text("模型切换需要刷新 Pi 内核", en: "Restarting Pi daemon for model switch")
                )
                daemon = try self.ensureDaemon(for: request, key: key)
                try Data(request.systemPrompt.utf8).write(to: daemon.systemPromptFileURL, options: .atomic)
                daemon.activeLogicalSessionKey = request.logicalSessionKey
            }
        }
        
        if let desiredThinking = Self.normalizedPiThinkingLevel(request.thinkingLevel),
           daemon.currentThinkingLevel != desiredThinking
        {
            _ = try? await self.sendCommand(
                to: daemon,
                payload: [
                    "type": "set_thinking_level",
                    "level": desiredThinking,
                ],
                timeoutSec: 4
            )
            daemon.currentThinkingLevel = desiredThinking
        }
        
        try Task.checkCancellation()
        
        if daemon.dialect.requiresReadyHandshake {
            try await self.awaitHarnessReady(daemon: daemon)
        }
        
        return (daemon, effectivePrompt)
    }


    /// Applies the requested model on a family that resolves it at runtime: the harness's own catalog decides
    /// whether the model exists, and an unresolvable one fails the turn with an explicit error instead of
    /// silently running whatever the daemon started with.
    private func syncRuntimeResolvedModel(daemon: ChannelDaemon, request: PiRPCTurnRequest) async throws {
        let wanted = "\(request.providerID)/\(request.modelID)"
        if daemon.resolvedModelKey == wanted { return }
        let catalog = try await self.fetchModelCatalog(daemon: daemon)
        guard let match = daemon.dialect.resolveModel(
            providerID: request.providerID,
            modelID: request.modelID,
            in: catalog
        ) else {
            throw AIError.http(
                status: 400,
                message: AppLanguage.text(
                    "omp 未配置模型「\(request.modelID)」，请先在 omp 中添加该模型，或切回 pi 内核",
                    en: "omp has no model '\(request.modelID)'; add it to omp or switch back to the pi harness"
                )
            )
        }
        let resp = try await self.sendCommand(
            to: daemon,
            payload: ["type": "set_model", "provider": match.provider, "modelId": match.id],
            timeoutSec: 6
        )
        guard (resp["success"] as? Bool) == true else {
            let detail = Self.dialectFailureText(resp["error"])
                ?? AppLanguage.text("omp 拒绝了该模型", en: "omp rejected the model")
            throw AIError.http(
                status: 400,
                message: AppLanguage.text("omp 无法切换到模型「\(request.modelID)」：\(detail)", en: "omp could not switch to '\(request.modelID)': \(detail)")
            )
        }
        daemon.resolvedModelKey = wanted
        daemon.currentProviderID = match.provider
        daemon.currentModelID = match.id
    }


    /// Reads the harness's own model catalog (`get_available_models` on omp).
    private func fetchModelCatalog(daemon: ChannelDaemon) async throws -> [PiHarnessDialect.ModelEntry] {
        guard let command = daemon.dialect.modelCatalogCommand else { return [] }
        let resp = try await self.sendCommand(to: daemon, payload: ["type": command], timeoutSec: 15)
        let models = ((resp["data"] as? [String: Any])?["models"] as? [[String: Any]]) ?? []
        return models.compactMap { entry in
            guard let id = entry["id"] as? String, let provider = entry["provider"] as? String else { return nil }
            return PiHarnessDialect.ModelEntry(provider: provider, id: id)
        }
    }

    
    /// Registers the turn on its daemon key, arms the prompt-ack / idle / duration watchdogs, and writes `prompt`.
    private func submitTurn(
        key: PiDaemonKey,
        request: PiRPCTurnRequest,
        daemon: ChannelDaemon,
        effectivePrompt: String,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
    ) async throws -> PiAgentRunResult {
        daemon.isRunningTurn = true
        let promptCommandID = self.makeCommandID(prefix: request.channel.rawValue)
        let turnBox = TurnIDBox()
        
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                var turn = ActiveTurn(
                    daemonID: daemon.id,
                    logicalSessionKey: request.logicalSessionKey,
                    continuation: continuation,
                    onEvent: onEvent,
                    startedAt: Date(),
                    lastActivityUptime: ProcessInfo.processInfo.systemUptime
                )
                let turnID = turn.id
                turnBox.set(turnID)
                
                // Guard against pre-cancelled tasks entering the continuation
                if Task.isCancelled {
                    daemon.isRunningTurn = false
                    continuation.resume(throwing: CancellationError())
                    return
                }
                
                // Prompt-ack watchdog: if Pi never acknowledges `prompt`, recycle wedged daemon
                let ackSec = self.timeoutPolicy.promptAckSeconds
                turn.promptAckTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(ackSec))
                    guard !Task.isCancelled else { return }
                    await self?.handlePromptAckTimeout(key: key, turnID: turnID, daemonID: daemon.id)
                }
                
                // Turn idle & overall duration watchdog
                let idleSec = self.timeoutPolicy.idleTurnTimeoutSeconds
                let maxTurnSec = self.timeoutPolicy.maxTurnDurationSeconds
                turn.turnWatchdogTask = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled else { return }
                        let shouldContinue = await self?.checkTurnWatchdog(
                            key: key,
                            turnID: turnID,
                            daemonID: daemon.id,
                            idleTimeoutSec: idleSec,
                            maxTurnSec: maxTurnSec
                        ) ?? false
                        if !shouldContinue { return }
                    }
                }
                
                self.setTurn(turn, for: key)
                self.promptCommands[promptCommandID] = PromptCommandMeta(key: key, turnID: turnID, daemonID: daemon.id)
                
                let cmd: [String: Any] = [
                    "id": promptCommandID,
                    "type": "prompt",
                    "message": effectivePrompt,
                ]
                do {
                    try self.writeJSONLine(cmd, to: daemon.stdinHandle)
                } catch {
                    self.promptCommands.removeValue(forKey: promptCommandID)
                    self.finishTurn(key: key, expectedTurnID: turnID, error: error)
                    return
                }
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelActiveTurn(key: key, turnID: turnBox.get(), sendAbort: true)
            }
        }
    }
    
    
    /// Aborts the channel's main turn — unchanged single-daemon semantics.
    func abort(channel: PiAgentChannel) async {
        self.abort(key: .main(channel))
    }
    
    
    /// Aborts one opt-in slot only; sibling slots and the channel's main turn keep running.
    func abort(channel: PiAgentChannel, slot: Int) async {
        guard slot >= 1 else { return }
        self.abort(key: PiDaemonKey(channel: channel, slot: slot))
    }
    
    
    private func abort(key: PiDaemonKey) {
        // Only this key's dialogs are released: a slot abort must never close a sibling slot's or the main questions.
        self.cancelPendingExtensionUI(for: key)
        if let active = self.turn(for: key) {
            self.cancelActiveTurn(key: key, turnID: active.id, sendAbort: true)
            return
        }
        guard let daemon = self.daemon(for: key), daemon.process.isRunning else { return }
        self.sendAbortPacket(to: daemon)
    }
    
    
    func resetSession(channel: PiAgentChannel, forceAbort: Bool = true) async {
        await self.resetSession(key: .main(channel), forceAbort: forceAbort)
    }
    
    
    /// Resets the logical session of one opt-in slot without touching any other daemon of the channel.
    func resetSession(channel: PiAgentChannel, slot: Int, forceAbort: Bool = true) async {
        guard slot >= 1 else { return }
        await self.resetSession(key: PiDaemonKey(channel: channel, slot: slot), forceAbort: forceAbort)
    }
    
    
    private func resetSession(key: PiDaemonKey, forceAbort: Bool) async {
        // A reset invalidates this daemon's own blocking dialogs; sibling keys keep theirs.
        self.cancelPendingExtensionUI(for: key)
        if forceAbort, let active = self.turn(for: key) {
            self.cancelActiveTurn(key: key, turnID: active.id, sendAbort: true)
        }
        guard let daemon = self.daemon(for: key) else { return }
        daemon.activeLogicalSessionKey = nil
        
        guard daemon.process.isRunning else {
            self.removeDaemon(for: key)
            return
        }
        if daemon.isRunningTurn {
            let settled = await self.waitForDaemonIdle(
                key: key,
                daemonID: daemon.id,
                maxWaitMs: self.timeoutPolicy.abortGraceMilliseconds
            )
            if !settled {
                self.terminateDaemon(
                    key: key,
                    expectedDaemonID: daemon.id,
                    reason: AppLanguage.text("已重置会话并重启 Pi 内核", en: "Reset session and recycled Pi daemon")
                )
                return
            }
        }
        do {
            _ = try await self.sendCommand(to: daemon, payload: ["type": "new_session"], timeoutSec: 3.5)
        } catch {
            self.terminateDaemon(
                key: key,
                expectedDaemonID: daemon.id,
                reason: AppLanguage.text("新建会话超时，已重置 Pi 内核", en: "New session timed out; recycled Pi daemon")
            )
        }
    }
    
    
    /// Reaps every daemon: the channel's main process and all opt-in slot processes.
    func shutdownAll() {
        for key in self.allDaemonKeys() {
            self.terminateDaemon(key: key, expectedDaemonID: nil, reason: "Pi 内核已关闭")
        }
    }
    
    
    /// Pure helper safely parsing Pi's `durationMs` (Int or Double) and falling back to Swift wall-clock measurement.
    nonisolated static func resolvedToolDurationMs(
        rawDurationValue: Any?,
        startedAt: Date?,
        now: Date = Date()
    ) -> Int? {
        if let num = rawDurationValue as? NSNumber {
            let rounded = Int(num.doubleValue.rounded())
            if rounded > 0 {
                return rounded
            }
        } else if let intVal = rawDurationValue as? Int, intVal > 0 {
            return intVal
        } else if let dblVal = rawDurationValue as? Double, dblVal.isFinite, dblVal > 0 {
            return max(1, Int(dblVal.rounded()))
        }
        if let startedAt {
            let wallMs = Int((now.timeIntervalSince(startedAt) * 1000.0).rounded())
            return max(1, wallMs)
        }
        return nil
    }
    
    
    /// Resolves a safe non-root working directory for Pi so built-in `find`/`grep`/`bash` never scan `/`.
    nonisolated static func safeWorkingDirectory(preferred: URL?, agentDirectoryURL: URL) -> URL {
        let fm = FileManager.default
        if let preferred {
            let path = preferred.standardizedFileURL.path(percentEncoded: false)
            if !path.isEmpty, path != "/", fm.fileExists(atPath: path) {
                return preferred.standardizedFileURL
            }
        }
        let fallback = agentDirectoryURL.appending(path: "workspace", directoryHint: .isDirectory)
        try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }
    
    
    // MARK: - Watchdogs & Cancellation
    
    private func cancelActiveTurn(key: PiDaemonKey, turnID: UUID?, sendAbort: Bool) {
        if let current = self.turn(for: key),
           turnID == nil || current.id == turnID
        {
            var removed = self.removeTurn(for: key)!
            removed.cancelAllWatchdogs()
            removed.aborted = true
            self.clearPromptCommands(key: key, turnID: removed.id)
            
            let daemon = self.daemon(for: key)
            if sendAbort, let daemon, daemon.id == removed.daemonID, daemon.process.isRunning {
                self.sendAbortPacket(to: daemon)
                let targetDaemonID = daemon.id
                let graceMs = max(900, self.timeoutPolicy.abortGraceMilliseconds * 2)
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(graceMs))
                    await self?.recycleDaemonIfStillRunningTurn(key: key, daemonID: targetDaemonID)
                }
            }
            removed.continuation.resume(throwing: CancellationError())
            self.markDaemonQuiet(key)
        }
    }
    
    
    private func sendAbortPacket(to daemon: ChannelDaemon) {
        let cmd: [String: Any] = [
            "id": self.makeCommandID(prefix: "abort"),
            "type": "abort",
        ]
        try? self.writeJSONLine(cmd, to: daemon.stdinHandle)
    }
    
    
    private func waitForDaemonIdle(key: PiDaemonKey, daemonID: UUID, maxWaitMs: Int) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + Double(max(50, maxWaitMs)) / 1000.0
        while ProcessInfo.processInfo.systemUptime < deadline {
            guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return true }
            if !daemon.process.isRunning || !daemon.isRunningTurn {
                return true
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return true }
        return !daemon.process.isRunning || !daemon.isRunningTurn
    }
    
    
    private func recycleDaemonIfStillRunningTurn(key: PiDaemonKey, daemonID: UUID) {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return }
        guard self.turn(for: key) == nil, daemon.isRunningTurn else { return }
        self.terminateDaemon(
            key: key,
            expectedDaemonID: daemonID,
            reason: AppLanguage.text("中断后后台进程未响应，已回收重启", en: "Recycled unresponsive Pi daemon after abort")
        )
    }
    
    
    private func handlePromptAckTimeout(key: PiDaemonKey, turnID: UUID, daemonID: UUID) {
        guard let turn = self.turn(for: key), turn.id == turnID, !turn.promptAcked else { return }
        let stderrHint = self.daemon(for: key)?.stderrBuffer.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let baseMsg = AppLanguage.text("Pi 内核响应超时，已自动重置连接", en: "Pi RPC prompt acknowledgement timed out")
        let msg = stderrHint.isEmpty ? baseMsg : "\(baseMsg) (\(String(stderrHint.prefix(200))))"
        self.terminateDaemon(key: key, expectedDaemonID: daemonID, reason: msg)
        self.finishTurn(key: key, expectedTurnID: turnID, error: AIError.http(status: 504, message: msg))
    }
    
    
    private func handleToolTimeout(key: PiDaemonKey, turnID: UUID, toolCallID: String, toolName: String) {
        guard var turn = self.turn(for: key), turn.id == turnID else { return }
        guard let startedAt = turn.toolStartedAt.removeValue(forKey: toolCallID) else { return }
        turn.toolTimeoutTasks.removeValue(forKey: toolCallID)?.cancel()
        
        let elapsedMs = max(1, Int((Date().timeIntervalSince(startedAt) * 1000.0).rounded()))
        let timeoutDetail = AppLanguage.text("工具执行超时，已自动终止", en: "Tool timed out and was aborted")
        if let idx = turn.steps.firstIndex(where: { $0.id == toolCallID }) {
            turn.steps[idx].status = "error"
            turn.steps[idx].durationMs = elapsedMs
            turn.steps[idx].detail = [timeoutDetail]
        }
        let label = PiToolDisplayMeta.label(for: toolName)
        let msg = AppLanguage.text("工具「\(label)」执行超时，已自动中断并解除会话锁定", en: "Tool '\(label)' timed out and was aborted")
        turn.errorMessage = msg
        self.setTurn(turn, for: key)
        
        let onEvent = turn.onEvent
        Task { @MainActor in
            onEvent(.toolEnd(id: toolCallID, name: toolName, isError: true, durationMs: elapsedMs, outputPreview: timeoutDetail))
            onEvent(.error(msg))
        }
        
        // Abort & recycle wedged daemon so the key is immediately ready for the next message
        self.terminateDaemon(key: key, expectedDaemonID: turn.daemonID, reason: msg)
        self.finishTurn(key: key, expectedTurnID: turnID, error: AIError.http(status: 504, message: msg))
    }
    
    
    private func checkTurnWatchdog(
        key: PiDaemonKey,
        turnID: UUID,
        daemonID: UUID,
        idleTimeoutSec: Double,
        maxTurnSec: Double
    ) -> Bool {
        guard let turn = self.turn(for: key), turn.id == turnID else { return false }
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let totalElapsed = Date().timeIntervalSince(turn.startedAt)
        
        if totalElapsed >= maxTurnSec {
            let msg = AppLanguage.text("本轮推理总耗时超过上限，已自动中止", en: "Turn exceeded maximum duration and was aborted")
            self.terminateDaemon(key: key, expectedDaemonID: daemonID, reason: msg)
            self.finishTurn(key: key, expectedTurnID: turnID, error: AIError.http(status: 504, message: msg))
            return false
        }
        
        // While a tool is running, the per-tool watchdog handles its timeout; otherwise enforce idle timeout
        if turn.toolStartedAt.isEmpty, (nowUptime - turn.lastActivityUptime) >= idleTimeoutSec {
            let msg = AppLanguage.text("模型长时间无响应，已自动释放会话", en: "Model stream stalled; released session")
            self.terminateDaemon(key: key, expectedDaemonID: daemonID, reason: msg)
            self.finishTurn(key: key, expectedTurnID: turnID, error: AIError.http(status: 504, message: msg))
            return false
        }
        return true
    }
    
    
    // MARK: - Daemon Lifecycle
    
    private func ensureDaemon(for request: PiRPCTurnRequest, key: PiDaemonKey) throws -> ChannelDaemon {
        let safeCWD = Self.safeWorkingDirectory(
            preferred: request.workingDirectoryURL,
            agentDirectoryURL: request.agentDirectoryURL
        )
        if let existing = self.daemon(for: key) {
            let sameCWD = existing.workingDirectoryURL.standardizedFileURL == safeCWD.standardizedFileURL
            let sameDialect = existing.dialect == request.dialect
            if existing.process.isRunning, existing.workspaceConfigStamp == request.workspaceConfigStamp, sameCWD, sameDialect {
                return existing
            }
            self.terminateDaemon(
                key: key,
                expectedDaemonID: existing.id,
                reason: "配置或工作目录已更新，正在重启 Pi 内核"
            )
        }
        let daemon = try self.spawnDaemon(for: request, key: key, workingDirectoryURL: safeCWD)
        // Register before the pipes start pumping so no early frame is dropped by the key guard.
        self.setDaemon(daemon, for: key)
        self.attachDaemonStreams(daemon: daemon, key: key)
        return daemon
    }
    
    
    /// Launches one harness process for `key`. Slot `0` keeps the channel's original session directory and
    /// system-prompt file names; slots `>= 1` get their own so concurrent turns never clobber each other.
    private func spawnDaemon(
        for request: PiRPCTurnRequest,
        key: PiDaemonKey,
        workingDirectoryURL safeCWD: URL
    ) throws -> ChannelDaemon {
        let fm = FileManager.default
        let runtimeDir = request.agentDirectoryURL.appending(path: "runtime", directoryHint: .isDirectory)
        let sessionDir = request.agentDirectoryURL
            .appending(path: "sessions", directoryHint: .isDirectory)
            .appending(path: "rpc-\(key.fileStem)", directoryHint: .isDirectory)
        let extensionURL = request.agentDirectoryURL
            .appending(path: "extensions", directoryHint: .isDirectory)
            .appending(path: PiCotToolsExtension.filename)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        
        let systemPromptFile = runtimeDir.appending(path: "\(key.fileStem)-system.md")
        try Data(request.systemPrompt.utf8).write(to: systemPromptFile, options: .atomic)
        
        let args = request.dialect.launchArguments(
            extensionPath: extensionURL.path(percentEncoded: false),
            providerID: request.providerID,
            modelID: request.modelID,
            sessionDirectoryPath: sessionDir.path(percentEncoded: false),
            systemPromptFilePath: systemPromptFile.path(percentEncoded: false),
            allowsBuiltinTools: key.channel.allowsBuiltinTools,
            // Only the butler channel ever escalates a dialog into the host's Needs-you queue.
            allowsHostDialogs: key.channel == .butler,
            // Approvals are answerable only where a user is watching: the butler's own main turn. Slot daemons
            // (meeting fan-out, automations, delegated workers) keep running unapproved and deny any stray prompt.
            asksToolApproval: key.channel == .butler && key.isMain,
            thinkingLevel: Self.normalizedPiThinkingLevel(request.thinkingLevel)
        )

        let process = Process()
        process.executableURL = URL(filePath: request.binaryPath)
        process.arguments = args
        process.currentDirectoryURL = safeCWD
        var env = PiKernelManager.augmentedRuntimeEnvironment(
            binaryPath: request.binaryPath,
            agentDirectoryPath: request.agentDirectoryURL.path(percentEncoded: false),
            databasePath: request.databasePath
        )
        env["COT_DYNAMIC_SYSTEM_PROMPT_FILE"] = systemPromptFile.path(percentEncoded: false)
        env["COT_CHANNEL"] = key.channel.rawValue
        process.environment = env
        
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        
        try process.run()
        
        let daemon = ChannelDaemon(
            channel: key.channel,
            dialect: request.dialect,
            slot: key.slot,
            process: process,
            stdinHandle: stdinPipe.fileHandleForWriting,
            stdoutHandle: stdoutPipe.fileHandleForReading,
            stderrHandle: stderrPipe.fileHandleForReading,
            systemPromptFileURL: systemPromptFile,
            workingDirectoryURL: safeCWD,
            workspaceConfigStamp: request.workspaceConfigStamp,
            providerID: request.providerID,
            modelID: request.modelID
        )
        daemon.currentThinkingLevel = Self.normalizedPiThinkingLevel(request.thinkingLevel)
        return daemon
    }
    
    
    /// Wires the event-driven stdout/stderr pumps of one daemon and routes its frames by daemon key: the main
    /// daemon keeps the pi-shaped decoder, an opt-in slot daemon gets the slot frame path.
    private func attachDaemonStreams(daemon: ChannelDaemon, key: PiDaemonKey) {
        let daemonID = daemon.id
        let outHandle = daemon.stdoutHandle
        let errHandle = daemon.stderrHandle
        
        let (stdoutStream, stdoutContinuation) = AsyncStream<Data>.makeStream()
        let (stderrStream, stderrContinuation) = AsyncStream<Data>.makeStream()
        
        // Event-driven pipe streaming via `readabilityHandler` + `availableData`.
        // CRITICAL: Never use `FileHandle.read(upToCount: N)` on a persistent RPC pipe because
        // Foundation loops until N bytes OR EOF arrive, which permanently deadlocks short JSONL
        // responses (`prompt` ack, `new_session`, `set_model`, `agent_settled`) when stdout stays open.
        outHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                stdoutContinuation.finish()
            } else {
                stdoutContinuation.yield(data)
            }
        }
        errHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                stderrContinuation.finish()
            } else {
                stderrContinuation.yield(data)
            }
        }
        daemon.finishStreams = {
            outHandle.readabilityHandler = nil
            errHandle.readabilityHandler = nil
            stdoutContinuation.finish()
            stderrContinuation.finish()
        }
        
        daemon.stderrTask = Task.detached(priority: .utility) { [weak self] in
            for await chunk in stderrStream {
                if let text = String(data: chunk, encoding: .utf8), !text.isEmpty {
                    await self?.appendStderr(key: key, daemonID: daemonID, text: text)
                }
            }
        }
        
        daemon.stdoutTask = Task.detached(priority: .userInitiated) { [weak self] in
            var buffer = Data()
            for await chunk in stdoutStream {
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    var lineData = buffer.subdata(in: 0..<nl)
                    buffer.removeSubrange(0...nl)
                    if lineData.last == 0x0D { lineData.removeLast() }
                    guard !lineData.isEmpty,
                          let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
                    else { continue }
                    // Oversized frames arrive as `rpc_chunk` slices; only the reassembled frame is decoded.
                    guard let frame = await self?.reassembledFrame(key: key, daemonID: daemonID, json: obj) else { continue }
                    // Dialect-only frames (omp `ready` / settle signals) never reach the pi-shaped decoder.
                    if await self?.handleDialectFrame(key: key, daemonID: daemonID, json: frame) == true { continue }
                    if key.isMain {
                        await self?.handleIncomingJSON(channel: key.channel, daemonID: daemonID, json: frame)
                    } else {
                        await self?.handleSlotFrame(key: key, daemonID: daemonID, json: frame)
                    }
                }
            }
            await self?.handleDaemonEOF(key: key, daemonID: daemonID)
        }
    }
    
    
    private func terminateDaemon(key: PiDaemonKey, expectedDaemonID: UUID?, reason: String) {
        // Recycling one key releases only its own dialogs: a slot must never close the channel's other questions.
        self.cancelPendingExtensionUI(for: key)
        if let expectedDaemonID, let current = self.daemon(for: key), current.id != expectedDaemonID {
            return
        }
        if let daemon = self.removeDaemon(for: key) {
            self.idleReclaimTasks.removeValue(forKey: key)?.cancel()
            self.lastDaemonActivityUptime.removeValue(forKey: key)
            daemon.finishStreams?()
            daemon.finishStreams = nil
            daemon.stdoutTask?.cancel()
            daemon.stderrTask?.cancel()
            try? daemon.stdinHandle.close()
            let proc = daemon.process
            if proc.isRunning {
                proc.terminate()
                let pid = proc.processIdentifier
                Task.detached(priority: .utility) {
                    try? await Task.sleep(for: .milliseconds(900))
                    if proc.isRunning && pid > 0 {
                        kill(pid, SIGKILL)
                    }
                }
            }
            self.failPendingResponses(key: key, daemonID: daemon.id, reason: reason)
            self.clearPromptCommands(key: key, daemonID: daemon.id)
            if let active = self.turn(for: key), active.daemonID == daemon.id {
                self.finishTurn(key: key, expectedTurnID: active.id, error: AIError.http(status: 502, message: reason))
            }
        } else if expectedDaemonID == nil, let active = self.turn(for: key) {
            self.finishTurn(key: key, expectedTurnID: active.id, error: AIError.http(status: 502, message: reason))
        }
    }
    
    
    private func appendStderr(key: PiDaemonKey, daemonID: UUID, text: String) {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return }
        daemon.stderrBuffer += text
        if daemon.stderrBuffer.count > 4000 {
            daemon.stderrBuffer = String(daemon.stderrBuffer.suffix(3000))
        }
    }
    
    
    private func handleDaemonEOF(key: PiDaemonKey, daemonID: UUID) {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else {
            // Late EOF from an already-replaced daemon — ignore so we never disrupt a fresh daemon!
            return
        }
        let stderrText = daemon.stderrBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.cancelPendingExtensionUI(for: key)
        self.removeDaemon(for: key)
        self.idleReclaimTasks.removeValue(forKey: key)?.cancel()
        self.lastDaemonActivityUptime.removeValue(forKey: key)
        let message = stderrText.isEmpty
            ? AppLanguage.text("Pi 内核进程意外退出", en: "Pi RPC process exited unexpectedly")
            : "Pi 内核退出：\(String(stderrText.prefix(240)))"
        self.failPendingResponses(key: key, daemonID: daemonID, reason: message)
        self.clearPromptCommands(key: key, daemonID: daemonID)
        if let active = self.turn(for: key), active.daemonID == daemonID {
            self.finishTurn(key: key, expectedTurnID: active.id, error: AIError.http(status: 502, message: message))
        }
    }
    
    
    private func failPendingResponses(key: PiDaemonKey, daemonID: UUID, reason: String) {
        let matchingKeys = self.pendingResponses.compactMap { id, entry -> String? in
            (entry.key == key && entry.daemonID == daemonID) ? id : nil
        }
        for id in matchingKeys {
            if let entry = self.pendingResponses.removeValue(forKey: id) {
                entry.timeoutTask?.cancel()
                entry.continuation.resume(throwing: AIError.http(status: 502, message: reason))
            }
        }
    }
    
    
    private func clearPromptCommands(key: PiDaemonKey, turnID: UUID? = nil, daemonID: UUID? = nil) {
        let ids = self.promptCommands.compactMap { id, meta -> String? in
            guard meta.key == key else { return nil }
            if let turnID, meta.turnID != turnID { return nil }
            if let daemonID, meta.daemonID != daemonID { return nil }
            return id
        }
        for id in ids {
            self.promptCommands.removeValue(forKey: id)
        }
    }
    
    
    // MARK: - Idle Reclaim
    
    /// Whether a channel currently keeps a live warm daemon (diagnostic surface for the idle reaper).
    func hasWarmDaemon(channel: PiAgentChannel) -> Bool {
        self.daemons[channel]?.process.isRunning == true
    }
    
    
    /// Whether one opt-in slot currently keeps a live warm daemon.
    func hasWarmDaemon(channel: PiAgentChannel, slot: Int) -> Bool {
        self.daemon(for: PiDaemonKey(channel: channel, slot: slot))?.process.isRunning == true
    }
    
    
    /// Stamps the daemon key busy and cancels its armed reclaim timer: a new turn, an in-flight command, or a
    /// blocking question all mean the daemon must stay alive.
    private func markDaemonBusy(_ key: PiDaemonKey) {
        self.lastDaemonActivityUptime[key] = ProcessInfo.processInfo.systemUptime
        self.idleReclaimTasks.removeValue(forKey: key)?.cancel()
    }
    
    
    /// Stamps the daemon key quiet and arms its single one-shot reclaim timer.
    private func markDaemonQuiet(_ key: PiDaemonKey) {
        self.lastDaemonActivityUptime[key] = ProcessInfo.processInfo.systemUptime
        self.armIdleReclaimTimer(for: key, delaySeconds: self.timeoutPolicy.idleReclaimSeconds)
    }
    
    
    /// Arms (replacing any previous) the one-shot reclaim timer of a daemon key. One `Task.sleep`, no resident poll.
    private func armIdleReclaimTimer(for key: PiDaemonKey, delaySeconds: Double) {
        self.idleReclaimTasks.removeValue(forKey: key)?.cancel()
        guard let daemonID = self.daemon(for: key)?.id else { return }
        self.idleReclaimTasks[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, delaySeconds)))
            guard !Task.isCancelled else { return }
            await self?.reclaimIdleDaemonIfEligible(key: key, daemonID: daemonID)
        }
    }
    
    
    /// Fires once per armed timer: evaluates the pure rule against the live state of that daemon key and either
    /// reclaims through `terminateDaemon` or re-arms only the remaining quiet window. Keys are timed separately,
    /// so a busy sibling slot can never be reclaimed by another key's timer.
    private func reclaimIdleDaemonIfEligible(key: PiDaemonKey, daemonID: UUID) {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let snapshot = PiDaemonIdleReclaim.Snapshot(
            idleSeconds: max(0, now - (self.lastDaemonActivityUptime[key] ?? now)),
            isDaemonRunning: daemon.process.isRunning,
            hasInFlightTurn: self.turn(for: key) != nil || daemon.isRunningTurn,
            // A blocking question keeps its own daemon alive; every other key is judged on its own state.
            hasPendingExtensionUI: self.pendingExtensionUI.values.contains { $0.key == key },
            hasPendingResponses: self.pendingResponses.values.contains { $0.key == key }
        )
        if PiDaemonIdleReclaim.shouldReclaim(snapshot, idleThresholdSeconds: self.timeoutPolicy.idleReclaimSeconds) {
            self.terminateDaemon(
                key: key,
                expectedDaemonID: daemonID,
                reason: AppLanguage.text("内核空闲超时，已回收", en: "Reclaimed idle Pi daemon")
            )
            return
        }
        // In-flight work re-arms at its own end; a quiet key only waits out the remaining window.
        guard snapshot.isDaemonRunning, !snapshot.hasInFlightWork else { return }
        let remaining = self.timeoutPolicy.idleReclaimSeconds - snapshot.idleSeconds
        self.armIdleReclaimTimer(
            for: key,
            delaySeconds: max(PiDaemonIdleReclaim.minimumRecheckSeconds, remaining)
        )
    }
    
    
    // MARK: - JSONL Command / Response Framing
    
    private func makeCommandID(prefix: String) -> String {
        let seq = self.nextCommandSeq
        self.nextCommandSeq += 1
        return "\(prefix)-\(seq)"
    }
    
    
    private func writeJSONLine(_ obj: [String: Any], to handle: FileHandle) throws {
        var data = try JSONSerialization.data(withJSONObject: obj, options: [])
        data.append(0x0A)
        try handle.write(contentsOf: data)
    }
    
    
    private func sendCommand(
        to daemon: ChannelDaemon,
        payload: [String: Any],
        timeoutSec: Double
    ) async throws -> [String: Any] {
        let key = daemon.key
        self.markDaemonBusy(key)
        defer { self.markDaemonQuiet(key) }

        if daemon.dialect.requiresReadyHandshake {
            try await self.awaitHarnessReady(daemon: daemon)
        }
        let id = self.makeCommandID(prefix: "cmd")
        var full = payload
        full["id"] = id
        let daemonID = daemon.id
        
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(timeoutSec))
                    guard !Task.isCancelled else { return }
                    await self?.timeoutPendingResponse(id: id)
                }
                self.pendingResponses[id] = PendingResponseEntry(
                    key: key,
                    daemonID: daemonID,
                    continuation: continuation,
                    timeoutTask: timeoutTask
                )
                do {
                    try self.writeJSONLine(full, to: daemon.stdinHandle)
                } catch {
                    if let removed = self.pendingResponses.removeValue(forKey: id) {
                        removed.timeoutTask?.cancel()
                        removed.continuation.resume(throwing: error)
                    }
                    return
                }
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelPendingResponse(id: id)
            }
        }
    }
    
    
    private func timeoutPendingResponse(id: String) {
        if let entry = self.pendingResponses.removeValue(forKey: id) {
            entry.timeoutTask?.cancel()
            entry.continuation.resume(throwing: AIError.http(status: 504, message: "Pi RPC command timed out"))
        }
    }
    
    
    private func cancelPendingResponse(id: String) {
        if let entry = self.pendingResponses.removeValue(forKey: id) {
            entry.timeoutTask?.cancel()
            entry.continuation.resume(throwing: CancellationError())
        }
    }
    
    
    // MARK: - Extension UI Dialogs (Needs you)

    /// Routes a blocking dialog of one daemon key: an `ask_user` dialog on the butler channel becomes a host
    /// question in the shared Needs-you queue, anything else is cancelled headlessly as before.
    private func handleExtensionUIDialog(
        key: PiDaemonKey,
        daemon: ChannelDaemon,
        requestID: String,
        method: String,
        json: [String: Any]
    ) {
        let title = (json["title"] as? String) ?? ""
        let options = (json["options"] as? [String]) ?? []
        let isApproval = daemon.dialect.isToolApprovalDialog(title: title, options: options)
        // A tool-approval prompt shares this channel with questions. Only the channel's main daemon has a user
        // watching it, so an approval there becomes an answerable card; every other daemon (meeting slots,
        // unattended automation / delegation rounds) still denies it outright rather than blocking on nobody.
        if isApproval, !(key.channel == .butler && key.isMain) {
            self.writeExtensionUICancel(requestID: requestID, to: daemon)
            return
        }
        guard key.channel == .butler, var turn = self.turn(for: key), turn.daemonID == daemon.id else {
            self.writeExtensionUICancel(requestID: requestID, to: daemon)
            return
        }
        if !isApproval {
            let attributed = turn.inFlightAskUser.first { $0.value == title } ?? turn.inFlightAskUser.first
            guard attributed != nil else {
                self.writeExtensionUICancel(requestID: requestID, to: daemon)
                return
            }
        }
        turn.lastActivityUptime = ProcessInfo.processInfo.systemUptime
        self.setTurn(turn, for: key)
        let hostRequestID = key.needsYouRequestID(requestID)
        self.pendingExtensionUI[hostRequestID] = PendingExtensionUIEntry(
            key: key,
            daemonID: daemon.id,
            daemonRequestID: requestID,
            onEvent: turn.onEvent
        )

        let request = PiExtensionUIRequest(
            id: hostRequestID,
            channel: key.channel,
            method: method,
            question: title,
            options: options,
            placeholder: json["placeholder"] as? String,
            message: json["message"] as? String,
            createdAtMs: Date().timeIntervalSince1970 * 1000,
            isToolApproval: isApproval
        )
        let onEvent = turn.onEvent
        Task { @MainActor in onEvent(.needsYou(request)) }
    }


    private func writeExtensionUICancel(requestID: String, to daemon: ChannelDaemon) {
        let reply: [String: Any] = [
            "type": "extension_ui_response",
            "id": requestID,
            "cancelled": true,
        ]
        try? self.writeJSONLine(reply, to: daemon.stdinHandle)
    }


    /// Answers one pending dialog. Returns `false` when the request is unknown or its daemon is gone,
    /// which lets the host mark the card as no longer answerable.
    func respondToExtensionUI(
        requestID: String,
        value: String? = nil,
        confirmed: Bool? = nil,
        cancelled: Bool = false
    ) -> Bool {
        guard let pending = self.pendingExtensionUI.removeValue(forKey: requestID),
              let daemon = self.daemon(for: pending.key),
              daemon.id == pending.daemonID,
              daemon.process.isRunning
        else { return false }

        var reply: [String: Any] = ["type": "extension_ui_response", "id": pending.daemonRequestID]
        if cancelled {
            reply["cancelled"] = true
        } else if let confirmed {
            reply["confirmed"] = confirmed
        } else {
            reply["value"] = value ?? ""
        }
        try? self.writeJSONLine(reply, to: daemon.stdinHandle)
        return true
    }


    /// Releases every pending dialog owned by one daemon key; sibling keys keep theirs, and `abort` alone never
    /// unblocks a blocked tool call.
    private func cancelPendingExtensionUI(for key: PiDaemonKey) {
        let ids = self.pendingExtensionUI.compactMap { id, entry in entry.key == key ? id : nil }
        guard !ids.isEmpty else { return }
        var closedEvents: [(String, @MainActor @Sendable (PiAgentStreamEvent) -> Void)] = []
        for id in ids {
            guard let pending = self.pendingExtensionUI.removeValue(forKey: id) else { continue }
            if let daemon = self.daemon(for: pending.key), daemon.id == pending.daemonID, daemon.process.isRunning {
                self.writeExtensionUICancel(requestID: pending.daemonRequestID, to: daemon)
            }
            closedEvents.append((id, pending.onEvent))
        }
        for (id, onEvent) in closedEvents {
            Task { @MainActor in onEvent(.needsYouClosed(id: id)) }
        }
    }


    // MARK: - Harness Dialect Bypass (omp)

    /// Waits until a family that requires a startup handshake has emitted its `ready` frame.
    private func awaitHarnessReady(daemon: ChannelDaemon, timeoutSec: Double = 20) async throws {
        let key = daemon.key
        let daemonID = daemon.id
        let deadline = ProcessInfo.processInfo.systemUptime + timeoutSec
        while ProcessInfo.processInfo.systemUptime < deadline {
            guard let current = self.daemon(for: key), current.id == daemonID else {
                throw AIError.http(
                    status: 502,
                    message: AppLanguage.text("内核在启动握手完成前退出", en: "Harness exited before the ready handshake")
                )
            }
            if current.isReady { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        let stderrHint = self.daemon(for: key)?.stderrBuffer.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = AppLanguage.text("内核启动握手超时", en: "Harness ready handshake timed out")
        let message = stderrHint.isEmpty ? base : "\(base) (\(String(stderrHint.prefix(200))))"
        self.terminateDaemon(key: key, expectedDaemonID: daemonID, reason: message)
        throw AIError.http(status: 504, message: message)
    }


    /// Consumes frames that exist only in the omp dialect so the pi-shaped decoder keeps decoding its subset
    /// (`response`, `message_*`, `tool_execution_*`) without a single change.
    /// Returns `true` when the frame was consumed here and must not reach the turn decoder.
    private func handleDialectFrame(key: PiDaemonKey, daemonID: UUID, json: [String: Any]) -> Bool {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID, daemon.dialect == .omp else { return false }
        guard let eventType = json["type"] as? String else { return false }

        switch eventType {
            case "ready":
                daemon.isReady = true
                daemon.supportedProtocolVersions = (json["supportedProtocolVersions"] as? [Int]) ?? []
                daemon.maxFrameBytes = json["maxFrameBytes"] as? Int
                daemon.maxReassembledFrameBytes = json["maxReassembledFrameBytes"] as? Int
                return true

            case "available_commands_update", "thinking_level_changed", "rpc_chunk":
                // Command-catalog push, thinking-level echo, and chunk frames that reached this point without
                // going through the reassembler are not decoded in this cut.
                return true

            case PiSubagentFrame.lifecycleEventName, PiSubagentFrame.progressEventName, PiSubagentFrame.sessionEventName:
                self.handleSubagentFrame(key: key, daemonID: daemonID, json: json)
                return true

            case PiRPCTransport.frameErrorEventName:
                // The daemon could not fit a frame into the transport; failing the turn is the only way not to
                // continue a run whose content was dropped on the floor.
                self.handleDialectFrameError(key: key, daemonID: daemonID, json: json)
                return true

            case "extension_ui_request":
                // omp resolves an aborted or timed-out dialog itself and reports it as a `cancel` notice naming
                // the dialog it dropped; every other method keeps flowing to the shared dialog handler.
                guard (json["method"] as? String) == "cancel" else { return false }
                self.handleDialectDialogCancel(key: key, daemonID: daemonID, targetID: json["targetId"] as? String)
                return true

            case "agent_end":
                // omp reports `isTerminal` instead of pi's `willRetry`; `prompt_result` settles the turn.
                if (json["isTerminal"] as? Bool) == true,
                   var turn = self.turn(for: key), turn.daemonID == daemonID
                {
                    turn.settleFallbackTask?.cancel()
                    let turnID = turn.id
                    turn.settleFallbackTask = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(1500))
                        guard !Task.isCancelled else { return }
                        await self?.completeTurn(key: key, expectedTurnID: turnID)
                    }
                    self.setTurn(turn, for: key)
                }
                return true

            case "prompt_result":
                self.handleDialectPromptResult(key: key, daemonID: daemonID, json: json)
                return true

            case "session_settled":
                daemon.isRunningTurn = false
                if let turn = self.turn(for: key), turn.daemonID == daemonID {
                    self.completeTurn(key: key, expectedTurnID: turn.id)
                }
                return true

            case "response":
                guard (json["command"] as? String) == "prompt" else { return false }
                self.handleResponseFrame(key: key, json: json)
                if (json["success"] as? Bool) == true,
                   ((json["data"] as? [String: Any])?["agentInvoked"] as? Bool) == false,
                   let turn = self.turn(for: key), turn.daemonID == daemonID
                {
                    // The prompt completed locally, so no `prompt_result` follows.
                    self.completeTurn(key: key, expectedTurnID: turn.id, allowEmptyText: true)
                }
                return true

            default:
                return false
        }
    }


    /// Settles the turn of one daemon key from an omp `prompt_result` frame.
    private func handleDialectPromptResult(key: PiDaemonKey, daemonID: UUID, json: [String: Any]) {
        guard let turn = self.turn(for: key), turn.daemonID == daemonID else { return }
        if (json["status"] as? String) == "error" {
            let detail = Self.dialectFailureText(json["error"])
                ?? AppLanguage.text("omp 提示执行失败", en: "omp prompt failed")
            self.finishTurn(key: key, expectedTurnID: turn.id, error: AIError.http(status: 502, message: detail))
            return
        }
        let allowEmptyText = (json["agentInvoked"] as? Bool) == false
        self.completeTurn(key: key, expectedTurnID: turn.id, allowEmptyText: allowEmptyText)
    }


    /// Extracts a readable failure detail from a dialect frame payload.
    private nonisolated static func dialectFailureText(_ raw: Any?) -> String? {
        if let text = raw as? String, !text.isEmpty { return text }
        if let dict = raw as? [String: Any] {
            for key in ["message", "errorMessage", "error", "detail"] {
                if let text = dict[key] as? String, !text.isEmpty { return text }
            }
        }
        return nil
    }


    /// Closes the host question of a dialog the harness dropped on its own (omp `cancel` notice). No reply is
    /// written: the harness already resolved that dialog, and an answer for an unknown id is ignored anyway.
    private func handleDialectDialogCancel(key: PiDaemonKey, daemonID: UUID, targetID: String?) {
        guard let targetID else { return }
        let hostID = key.needsYouRequestID(targetID)
        guard let pending = self.pendingExtensionUI.removeValue(forKey: hostID),
              pending.key == key,
              pending.daemonID == daemonID
        else { return }
        let onEvent = pending.onEvent
        Task { @MainActor in onEvent(.needsYouClosed(id: hostID)) }
    }


    /// Maps one subagent frame onto the existing stream events of the turn that owns this daemon, so the host
    /// sees a subagent start, progress, and finish as tool steps. Frames without an in-flight turn are dropped.
    private func handleSubagentFrame(key: PiDaemonKey, daemonID: UUID, json: [String: Any]) {
        guard let turn = self.turn(for: key), turn.daemonID == daemonID else { return }
        let nowMs = Date().timeIntervalSince1970 * 1000
        guard let event = PiSubagentFrame.streamEvent(frame: json, nowMs: nowMs) else { return }
        if let payload = json["payload"] as? [String: Any], let snapshot = PiSubagentControl.snapshot(fromFramePayload: payload) {
            self.recordSubagentSnapshot(snapshot, key: key, daemonID: daemonID)
        }
        let onEvent = turn.onEvent
        Task { @MainActor in onEvent(event) }
    }


    /// Keeps the per-daemon subagent list the `cot-tools.ts` marker file exposes, so a tool can see ids and
    /// statuses without asking the host over a channel it does not have.
    private func recordSubagentSnapshot(_ snapshot: PiSubagentControl.Snapshot, key: PiDaemonKey, daemonID: UUID) {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return }
        var list = self.subagentSnapshots[key] ?? [:]
        list[snapshot.id] = snapshot
        self.subagentSnapshots[key] = list
        let ordered = list.values.sorted { $0.id < $1.id }
        let url = PiSubagentMarkers.listURL(systemPromptFileURL: daemon.systemPromptFileURL, key: key)
        try? Data(PiSubagentMarkers.listJSON(ordered).utf8).write(to: url, options: .atomic)
    }


    /// Fails the turn of one daemon key when omp reports that a frame did not fit into the transport.
    private func handleDialectFrameError(key: PiDaemonKey, daemonID: UUID, json: [String: Any]) {
        guard let turn = self.turn(for: key), turn.daemonID == daemonID else { return }
        let detail = Self.dialectFailureText(json["error"])
            ?? AppLanguage.text("omp 帧超出传输上限", en: "omp frame exceeded the transport limit")
        self.finishTurn(key: key, expectedTurnID: turn.id, error: AIError.http(status: 502, message: detail))
    }


    /// Feeds one stdout frame through this daemon's chunk reassembler. Returns the frame the read loop should
    /// decode (`nil` when the input was a chunk frame that was buffered or dropped as malformed).
    private func reassembledFrame(key: PiDaemonKey, daemonID: UUID, json: [String: Any]) -> [String: Any]? {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return json }
        switch daemon.chunkReassembler.consume(json) {
            case .notChunk:
                return json
            case .incomplete:
                return nil
            case .frame(let reassembled):
                return reassembled
            case .invalid:
                // A malformed sequence cannot be rebuilt; it is dropped rather than decoded as a partial frame.
                return nil
        }
    }


    /// Brings one daemon onto this family's optional wire features after the handshake: chunked transport when
    /// `ready` advertised it, and subagent frame forwarding. Both are best-effort — a daemon that refuses them
    /// keeps running with today's behavior instead of failing the turn.
    private func bootstrapDialect(daemon: ChannelDaemon) async {
        guard daemon.dialect.requiresReadyHandshake else { return }
        try? await self.awaitHarnessReady(daemon: daemon)
        guard let current = self.daemon(for: daemon.key), current.id == daemon.id else { return }
        if let command = current.dialect.protocolNegotiationCommand,
           current.negotiatedProtocolVersion == nil,
           let version = PiRPCTransport.negotiatedVersion(
               supportedProtocolVersions: current.supportedProtocolVersions,
               maxFrameBytes: current.maxFrameBytes,
               maxReassembledFrameBytes: current.maxReassembledFrameBytes
           )
        {
            let resp = try? await self.sendCommand(
                to: current,
                payload: ["type": command, "protocolVersion": version],
                timeoutSec: 5
            )
            if (resp?["success"] as? Bool) == true {
                current.negotiatedProtocolVersion = version
            }
        }
        guard let level = current.dialect.subagentSubscriptionLevel, current.subagentSubscriptionLevel == nil else { return }
        let resp = try? await self.sendCommand(
            to: current,
            payload: ["type": PiSubagentFrame.subscriptionCommandName, "level": level],
            timeoutSec: 5
        )
        if (resp?["success"] as? Bool) == true {
            current.subagentSubscriptionLevel = level
        }
    }


    /// Decodes one frame of the channel's main daemon. Blocking `ask_user` dialogs become host questions here;
    /// every other frame is shared with the slot path through `decodeTurnEvent`.
    private func handleIncomingJSON(channel: PiAgentChannel, daemonID: UUID, json: [String: Any]) {
        let key = PiDaemonKey.main(channel)
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return }
        guard let eventType = json["type"] as? String else { return }
        
        // Blocking extension-UI dialogs: `ask_user` becomes a host question, anything else stays headless.
        if eventType == "extension_ui_request",
           let reqID = json["id"] as? String,
           let method = json["method"] as? String,
           ["select", "confirm", "input", "editor"].contains(method)
        {
            self.handleExtensionUIDialog(key: key, daemon: daemon, requestID: reqID, method: method, json: json)
            return
        }
        
        if eventType == "response", json["id"] as? String != nil {
            self.handleResponseFrame(key: key, json: json)
            return
        }
        
        // Even if the Swift caller already cancelled/released the turn, keep `daemon.isRunningTurn` accurate on settle
        if eventType == "agent_settled" {
            daemon.isRunningTurn = false
        }
        
        guard var turn = self.turn(for: key), turn.daemonID == daemonID else { return }
        turn.lastActivityUptime = ProcessInfo.processInfo.systemUptime
        let onEvent = turn.onEvent
        let turnID = turn.id
        self.decodeTurnEvent(key: key, turn: &turn, turnID: turnID, onEvent: onEvent, eventType: eventType, json: json)
    }
    
    
    /// Decodes one frame of an opt-in slot daemon. Blocking dialogs follow the same escalation rule as the main
    /// daemon (`ask_user` on the butler channel → host question, slot-qualified id), so a slot turn joins the one
    /// shared Needs-you queue without ever touching another key's questions.
    private func handleSlotFrame(key: PiDaemonKey, daemonID: UUID, json: [String: Any]) {
        guard let daemon = self.daemon(for: key), daemon.id == daemonID else { return }
        guard let eventType = json["type"] as? String else { return }
        
        if eventType == "extension_ui_request",
           let reqID = json["id"] as? String,
           let method = json["method"] as? String,
           ["select", "confirm", "input", "editor"].contains(method)
        {
            self.handleExtensionUIDialog(key: key, daemon: daemon, requestID: reqID, method: method, json: json)
            return
        }
        
        if eventType == "response", json["id"] as? String != nil {
            self.handleResponseFrame(key: key, json: json)
            return
        }
        
        if eventType == "agent_settled" {
            daemon.isRunningTurn = false
        }
        
        guard var turn = self.turn(for: key), turn.daemonID == daemonID else { return }
        turn.lastActivityUptime = ProcessInfo.processInfo.systemUptime
        let onEvent = turn.onEvent
        let turnID = turn.id
        self.decodeTurnEvent(key: key, turn: &turn, turnID: turnID, onEvent: onEvent, eventType: eventType, json: json)
    }
    
    
    /// Resolves a command response by id: a pending command continuation first, then the `prompt` acknowledgement
    /// of the turn that submitted it. Every entry carries its own daemon key, so a response can only ever settle
    /// the caller that wrote the command to that daemon.
    private func handleResponseFrame(key: PiDaemonKey, json: [String: Any]) {
        guard let id = json["id"] as? String else { return }
        if let entry = self.pendingResponses[id] {
            guard entry.key == key else { return }
            self.pendingResponses.removeValue(forKey: id)
            entry.timeoutTask?.cancel()
            entry.continuation.resume(returning: json)
            return
        }
        guard let meta = self.promptCommands[id], meta.key == key else { return }
        self.promptCommands.removeValue(forKey: id)
        guard var turn = self.turn(for: meta.key), turn.id == meta.turnID else { return }
        turn.promptAcked = true
        turn.promptAckTask?.cancel()
        turn.promptAckTask = nil
        turn.lastActivityUptime = ProcessInfo.processInfo.systemUptime
        self.setTurn(turn, for: meta.key)
        
        if (json["success"] as? Bool) == false {
            let err = (json["error"] as? String) ?? "Pi prompt rejected"
            self.finishTurn(key: meta.key, expectedTurnID: meta.turnID, error: AIError.http(status: 502, message: err))
            return
        }
        let disposition = ((json["data"] as? [String: Any])?["disposition"] as? String)
            ?? (json["disposition"] as? String)
        if disposition == "handled" {
            self.completeTurn(key: meta.key, expectedTurnID: meta.turnID, allowEmptyText: true)
        }
    }
    
    
    /// Routes one streaming frame to its focused decoder. Every helper writes the mutated turn back to its own
    /// daemon key at exactly the point the single-daemon decoder did.
    private func decodeTurnEvent(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        turnID: UUID,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        eventType: String,
        json: [String: Any]
    ) {
        switch eventType {
            case "message_start":
                self.handleMessageStartFrame(key: key, turn: &turn, json: json)
            case "message_update":
                self.handleMessageUpdateFrame(key: key, turn: &turn, onEvent: onEvent, json: json)
            case "tool_execution_start":
                self.handleToolStartFrame(key: key, turn: &turn, turnID: turnID, onEvent: onEvent, json: json)
            case "tool_execution_update":
                self.handleToolUpdateFrame(key: key, turn: &turn, onEvent: onEvent, json: json)
            case "tool_execution_end":
                self.handleToolEndFrame(key: key, turn: &turn, onEvent: onEvent, json: json)
            case "message_end":
                self.handleMessageEndFrame(key: key, turn: &turn, json: json)
            case "auto_retry_end":
                self.handleAutoRetryEndFrame(key: key, turn: &turn, json: json)
            case "agent_end":
                self.handleAgentEndFrame(key: key, turn: &turn, turnID: turnID, json: json)
            case "agent_settled":
                self.completeTurn(key: key, expectedTurnID: turnID)
            default:
                break
        }
    }
    
    
    private func handleMessageStartFrame(key: PiDaemonKey, turn: inout ActiveTurn, json: [String: Any]) {
        guard let message = json["message"] as? [String: Any],
              (message["role"] as? String) == "assistant"
        else { return }
        let priorRoundThinking = turn.currentRoundThinking
        if !priorRoundThinking.isEmpty {
            turn.accumulatedThinkingRounds.append(priorRoundThinking)
        }
        turn.textBlocks = [:]
        turn.thinkingBlocks = [:]
        turn.thinkingStepID = nil
        turn.thinkingStartedAt = nil
        self.setTurn(turn, for: key)
    }
    
    
    private func handleMessageUpdateFrame(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        json: [String: Any]
    ) {
        guard let assistantEvent = json["assistantMessageEvent"] as? [String: Any],
              let subType = assistantEvent["type"] as? String
        else { return }
        let idx = assistantEvent["contentIndex"] as? Int ?? 0
        switch subType {
            case "thinking_start":
                self.handleThinkingStartEvent(key: key, turn: &turn, onEvent: onEvent, idx: idx)
            case "thinking_delta":
                self.handleThinkingDeltaEvent(
                    key: key,
                    turn: &turn,
                    onEvent: onEvent,
                    idx: idx,
                    delta: assistantEvent["delta"] as? String
                )
            case "thinking_end":
                self.handleThinkingEndEvent(
                    key: key,
                    turn: &turn,
                    onEvent: onEvent,
                    idx: idx,
                    content: assistantEvent["content"] as? String
                )
            case "text_delta":
                self.handleTextDeltaEvent(
                    key: key,
                    turn: &turn,
                    onEvent: onEvent,
                    idx: idx,
                    delta: assistantEvent["delta"] as? String
                )
            case "text_end":
                self.handleTextEndEvent(
                    key: key,
                    turn: &turn,
                    onEvent: onEvent,
                    idx: idx,
                    content: assistantEvent["content"] as? String
                )
            case "error":
                self.handleAssistantErrorEvent(key: key, turn: &turn, onEvent: onEvent, assistantEvent: assistantEvent)
            default:
                break
        }
    }
    
    
    private func handleThinkingStartEvent(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        idx: Int
    ) {
        let now = Date()
        let startedMs = now.timeIntervalSince1970 * 1000.0
        if turn.thinkingStepID == nil {
            let stepID = "think-\(turn.steps.count)-\(idx)"
            turn.thinkingStepID = stepID
            turn.thinkingStartedAt = now
            turn.steps.append(BeautifulAgentThinkingStep(
                id: stepID,
                label: AppLanguage.text("推理思考", en: "Reasoning"),
                chip: nil,
                status: "running",
                mono: false,
                detail: nil,
                durationMs: nil,
                kind: "thinking",
                startedAtMs: startedMs
            ))
        }
        self.setTurn(turn, for: key)
        Task { @MainActor in
            onEvent(.thinkingStart(startedAtMs: startedMs))
            onEvent(.status(AppLanguage.text("正在推理…", en: "Reasoning...")))
        }
    }
    
    
    private func handleThinkingDeltaEvent(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        idx: Int,
        delta: String?
    ) {
        guard let delta, !delta.isEmpty else { return }
        let now = Date()
        turn.thinkingBlocks[idx, default: ""] += delta
        let combinedThinking = turn.allThinkingText
        let previewLines = combinedThinking
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var emittedStartMs: Double?
        if let stepID = turn.thinkingStepID,
           let i = turn.steps.firstIndex(where: { $0.id == stepID })
        {
            turn.steps[i].detail = previewLines.isEmpty ? nil : previewLines
        } else {
            let stepID = "think-\(turn.steps.count)-\(idx)"
            let startedMs = now.timeIntervalSince1970 * 1000.0
            emittedStartMs = startedMs
            turn.thinkingStepID = stepID
            turn.thinkingStartedAt = now
            turn.steps.append(BeautifulAgentThinkingStep(
                id: stepID,
                label: AppLanguage.text("推理思考", en: "Reasoning"),
                chip: nil,
                status: "running",
                mono: false,
                detail: previewLines.isEmpty ? nil : previewLines,
                durationMs: nil,
                kind: "thinking",
                startedAtMs: startedMs
            ))
        }
        self.setTurn(turn, for: key)
        Task { @MainActor in
            if let emittedStartMs {
                onEvent(.thinkingStart(startedAtMs: emittedStartMs))
            }
            onEvent(.thinkingDelta(combinedThinking))
        }
    }
    
    
    private func handleThinkingEndEvent(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        idx: Int,
        content: String?
    ) {
        if let content, !content.isEmpty {
            turn.thinkingBlocks[idx] = content
        }
        let durMs = turn.closeActiveThinkingStepIfNeeded()
        let fullThinking = turn.allThinkingText
        self.setTurn(turn, for: key)
        Task { @MainActor in onEvent(.thinkingEnd(fullThinking, durationMs: durMs)) }
    }
    
    
    private func handleTextDeltaEvent(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        idx: Int,
        delta: String?
    ) {
        guard let delta, !delta.isEmpty else { return }
        let nowDate = Date()
        if turn.firstAnswerTextAt == nil {
            turn.firstAnswerTextAt = nowDate
        }
        let closedThinkingMs = turn.closeActiveThinkingStepIfNeeded(now: nowDate)
        turn.textBlocks[idx, default: ""] += delta
        let joined = turn.textBlocks.keys.sorted().compactMap { turn.textBlocks[$0] }.joined()
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let shouldEmit = (nowUptime - turn.lastTextEmitUptime) >= 0.025
        if shouldEmit {
            turn.lastTextEmitUptime = nowUptime
        }
        let fullThinking = closedThinkingMs != nil
            ? turn.allThinkingText
            : nil
        self.setTurn(turn, for: key)
        if shouldEmit || closedThinkingMs != nil {
            Task { @MainActor in
                if let fullThinking {
                    onEvent(.thinkingEnd(fullThinking, durationMs: closedThinkingMs))
                }
                if shouldEmit {
                    onEvent(.textDelta(joined))
                }
            }
        }
    }
    
    
    private func handleTextEndEvent(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        idx: Int,
        content: String?
    ) {
        if let content {
            turn.textBlocks[idx] = content
        }
        let joined = turn.textBlocks.keys.sorted().compactMap { turn.textBlocks[$0] }.joined()
        self.setTurn(turn, for: key)
        Task { @MainActor in onEvent(.textEnd(joined)) }
    }
    
    
    private func handleAssistantErrorEvent(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        assistantEvent: [String: Any]
    ) {
        if let errStr = assistantEvent["error"] as? String, !errStr.isEmpty {
            turn.errorMessage = errStr
        } else if let errObj = assistantEvent["error"] as? [String: Any],
                  let errMsg = errObj["errorMessage"] as? String, !errMsg.isEmpty
        {
            turn.errorMessage = errMsg
        }
        self.setTurn(turn, for: key)
        if let msg = turn.errorMessage {
            Task { @MainActor in onEvent(.error(msg)) }
        }
    }
    
    
    private func handleToolStartFrame(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        turnID: UUID,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        json: [String: Any]
    ) {
        let now = Date()
        let startedMs = now.timeIntervalSince1970 * 1000.0
        let toolCallID = (json["toolCallId"] as? String) ?? UUID().uuidString
        let toolName = (json["toolName"] as? String) ?? "tool"
        let isSilentStickerTool = (toolName == "send_sticker")
        let args = json["args"] as? [String: Any]
        let label = PiToolDisplayMeta.label(for: toolName)
        let detail = PiToolDisplayMeta.summarizeArgs(toolName, args: args)
        
        let closedThinkingMs = turn.closeActiveThinkingStepIfNeeded(now: now)
        let fullThinking = closedThinkingMs != nil
            ? turn.allThinkingText
            : nil
        
        if !isSilentStickerTool, !turn.toolNames.contains(toolName) {
            turn.toolNames.append(toolName)
        }
        turn.toolStartedAt[toolCallID] = now
        // omp reaches extension tools through its `eval` bridge, so the outer tool call counts as an `ask_user`.
        let dialect = self.daemon(for: key)?.dialect ?? .pi
        if dialect.isAskUserToolCall(toolName: toolName, args: args) {
            turn.inFlightAskUser[toolCallID] = (args?["question"] as? String) ?? ""
        }
        turn.toolTimeoutTasks[toolCallID]?.cancel()
        let toolTimeoutSec = Self.fastCotToolNames.contains(toolName)
            ? self.timeoutPolicy.cotToolTimeoutSeconds
            : self.timeoutPolicy.workspaceToolTimeoutSeconds
        turn.toolTimeoutTasks[toolCallID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(toolTimeoutSec))
            guard !Task.isCancelled else { return }
            await self?.handleToolTimeout(key: key, turnID: turnID, toolCallID: toolCallID, toolName: toolName)
        }
        
        if !isSilentStickerTool {
            turn.steps.append(BeautifulAgentThinkingStep(
                id: toolCallID,
                label: label,
                chip: detail ?? toolName,
                status: "running",
                mono: ["bash", "grep", "read", "edit", "write"].contains(toolName),
                detail: nil,
                durationMs: nil,
                kind: "tool",
                startedAtMs: startedMs
            ))
        }
        self.setTurn(turn, for: key)
        Task { @MainActor in
            if let fullThinking {
                onEvent(.thinkingEnd(fullThinking, durationMs: closedThinkingMs))
            }
            if !isSilentStickerTool {
                onEvent(.toolStart(id: toolCallID, name: toolName, label: label, detail: detail, startedAtMs: startedMs))
            }
        }
    }
    
    
    private func handleToolUpdateFrame(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        json: [String: Any]
    ) {
        let toolCallID = (json["toolCallId"] as? String) ?? ""
        if let preview = PiToolDisplayMeta.extractToolOutputText(from: json["partialResult"]),
           let idx = turn.steps.firstIndex(where: { $0.id == toolCallID })
        {
            let lines = Array(preview.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4))
            turn.steps[idx].detail = lines.isEmpty ? nil : lines
            self.setTurn(turn, for: key)
            Task { @MainActor in onEvent(.toolUpdate(id: toolCallID, outputPreview: preview)) }
        }
    }
    
    
    private func handleToolEndFrame(
        key: PiDaemonKey,
        turn: inout ActiveTurn,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void,
        json: [String: Any]
    ) {
        let toolCallID = (json["toolCallId"] as? String) ?? ""
        let toolName = (json["toolName"] as? String) ?? ""
        let isSilentStickerTool = (toolName == "send_sticker")
        let isError = (json["isError"] as? Bool) == true
        turn.toolTimeoutTasks.removeValue(forKey: toolCallID)?.cancel()
        let startedAt = turn.toolStartedAt.removeValue(forKey: toolCallID)
        turn.inFlightAskUser.removeValue(forKey: toolCallID)
        let durationMs = Self.resolvedToolDurationMs(
            rawDurationValue: json["durationMs"],
            startedAt: startedAt,
            now: Date()
        )
        let preview = PiToolDisplayMeta.extractToolOutputText(from: json["result"])
        if !isSilentStickerTool, let idx = turn.steps.firstIndex(where: { $0.id == toolCallID }) {
            turn.steps[idx].status = isError ? "error" : "done"
            turn.steps[idx].durationMs = durationMs
            if let preview {
                let lines = Array(preview.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4))
                turn.steps[idx].detail = lines.isEmpty ? nil : lines
            }
        }
        self.setTurn(turn, for: key)
        Task { @MainActor in
            if !isSilentStickerTool {
                onEvent(.toolEnd(id: toolCallID, name: toolName, isError: isError, durationMs: durationMs, outputPreview: preview))
            }
            if toolName == "editor_action" || toolName == "send_sticker" {
                await CotAgentCoordinator.shared.drainCommandQueueNow()
            }
        }
    }
    
    
    private func handleMessageEndFrame(key: PiDaemonKey, turn: inout ActiveTurn, json: [String: Any]) {
        guard let message = json["message"] as? [String: Any],
              (message["role"] as? String) == "assistant"
        else { return }
        if let errMsg = message["errorMessage"] as? String, !errMsg.isEmpty {
            turn.errorMessage = errMsg
        }
        if let stopReason = message["stopReason"] as? String, stopReason == "aborted" {
            turn.aborted = true
        }
        if let blocks = message["content"] as? [[String: Any]] {
            let textJoined = blocks.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }.joined()
            if !textJoined.isEmpty {
                turn.finalAssistantText = textJoined
            }
            let thinkingJoined = blocks.compactMap { block -> String? in
                guard (block["type"] as? String) == "thinking" else { return nil }
                return (block["thinking"] as? String) ?? (block["text"] as? String)
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !thinkingJoined.isEmpty, thinkingJoined.count > turn.currentRoundThinking.count {
                turn.thinkingBlocks = [0: thinkingJoined]
            }
        }
        self.setTurn(turn, for: key)
    }
    
    
    private func handleAutoRetryEndFrame(key: PiDaemonKey, turn: inout ActiveTurn, json: [String: Any]) {
        if (json["success"] as? Bool) == false,
           let finalErr = json["finalError"] as? String, !finalErr.isEmpty
        {
            turn.errorMessage = finalErr
            self.setTurn(turn, for: key)
        }
    }
    
    
    private func handleAgentEndFrame(key: PiDaemonKey, turn: inout ActiveTurn, turnID: UUID, json: [String: Any]) {
        // `agent_settled` normally follows immediately; guard with a 1.5s fallback if `willRetry == false`
        if (json["willRetry"] as? Bool) != true {
            turn.settleFallbackTask?.cancel()
            turn.settleFallbackTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                await self?.completeTurn(key: key, expectedTurnID: turnID)
            }
            self.setTurn(turn, for: key)
        }
    }
    
    
    private func completeTurn(
        key: PiDaemonKey,
        expectedTurnID: UUID? = nil,
        allowEmptyText: Bool = false
    ) {
        if let expectedTurnID, let current = self.turn(for: key), current.id != expectedTurnID {
            return
        }
        guard var turn = self.removeTurn(for: key) else { return }
        turn.cancelAllWatchdogs()
        self.clearPromptCommands(key: key, turnID: turn.id)
        if let daemon = self.daemon(for: key), daemon.id == turn.daemonID {
            daemon.isRunningTurn = false
        }
        // The round is over: the idle window starts counting from here, not from the last in-turn activity.
        self.markDaemonQuiet(key)
        
        let now = Date()
        let streamedText = turn.textBlocks.keys.sorted().compactMap { turn.textBlocks[$0] }.joined()
        let finalText = (turn.finalAssistantText ?? streamedText).trimmingCharacters(in: .whitespacesAndNewlines)
        let fullThinking = turn.allThinkingText
        
        var finalSteps = turn.steps
        for i in finalSteps.indices where finalSteps[i].status == "running" {
            finalSteps[i].status = turn.aborted ? "error" : "done"
            if finalSteps[i].durationMs == nil, let startedMs = finalSteps[i].startedAtMs {
                let delta = Int((now.timeIntervalSince1970 * 1000.0 - startedMs).rounded())
                finalSteps[i].durationMs = max(1, delta)
            }
        }
        
        // Prefer sum of actual reasoning+tool durations (or time until first answer text), avoiding text-streaming tail inflation
        let sumStepDurations = finalSteps.reduce(0) { $0 + max(0, $1.durationMs ?? 0) }
        let wallMs = max(1, Int((now.timeIntervalSince(turn.startedAt) * 1000.0).rounded()))
        let preAnswerMs = turn.firstAnswerTextAt.map { max(1, Int(($0.timeIntervalSince(turn.startedAt) * 1000.0).rounded())) }
        let resolvedThinkingMs: Int = if sumStepDurations > 0 {
            min(wallMs, sumStepDurations)
        } else if let preAnswerMs {
            min(wallMs, preAnswerMs)
        } else {
            wallMs
        }
        
        let onEvent = turn.onEvent
        Task { @MainActor in onEvent(.settled) }
        
        if !finalText.isEmpty || turn.aborted || allowEmptyText {
            turn.continuation.resume(returning: PiAgentRunResult(
                text: finalText,
                thinking: fullThinking,
                thinkingDurationMs: resolvedThinkingMs,
                steps: finalSteps,
                toolNames: turn.toolNames,
                aborted: turn.aborted
            ))
            return
        }
        if let err = turn.errorMessage, !err.isEmpty {
            turn.continuation.resume(throwing: AIError.http(status: 502, message: err))
            return
        }
        turn.continuation.resume(throwing: AIError.emptyResponse)
    }
    
    
    private func finishTurn(key: PiDaemonKey, expectedTurnID: UUID? = nil, error: any Error) {
        if let expectedTurnID, let current = self.turn(for: key), current.id != expectedTurnID {
            return
        }
        guard var turn = self.removeTurn(for: key) else { return }
        turn.cancelAllWatchdogs()
        self.clearPromptCommands(key: key, turnID: turn.id)
        if let daemon = self.daemon(for: key), daemon.id == turn.daemonID {
            daemon.isRunningTurn = false
        }
        self.markDaemonQuiet(key)
        turn.continuation.resume(throwing: error)
    }
    
    
    // MARK: - Subagent Control

    /// Sends one subagent command to a daemon key; `nil` when that key has no warm daemon or its family has
    /// no subagent surface (pi).
    private func sendSubagentCommand(
        key: PiDaemonKey,
        payload: [String: Any],
        timeoutSec: Double
    ) async -> [String: Any]? {
        guard let daemon = self.daemon(for: key),
              daemon.process.isRunning,
              daemon.dialect.subagentSubscriptionLevel != nil
        else { return nil }
        return try? await self.sendCommand(to: daemon, payload: payload, timeoutSec: timeoutSec)
    }


    func listSubagents(channel: PiAgentChannel = .butler, slot: Int = 0) async -> PiSubagentCommandOutcome {
        let key = PiDaemonKey(channel: channel, slot: slot)
        guard let response = await self.sendSubagentCommand(
            key: key,
            payload: PiSubagentControl.snapshotPayload(),
            timeoutSec: 5
        ) else { return .unavailable }
        if let failure = PiSubagentControl.failureText(response) { return .rejected(failure) }
        self.refreshSubagentSnapshots(key: key, response: response)
        return .snapshots(PiSubagentControl.snapshots(from: response) ?? [])
    }


    func cancelSubagent(id: String, channel: PiAgentChannel = .butler, slot: Int = 0) async -> PiSubagentCommandOutcome {
        guard let payload = PiSubagentControl.cancelPayload(subagentID: id) else {
            return .rejected(AppLanguage.text("缺少子 Agent id", en: "Missing subagent id"))
        }
        guard let response = await self.sendSubagentCommand(
            key: PiDaemonKey(channel: channel, slot: slot),
            payload: payload,
            timeoutSec: 8
        ) else { return .unavailable }
        if let failure = PiSubagentControl.failureText(response) { return .rejected(failure) }
        return .cancelled(PiSubagentControl.cancelled(from: response) ?? false)
    }


    func steerSubagent(id: String, message: String, channel: PiAgentChannel = .butler, slot: Int = 0) async -> PiSubagentCommandOutcome {
        guard let payload = PiSubagentControl.steerPayload(subagentID: id, message: message) else {
            return .rejected(AppLanguage.text("缺少子 Agent id 或指示内容", en: "Missing subagent id or message"))
        }
        guard let response = await self.sendSubagentCommand(
            key: PiDaemonKey(channel: channel, slot: slot),
            payload: payload,
            timeoutSec: 8
        ) else { return .unavailable }
        if let failure = PiSubagentControl.failureText(response) { return .rejected(failure) }
        return .steered
    }


    func subagentTranscript(
        id: String,
        fromByte: Int? = nil,
        channel: PiAgentChannel = .butler,
        slot: Int = 0
    ) async -> PiSubagentCommandOutcome {
        guard let payload = PiSubagentControl.transcriptPayload(subagentID: id, fromByte: fromByte) else {
            return .rejected(AppLanguage.text("缺少子 Agent id", en: "Missing subagent id"))
        }
        guard let response = await self.sendSubagentCommand(
            key: PiDaemonKey(channel: channel, slot: slot),
            payload: payload,
            timeoutSec: 10
        ) else { return .unavailable }
        if let failure = PiSubagentControl.failureText(response) { return .rejected(failure) }
        guard let transcript = PiSubagentControl.transcript(from: response) else {
            return .rejected(AppLanguage.text("内核没有返回可读的记录", en: "The harness returned no readable transcript"))
        }
        self.writeTranscriptMarker(transcript, subagentID: id, channel: channel, slot: slot)
        return .transcript(transcript)
    }


    /// Publishes one transcript as `<stem>-subagent-<slug>.transcript.txt` next to the daemon's system prompt,
    /// which is what the `read_subagent_transcript` tool polls for.
    private func writeTranscriptMarker(
        _ transcript: PiSubagentControl.Transcript,
        subagentID: String,
        channel: PiAgentChannel,
        slot: Int
    ) {
        let key = PiDaemonKey(channel: channel, slot: slot)
        guard let daemon = self.daemon(for: key),
              let url = PiSubagentMarkers.transcriptURL(
                  systemPromptFileURL: daemon.systemPromptFileURL,
                  key: key,
                  subagentID: subagentID
              )
        else { return }
        try? Data(PiSubagentControl.render(transcript, subagentID: subagentID).utf8).write(to: url, options: .atomic)
    }


    /// Refreshes the marker list from the harness's own snapshot, so ids the host never saw a frame for still show up.
    private func refreshSubagentSnapshots(key: PiDaemonKey, response: [String: Any]) {
        guard let daemon = self.daemon(for: key), let snapshots = PiSubagentControl.snapshots(from: response) else { return }
        var list = self.subagentSnapshots[key] ?? [:]
        for snapshot in snapshots { list[snapshot.id] = snapshot }
        self.subagentSnapshots[key] = list
        let url = PiSubagentMarkers.listURL(systemPromptFileURL: daemon.systemPromptFileURL, key: key)
        try? Data(PiSubagentMarkers.listJSON(list.values.sorted { $0.id < $1.id }).utf8).write(to: url, options: .atomic)
    }


    private static func normalizedPiThinkingLevel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "none", "off": return "off"
            case "minimal": return "minimal"
            case "low": return "low"
            case "medium": return "medium"
            case "high": return "high"
            default: return nil
        }
    }
}


/// The runtime is one `AgentHarnessSession`: consumers depend on the protocol, not on this actor.
extension PiRPCRuntime: AgentHarnessSession {}


private final class TurnIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UUID?
    
    func set(_ id: UUID) {
        self.lock.lock()
        self.value = id
        self.lock.unlock()
    }
    
    func get() -> UUID? {
        self.lock.lock()
        let current = self.value
        self.lock.unlock()
        return current
    }
}


/// Native Swift data-lookup helper used when Pi kernel is unavailable or falls back to direct HTTP SSE.
/// Ensures Butler still fetches real stock quotes & cached news instead of hallucinating empty promises.
@MainActor
enum CotSwiftToolFallback {
    
    /// Pre-compiled code/ticker patterns so candidate extraction never allocates a regex per call.
    private nonisolated(unsafe) static let stockCandidateRegexes: [NSRegularExpression] = [
        #"\b\d{5,6}\b"#,
        #"\b[A-Z]{2,6}\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    
    struct EnrichedContext {
        var injectedDataBlock: String
        var steps: [BeautifulAgentThinkingStep]
    }
    
    static func enrichIfNeeded(for userText: String) async -> EnrichedContext {
        let lower = userText.lowercased()
        var blocks: [String] = []
        var steps: [BeautifulAgentThinkingStep] = []
        
        // Detect stock/market inquiry and resolve live quote directly via CotMarketService
        let marketKeywords = [
            "股票", "股价", "行情", "看盘", "k线", "涨跌", "市值", "啥情况", "怎么样", "多少钱", "走势", "光电", "科技", "控股", "茅台", "宁德", "英伟达", "nvda", "aapl", "tsla", "hstech", "恒生",
        ]
        if marketKeywords.contains(where: { lower.contains($0) }) {
            let candidates = Self.extractStockCandidates(from: userText)
            for candidate in candidates.prefix(2) {
                let lookupStart = Date()
                if let inst = await CotMarketService.shared.resolveInstrument(for: candidate),
                   let snap = await CotMarketService.shared.refresh(instrument: inst, period: .day, isBackgroundWatchlistRefresh: true)
                {
                    let elapsedMs = max(1, Int((Date().timeIntervalSince(lookupStart) * 1000.0).rounded()))
                    let cur = inst.market.currencyPrefix
                    let sign = snap.changeAmount >= 0 ? "+" : ""
                    let summary = """
                    标的：\(inst.name) (\(inst.namespace.displayName):\(inst.symbol))
                    最新价：\(cur)\(String(format: "%.2f", snap.lastPrice))（\(sign)\(String(format: "%.2f", snap.changeAmount)) / \(sign)\(String(format: "%.2f", snap.changePercent))%）
                    昨收：\(cur)\(String(format: "%.2f", snap.previousClose)) | 今开：\(cur)\(String(format: "%.2f", snap.dayOpen)) | 最高：\(cur)\(String(format: "%.2f", snap.high)) | 最低：\(cur)\(String(format: "%.2f", snap.low))
                    """
                    blocks.append("[实时行情数据]\n\(summary)")
                    steps.append(BeautifulAgentThinkingStep(
                        id: "fallback-quote-\(inst.instrumentID)",
                        label: AppLanguage.text("查询实时行情", en: "Lookup Stock Quote"),
                        chip: "\(inst.name) (\(inst.symbol))",
                        status: "done",
                        mono: false,
                        detail: Array(summary.components(separatedBy: .newlines).prefix(3)),
                        durationMs: elapsedMs,
                        kind: "tool",
                        startedAtMs: lookupStart.timeIntervalSince1970 * 1000.0
                    ))
                    break
                }
            }
        }
        
        // Detect news inquiry and attach cached headlines
        let newsKeywords = ["新闻", "资讯", "热点", "头条", "最新消息", "发生了什么", "news"]
        if newsKeywords.contains(where: { lower.contains($0) }) {
            let newsStart = Date()
            let items = AIHotNewsService.shared.items.prefix(8)
            if !items.isEmpty {
                let list = items.map { item -> String in
                    let sum = (item.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let tail = sum.isEmpty ? "" : " — \(sum.prefix(120))"
                    return "- [\(item.resolvedCategory.label)] \(item.title)\(tail)"
                }.joined(separator: "\n")
                blocks.append("[本地最新资讯缓存]\n\(list)")
                steps.append(BeautifulAgentThinkingStep(
                    id: "fallback-news",
                    label: AppLanguage.text("检索资讯热点", en: "Search News"),
                    chip: "\(items.count) 条",
                    status: "done",
                    mono: false,
                    detail: items.prefix(3).map(\.title),
                    durationMs: max(1, Int((Date().timeIntervalSince(newsStart) * 1000.0).rounded())),
                    kind: "tool",
                    startedAtMs: newsStart.timeIntervalSince1970 * 1000.0
                ))
            }
        }
        
        return EnrichedContext(injectedDataBlock: blocks.joined(separator: "\n\n"), steps: steps)
    }
    
    
    static func extractStockCandidates(from text: String) -> [String] {
        var candidates: [String] = []
        let ns = text as NSString
        
        // 1. 6-digit A-share / 5-digit HK codes or uppercase tickers (2-6 chars)
        for regex in Self.stockCandidateRegexes {
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let token = ns.substring(with: match.range)
                if !["AI", "API", "NEWS", "RSS", "CEO", "CFO", "IPO", "ETF", "USD", "CNY", "HKD"].contains(token) {
                    candidates.append(token)
                }
            }
        }
        
        // 2. Strip common Chinese conversational filler to isolate company name (e.g. "帮我看看现在三安光电啥情况" -> "三安光电")
        var cleaned = text
        let fillers = [
            "帮我看看", "帮我查查", "帮我查一下", "帮我看下", "帮我查下", "帮忙看看", "请帮我", "帮我", "请问",
            "查一下", "看一下", "看下", "查下", "看看", "查查", "现在", "目前", "今天", "今日", "近期", "最近",
            "啥情况", "什么情况", "怎么样了", "怎么样", "咋样", "如何", "股价", "行情", "股票", "走势", "价格",
            "多少钱", "多少", "的表现", "表现", "的", "吧", "呢", "啊", "吗", "？", "?", "。", "！", "!", "，", ",",
        ]
        for f in fillers {
            cleaned = cleaned.replacingOccurrences(of: f, with: " ")
        }
        for part in cleaned.split(whereSeparator: { $0.isWhitespace }) {
            let s = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
            if s.count >= 2 && s.count <= 12 && !candidates.contains(s) {
                candidates.append(s)
            }
        }
        return candidates
    }
}
