//
//  PiKernelManager.swift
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
import Darwin
import Foundation
import Observation

/// Capability tier governing which `pi` kernel tools a Bot may invoke when working.
nonisolated enum PiBotToolProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    
    /// Pure fast LLM generation via `pi` (`--no-tools`) for low-latency text transforms.
    case pureChat
    
    /// Read-only workspace inspection (`read,grep,find,ls`) for analysis and reporting agents.
    case workspaceRead
    
    /// Full autonomous agent (`read,bash,edit,write,grep,find,ls`) capable of acting on files and shell tasks.
    case autonomousAgent
    
    var id: String { self.rawValue }
    
    var label: String {
        switch self {
            case .pureChat: AppLanguage.text("纯对话执行", en: "Fast Chat")
            case .workspaceRead: AppLanguage.text("只读检索 Agent", en: "Workspace Reader")
            case .autonomousAgent: AppLanguage.text("全功能干活 Agent", en: "Autonomous Agent")
        }
    }
    
    var shortBadge: String {
        switch self {
            case .pureChat: "Chat"
            case .workspaceRead: "Read"
            case .autonomousAgent: "Agent"
        }
    }
    
    var symbolName: String {
        switch self {
            case .pureChat: "bolt.fill"
            case .workspaceRead: "doc.text.magnifyingglass"
            case .autonomousAgent: "hammer.fill"
        }
    }
    
    var cliArguments: [String] {
        switch self {
            case .pureChat:
                ["--no-tools"]
            case .workspaceRead:
                ["--tools", "read,grep,find,ls"]
            case .autonomousAgent:
                ["--tools", "read,bash,edit,write,grep,find,ls"]
        }
    }
}


/// Summary returned after synchronizing API gateways and Bots into the managed `PiKernel` workspace.
nonisolated struct PiWorkspaceSyncSummary: Sendable, Equatable {
    
    let agentDirectory: URL
    let providerCount: Int
    let modelCount: Int
    let botCount: Int
}


/// One warm harness session: the abstraction harness consumers depend on instead of the concrete
/// `PiRPCRuntime` actor.
///
/// The surface is the runtime's current one — one streaming turn, abort / session reset per daemon key
/// (the channel's main daemon or one opt-in slot), shutdown, warm-daemon diagnostics, and answering one
/// blocking extension-UI dialog. Model and thinking level are per-turn fields of `PiRPCTurnRequest`, so a
/// session has no `setModel` / `setThinkingLevel` of its own.
protocol AgentHarnessSession: Sendable {

    func runTurn(
        _ request: PiRPCTurnRequest,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
    ) async throws -> PiAgentRunResult

    /// Cancels the channel's main turn.
    func abort(channel: PiAgentChannel) async

    /// Cancels one opt-in slot only; sibling slots and the channel's main turn keep running.
    func abort(channel: PiAgentChannel, slot: Int) async

    /// Resets the logical session of the channel's main daemon.
    func resetSession(channel: PiAgentChannel, forceAbort: Bool) async

    /// Resets the logical session of one opt-in slot.
    func resetSession(channel: PiAgentChannel, slot: Int, forceAbort: Bool) async

    /// Reaps every daemon this session owns.
    func shutdownAll() async

    /// Whether the channel currently keeps a live warm daemon.
    func hasWarmDaemon(channel: PiAgentChannel) async -> Bool

    /// Whether one opt-in slot currently keeps a live warm daemon.
    func hasWarmDaemon(channel: PiAgentChannel, slot: Int) async -> Bool

    /// Answers one pending dialog; `false` when the request is unknown or its daemon is gone.
    func respondToExtensionUI(
        requestID: String,
        value: String?,
        confirmed: Bool?,
        cancelled: Bool
    ) async -> Bool

    /// Lists the subagents running on one daemon key.
    func listSubagents(channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome

    /// Hard-kills one running subagent.
    func cancelSubagent(id: String, channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome

    /// Sends a message to one running subagent as its user.
    func steerSubagent(id: String, message: String, channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome

    /// Reads one subagent's transcript.
    func subagentTranscript(id: String, fromByte: Int?, channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome
}


extension AgentHarnessSession {

    /// A session without a subagent surface answers `.unavailable`; `PiRPCRuntime` overrides all four.
    func listSubagents(channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome { .unavailable }

    func cancelSubagent(id: String, channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome { .unavailable }

    func steerSubagent(id: String, message: String, channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome { .unavailable }

    func subagentTranscript(id: String, fromByte: Int?, channel: PiAgentChannel, slot: Int) async -> PiSubagentCommandOutcome { .unavailable }
}


/// Transport-level facts of the omp RPC wire (`packages/coding-agent/src/modes/rpc/rpc-frame.ts`).
///
/// omp writes every frame as one JSON line. A frame larger than `maxFrameBytes` is only split into
/// `rpc_chunk` frames once the connection speaks protocol version 2; on version 1 an oversized frame is
/// truncated instead and may end as `rpc_frame_error`. Everything here is pure and unit-testable.
nonisolated enum PiRPCTransport {

    /// Frame carrying one base64 slice of an oversized frame.
    static let chunkEventName = "rpc_chunk"

    /// Frame omp writes when it cannot fit a frame into the transport at all.
    static let frameErrorEventName = "rpc_frame_error"

    /// Command switching the connection to a protocol version `ready` advertised.
    static let negotiationCommandName = "negotiate_protocol"

    /// Protocol version that enables `rpc_chunk` reassembly.
    static let chunkedProtocolVersion = 2

    /// Intact-frame ceiling omp reports in `ready` (1 MiB).
    static let defaultMaxFrameBytes = 1 << 20

    /// Reassembled-frame ceiling omp reports in `ready` (64 MiB).
    static let defaultMaxReassembledFrameBytes = 64 << 20

    /// Largest decoded payload one chunk may carry (256 KiB).
    static let chunkPayloadBytes = 256 << 10

    /// Longest `chunkId` omp accepts.
    static let maxChunkIDLength = 128

    /// Version this host negotiates for a `ready` frame, or `nil` when the daemon does not offer chunked
    /// transport (no negotiation is attempted, and oversized frames stay truncated by the daemon).
    static func negotiatedVersion(readyFrame: [String: Any]) -> Int? {
        guard (readyFrame["type"] as? String) == "ready" else { return nil }
        return Self.negotiatedVersion(
            supportedProtocolVersions: readyFrame["supportedProtocolVersions"] as? [Int] ?? [],
            maxFrameBytes: readyFrame["maxFrameBytes"] as? Int,
            maxReassembledFrameBytes: readyFrame["maxReassembledFrameBytes"] as? Int
        )
    }

    /// Same decision from the values a daemon recorded during its handshake.
    static func negotiatedVersion(
        supportedProtocolVersions: [Int],
        maxFrameBytes: Int?,
        maxReassembledFrameBytes: Int?
    ) -> Int? {
        guard supportedProtocolVersions.contains(Self.chunkedProtocolVersion),
              let maxFrameBytes, maxFrameBytes > 0,
              let maxReassembledFrameBytes, maxReassembledFrameBytes >= maxFrameBytes
        else { return nil }
        return Self.chunkedProtocolVersion
    }
}


/// Reassembles omp `rpc_chunk` sequences into the frame they carry.
///
/// One sequence is in flight at a time: chunks arrive strictly in `index` order and share `chunkId`,
/// `count`, and the declared total `byteLength`. Anything else is a protocol violation — the pending
/// sequence is dropped rather than guessed at, so a malformed stream can never yield a wrong frame.
nonisolated struct PiRPCChunkReassembler {

    /// What one frame means to the caller.
    enum Outcome: Sendable {
        /// Not a chunk frame; the caller keeps decoding it.
        case notChunk
        /// Buffered; the sequence is still incomplete.
        case incomplete
        /// The sequence completed and carries this frame.
        case frame([String: Any])
        /// Malformed sequence; the pending state was dropped.
        case invalid(String)
    }

    private struct Pending {
        var chunkID: String
        var count: Int
        var byteLength: Int
        var nextIndex: Int
        var payload: Data
    }

    private let maxChunkPayloadBytes: Int
    private let maxFrameBytes: Int
    private var pending: Pending?

    init(
        maxChunkPayloadBytes: Int = PiRPCTransport.chunkPayloadBytes,
        maxFrameBytes: Int = PiRPCTransport.defaultMaxReassembledFrameBytes
    ) {
        self.maxChunkPayloadBytes = max(1, maxChunkPayloadBytes)
        self.maxFrameBytes = max(1, maxFrameBytes)
    }

    /// Whether a chunk sequence is waiting for its remaining slices.
    var hasPendingSequence: Bool { self.pending != nil }

    /// Consumes one frame and reports what the caller should do with it.
    mutating func consume(_ json: [String: Any]) -> Outcome {
        guard (json["type"] as? String) == PiRPCTransport.chunkEventName else { return .notChunk }
        guard let chunkID = json["chunkId"] as? String,
              !chunkID.isEmpty,
              chunkID.count <= PiRPCTransport.maxChunkIDLength,
              let index = Self.integer(json["index"]),
              let count = Self.integer(json["count"]),
              let byteLength = Self.integer(json["byteLength"]),
              let encoded = json["data"] as? String
        else {
            self.pending = nil
            return .invalid("malformed rpc_chunk metadata")
        }
        guard count >= 2, index >= 0, index < count,
              byteLength > 0, byteLength <= self.maxFrameBytes
        else {
            self.pending = nil
            return .invalid("rpc_chunk metadata out of range")
        }
        guard let slice = Data(base64Encoded: encoded), slice.count <= self.maxChunkPayloadBytes else {
            self.pending = nil
            return .invalid("rpc_chunk payload is not a decodable base64 slice")
        }
        if self.pending == nil {
            guard index == 0 else {
                return .invalid("rpc_chunk sequence must start at index 0")
            }
            self.pending = Pending(chunkID: chunkID, count: count, byteLength: byteLength, nextIndex: 0, payload: Data())
        }
        guard var current = self.pending,
              current.chunkID == chunkID,
              current.count == count,
              current.byteLength == byteLength,
              current.nextIndex == index
        else {
            self.pending = nil
            return .invalid("rpc_chunk sequence mismatch")
        }
        current.payload.append(slice)
        current.nextIndex += 1
        guard current.payload.count <= current.byteLength else {
            self.pending = nil
            return .invalid("rpc_chunk sequence exceeds its declared length")
        }
        guard current.nextIndex < current.count else {
            self.pending = nil
            guard current.payload.count == current.byteLength else {
                return .invalid("rpc_chunk sequence is shorter than its declared length")
            }
            guard let object = Self.decodeFrame(current.payload) else {
                return .invalid("reassembled rpc_chunk payload is not a JSON frame")
            }
            return .frame(object)
        }
        self.pending = current
        return .incomplete
    }

    /// JSON integers arrive as `NSNumber`, so only exact integers count.
    private static func integer(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber else { return nil }
        let value = number.doubleValue
        guard value.rounded() == value, value >= Double(Int.min), value <= Double(Int.max) else { return nil }
        return Int(value)
    }

    private static func decodeFrame(_ payload: Data) -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        return object
    }
}


/// Subagent surface of the omp RPC wire: one subscription command, four commands, three frames.
///
/// The host only subscribes at the `progress` level, which forwards lifecycle and aggregated progress
/// without the raw session events of every subagent; each frame is mapped onto an existing stream event
/// so subagent existence and status show up without a new host-side channel.
nonisolated enum PiSubagentFrame {

    static let lifecycleEventName = "subagent_lifecycle"
    static let progressEventName = "subagent_progress"
    static let sessionEventName = "subagent_event"

    /// Command selecting which subagent frames the daemon forwards (`off` / `progress` / `events`).
    static let subscriptionCommandName = "set_subagent_subscription"

    /// Subscription level this host asks for: lifecycle + aggregated progress, no raw session events.
    static let subscriptionLevel = "progress"

    /// Command listing the running subagents (`get_subagent_messages`, `cancel_subagent`, and
    /// `steer_subagent` complete the set; the host does not drive subagents today).
    static let snapshotCommandName = "get_subagents"

    /// Tool-step id one subagent occupies in the host's stream.
    static func stepID(_ subagentID: String) -> String { "subagent:\(subagentID)" }

    /// Maps one subagent frame onto an existing stream event, or `nil` when the frame carries nothing the
    /// host shows (raw session events, unknown payloads, or a payload without an id).
    static func streamEvent(frame: [String: Any], nowMs: Double) -> PiAgentStreamEvent? {
        guard let type = frame["type"] as? String, let payload = frame["payload"] as? [String: Any] else { return nil }
        switch type {
            case Self.lifecycleEventName:
                return self.lifecycleEvent(payload: payload, nowMs: nowMs)
            case Self.progressEventName:
                return self.progressEvent(payload: payload)
            default:
                return nil
        }
    }

    private static func lifecycleEvent(payload: [String: Any], nowMs: Double) -> PiAgentStreamEvent? {
        guard let id = payload["id"] as? String, !id.isEmpty else { return nil }
        let agent = (payload["agent"] as? String) ?? "subagent"
        let stepID = Self.stepID(id)
        let label = AppLanguage.text("子 Agent \(id)", en: "Subagent \(id)")
        guard let status = payload["status"] as? String else { return nil }
        guard status == "started" else {
            return .toolEnd(
                id: stepID,
                name: agent,
                isError: status != "completed",
                durationMs: nil,
                outputPreview: Self.statusText(status)
            )
        }
        let detail = (payload["description"] as? String) ?? agent
        return .toolStart(id: stepID, name: agent, label: label, detail: detail, startedAtMs: nowMs)
    }

    private static func progressEvent(payload: [String: Any]) -> PiAgentStreamEvent? {
        let progress = payload["progress"] as? [String: Any] ?? payload
        guard let id = (progress["id"] as? String) ?? (payload["id"] as? String), !id.isEmpty else { return nil }
        var lines: [String] = []
        if let status = progress["status"] as? String, !status.isEmpty {
            lines.append(Self.statusText(status))
        }
        if let recent = progress["recentOutput"] as? [String], let last = recent.last, !last.isEmpty {
            lines.append(last)
        }
        guard !lines.isEmpty else { return nil }
        return .toolUpdate(id: Self.stepID(id), outputPreview: lines.joined(separator: "\n"))
    }

    private static func statusText(_ status: String) -> String {
        switch status {
            case "started", "running": AppLanguage.text("运行中", en: "Running")
            case "completed": AppLanguage.text("已完成", en: "Completed")
            case "failed": AppLanguage.text("失败", en: "Failed")
            case "aborted": AppLanguage.text("已中止", en: "Aborted")
            default: status
        }
    }
}


/// Host-side control of one daemon's subagents: the four omp commands, their payloads, and their responses.
///
/// Shapes come from omp's own RPC schema (`get_subagents` → `{subagents}`, `cancel_subagent` →
/// `{cancelled}`, `steer_subagent` → no data, `get_subagent_messages` → `{sessionFile, fromByte, nextByte,
/// reset, entries, messages}`); every parse here is pure, so a shape change fails in one place.
nonisolated enum PiSubagentControl {

    static let snapshotCommandName = "get_subagents"
    static let transcriptCommandName = "get_subagent_messages"
    static let cancelCommandName = "cancel_subagent"
    static let steerCommandName = "steer_subagent"

    /// Transcript reads keep at most this many messages / characters, and say so when they drop any.
    static let maxRenderedMessages = 200
    static let maxRenderedCharacters = 20_000


    struct Snapshot: Equatable, Sendable {

        var id: String
        var agent: String
        var status: String
        var detail: String
        var sessionFile: String?
    }


    struct Message: Equatable, Sendable {

        var role: String
        var text: String
    }


    struct Transcript: Equatable, Sendable {

        var sessionFile: String
        var fromByte: Int
        var nextByte: Int
        var reset: Bool
        var messages: [Message]
    }


    static func snapshotPayload() -> [String: Any] {
        ["type": Self.snapshotCommandName]
    }


    /// `nil` when the request cannot be honored: omp rejects an empty id or an empty message.
    static func cancelPayload(subagentID: String) -> [String: Any]? {
        let id = subagentID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        return ["type": Self.cancelCommandName, "subagentId": id]
    }


    static func steerPayload(subagentID: String, message: String) -> [String: Any]? {
        let id = subagentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !text.isEmpty else { return nil }
        return ["type": Self.steerCommandName, "subagentId": id, "message": text]
    }


    /// `subagentId` wins over `sessionFile` in omp; at least one must be present.
    static func transcriptPayload(subagentID: String, sessionFile: String? = nil, fromByte: Int? = nil) -> [String: Any]? {
        let id = subagentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let file = sessionFile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !id.isEmpty || !file.isEmpty else { return nil }
        var payload: [String: Any] = ["type": Self.transcriptCommandName]
        if !id.isEmpty { payload["subagentId"] = id } else { payload["sessionFile"] = file }
        if let fromByte, fromByte >= 0 { payload["fromByte"] = fromByte }
        return payload
    }


    /// The harness's own rejection text, or `nil` when the command succeeded.
    static func failureText(_ response: [String: Any]) -> String? {
        guard (response["success"] as? Bool) != true else { return nil }
        for key in ["error", "message", "detail"] {
            if let text = response[key] as? String, !text.isEmpty { return text }
        }
        return AppLanguage.text("内核拒绝了该指令", en: "The harness rejected the command")
    }


    static func snapshots(from response: [String: Any]) -> [Snapshot]? {
        guard Self.failureText(response) == nil,
              let list = (response["data"] as? [String: Any])?["subagents"] as? [[String: Any]]
        else { return nil }
        return list.compactMap { entry in
            guard let id = entry["id"] as? String, !id.isEmpty else { return nil }
            let detail = (entry["description"] as? String)
                ?? (entry["task"] as? String)
                ?? (entry["assignment"] as? String)
                ?? ""
            return Snapshot(
                id: id,
                agent: (entry["agent"] as? String) ?? "subagent",
                status: (entry["status"] as? String) ?? "",
                detail: detail,
                sessionFile: entry["sessionFile"] as? String
            )
        }
    }


    /// `false` when the subagent was not running, which omp reports as a successful command.
    static func cancelled(from response: [String: Any]) -> Bool? {
        guard Self.failureText(response) == nil else { return nil }
        return ((response["data"] as? [String: Any])?["cancelled"] as? Bool) ?? false
    }


    static func transcript(from response: [String: Any]) -> Transcript? {
        guard Self.failureText(response) == nil, let data = response["data"] as? [String: Any] else { return nil }
        let raw = (data["messages"] as? [Any]) ?? []
        return Transcript(
            sessionFile: (data["sessionFile"] as? String) ?? "",
            fromByte: Self.int(data["fromByte"]) ?? 0,
            nextByte: Self.int(data["nextByte"]) ?? 0,
            reset: (data["reset"] as? Bool) ?? false,
            messages: raw.compactMap(Self.message(from:))
        )
    }


    /// One subagent as the daemon's own lifecycle / progress frame describes it; `nil` without an id.
    static func snapshot(fromFramePayload payload: [String: Any]) -> Snapshot? {
        let progress = payload["progress"] as? [String: Any]
        guard let id = (payload["id"] as? String) ?? (progress?["id"] as? String), !id.isEmpty else { return nil }
        let detail = (payload["description"] as? String)
            ?? (progress?["task"] as? String)
            ?? (progress?["assignment"] as? String)
            ?? (payload["task"] as? String)
            ?? (payload["assignment"] as? String)
            ?? ""
        return Snapshot(
            id: id,
            agent: (payload["agent"] as? String) ?? "subagent",
            status: (payload["status"] as? String) ?? (progress?["status"] as? String) ?? "",
            detail: detail,
            sessionFile: payload["sessionFile"] as? String
        )
    }


    /// Plain-text transcript for a document: role-headed blocks, newest messages kept, truncation stated.
    static func render(_ transcript: Transcript, subagentID: String) -> String {
        var out = ["# " + AppLanguage.text("子 Agent 记录 \(subagentID)", en: "Subagent transcript \(subagentID)")]
        if !transcript.sessionFile.isEmpty { out.append("sessionFile: \(transcript.sessionFile)") }
        out.append(AppLanguage.text(
            "共 \(transcript.messages.count) 条消息",
            en: "\(transcript.messages.count) messages"
        ))
        var kept = Array(transcript.messages.suffix(Self.maxRenderedMessages))
        if kept.count < transcript.messages.count {
            out.append(AppLanguage.text(
                "只保留最后 \(kept.count) 条。",
                en: "Only the last \(kept.count) messages are kept."
            ))
        }
        var budget = Self.maxRenderedCharacters
        var blocks: [String] = []
        for message in kept.reversed() {
            let text = String(message.text.prefix(max(budget, 0)))
            guard !text.isEmpty else { break }
            budget -= text.count
            blocks.append("## [\(message.role)]\n\n\(text)")
            if budget <= 0 { break }
        }
        if blocks.count < kept.count {
            out.append(AppLanguage.text(
                "更早的消息因长度上限未展开。",
                en: "Earlier messages are omitted by the length cap."
            ))
        }
        out.append(contentsOf: blocks.reversed())
        return out.joined(separator: "\n\n")
    }


    private static func message(from raw: Any) -> Message? {
        guard let dict = raw as? [String: Any] else { return nil }
        let role = (dict["role"] as? String) ?? "unknown"
        var parts: [String] = []
        if let content = dict["content"] as? String {
            parts.append(content)
        } else if let items = dict["content"] as? [[String: Any]] {
            for item in items {
                if let text = item["text"] as? String, !text.isEmpty {
                    parts.append(text)
                } else if let type = item["type"] as? String {
                    let name = (item["name"] as? String) ?? (item["toolName"] as? String)
                    parts.append(name.map { "[\(type): \($0)]" } ?? "[\(type)]")
                }
            }
        }
        let text = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Message(role: role, text: text.isEmpty ? AppLanguage.text("（空消息）", en: "(empty message)") : text)
    }


    private static func int(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? Double { return Int(value) }
        return nil
    }
}


/// Runtime marker files the host keeps beside one daemon's system prompt, so `cot-tools.ts` can read what the
/// host knows about that daemon's subagents without a request / response round trip of its own.
nonisolated enum PiSubagentMarkers {

    /// `<stem>-subagents.json`: the subagents this daemon has reported so far.
    static func listURL(systemPromptFileURL: URL, key: PiDaemonKey) -> URL {
        systemPromptFileURL
            .deletingLastPathComponent()
            .appending(path: "\(key.fileStem)-subagents.json")
    }


    /// `<stem>-subagent-<slug>.transcript.txt`; `nil` when the id cannot become a safe file name.
    static func transcriptURL(systemPromptFileURL: URL, key: PiDaemonKey, subagentID: String) -> URL? {
        guard let slug = Self.slug(subagentID) else { return nil }
        return systemPromptFileURL
            .deletingLastPathComponent()
            .appending(path: "\(key.fileStem)-subagent-\(slug).transcript.txt")
    }


    /// File-name safe form of a subagent id; `nil` for an empty id or one that could leave the runtime directory.
    static func slug(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else { return nil }
        var out = ""
        for character in trimmed {
            if character.isASCII, character.isLetter || character.isNumber || character == "-" || character == "_" {
                out.append(character)
            } else {
                return nil
            }
        }
        return out.isEmpty ? nil : out
    }


    static func listJSON(_ snapshots: [PiSubagentControl.Snapshot]) -> String {
        let rows = snapshots.map { snapshot in
            [
                "id": snapshot.id,
                "agent": snapshot.agent,
                "status": snapshot.status,
                "detail": snapshot.detail,
                "sessionFile": snapshot.sessionFile ?? "",
            ] as [String: Any]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["subagents": rows]),
              let text = String(data: data, encoding: .utf8)
        else { return "{\"subagents\":[]}" }
        return text
    }
}


/// One subagent command the host runs on the butler's main daemon.
nonisolated struct PiSubagentCommandRequest: Sendable, Equatable {

    enum Kind: String, Sendable {

        case cancel
        case steer
        case transcript
    }

    var kind: Kind
    var subagentID: String
    var message: String = ""
}


/// What one subagent command produced.
nonisolated enum PiSubagentCommandOutcome: Equatable, Sendable {

    /// No warm daemon on that key, or a family without a subagent surface (pi).
    case unavailable
    /// The harness answered `success: false`.
    case rejected(String)
    case snapshots([PiSubagentControl.Snapshot])
    /// `false` when the subagent was not running.
    case cancelled(Bool)
    case steered
    case transcript(PiSubagentControl.Transcript)
}


extension PiHarnessDialect {

    /// Command switching this family's connection to chunked transport (`nil` when it never chunks).
    var protocolNegotiationCommand: String? {
        self == .omp ? PiRPCTransport.negotiationCommandName : nil
    }

    /// Subscription level this family offers for subagent frames (`nil` when it has no subagent surface).
    var subagentSubscriptionLevel: String? {
        self == .omp ? PiSubagentFrame.subscriptionLevel : nil
    }

    /// Whether one blocking dialog is this family's **tool-approval** prompt rather than a question.
    ///
    /// omp raises approvals through the same `extension_ui_request` / `extension_ui_response` channel as
    /// `ask_user` (`select` titled `Allow tool: <name>…`, options `Approve` / `… for this session` / `Deny`).
    /// The host has no approval channel to answer them with, so such a dialog must be denied explicitly
    /// instead of being mistaken for a question whose answer would approve a tool call. pi runs with
    /// `--no-approve` and never raises one.
    func isToolApprovalDialog(title: String, options: [String]) -> Bool {
        guard self == .omp else { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("Allow tool:") else { return false }
        return options.contains { $0.hasPrefix("Approve") } || options.contains("Deny") || options.isEmpty
    }
}


/// Manages the embedded `pi` (`pi-coding-agent`) kernel workspace, gateway `models.json` synthesis,
/// per-bot agent manifests/sessions, headless JSONL streaming runs, and interactive TUI agent launches.
@MainActor @Observable
final class PiKernelManager {
    
    static let shared = PiKernelManager()
    
    static let kernelEnabledConfigKey = "ai.pi.kernelEnabled"
    static let customBinaryConfigKey = "ai.pi.binaryPath"
    static let harnessDialectConfigKey = "ai.harness.dialect"
    static let ompBinaryConfigKey = "ai.omp.binaryPath"
    static let minimumRecommendedVersion = "1.6.0"
    
    /// Copy-ready installation prompt (< 50 lines) users can paste into an AI assistant or run themselves
    /// when `pi` is not yet installed locally.
    nonisolated static let installPrompt: String = """
    请帮我在当前 macOS 环境中安装并验证 Pi 本地内核（@earendil-works/pi-coding-agent），供 CotEditor 调用：

    1. 检查是否已有 `pi` 命令：
       `command -v pi && pi --version`
    2. 如未安装，优先使用官方一键脚本安装（无需 Node 环境，自动固定依赖）：
       `curl -fsSL https://pi.dev/install.sh | sh`
    3. 如网络或环境更适合 npm（需 Node.js >= 22.19），改用：
       `npm install -g --ignore-scripts @earendil-works/pi-coding-agent`
    4. 若已安装但版本较旧，直接升级到最新内核：
       `pi update`
    5. 确保 `~/.local/bin` 或 `~/.pi/bin` 已加入 `~/.zshrc` 的 `PATH`，然后执行：
       `which pi && pi --version`
    6. 返回最终 `pi` 路径与版本号即可，无需在 `~/.pi/agent` 额外手写模型配置（CotEditor 会自动同步 API 网关与 Bot 配置到独立工作区）。
    """
    
    private(set) var piBinaryPath: String?
    private(set) var piVersion: String?
    /// Resolved `omp` binary used when the harness dialect is `omp`.
    private(set) var ompBinaryPath: String?
    private(set) var activeBotRuns: Set<AIBotID> = []
    @ObservationIgnored private var activeBotRunCounts: [AIBotID: Int] = [:]
    private(set) var lastSyncedAt: Date?
    private(set) var syncedProviderCount: Int = 0
    private(set) var syncedBotCount: Int = 0
    
    let agentDirectoryURL: URL
    private let database: CotLocalDatabase
    @ObservationIgnored private var workspaceSyncTask: Task<Void, Never>?
    @ObservationIgnored private var writtenFileCache: [String: Data] = [:]
    @ObservationIgnored private var ensuredDirectoryPaths: Set<String> = []
    @ObservationIgnored private var terminationObserver: (any NSObjectProtocol)?
    /// Injectable harness handle reaped on app termination: production keeps `PiRPCRuntime.shared`, a test
    /// injects any `AgentHarnessSession` so no daemon is ever spawned.
    @ObservationIgnored var harnessSession: any AgentHarnessSession = PiRPCRuntime.shared
    private(set) var workspaceConfigStamp: String = "initial"
    private static let extraBinsLock = NSLock()
    private nonisolated(unsafe) static var cachedNodeRuntimeBins: (expiresAt: TimeInterval, bins: [String])?
    
    var isAvailable: Bool {
        guard let path = self.piBinaryPath else { return false }
        return FileManager.default.isExecutableFile(atPath: path)
    }
    
    var isKernelEnabled: Bool {
        get {
            self.database.bool(forKey: Self.kernelEnabledConfigKey, default: true)
        }
        set {
            self.database.set(newValue, forKey: Self.kernelEnabledConfigKey)
        }
    }

    /// Harness family driving warm RPC turns; unknown or missing values fall back to `pi`.
    var harnessDialect: PiHarnessDialect {
        get {
            let raw = self.database.string(forKey: Self.harnessDialectConfigKey)
            return PiHarnessDialect(rawValue: raw) ?? .pi
        }
        set {
            self.database.set(newValue.rawValue, forKey: Self.harnessDialectConfigKey)
        }
    }
    
    var statusSummary: String {
        if let version = self.piVersion, self.isAvailable {
            return self.isKernelEnabled
                ? "Pi v\(version)"
                : AppLanguage.text("Pi v\(version) · 已暂停", en: "Pi v\(version) · Paused")
        }
        if self.isAvailable {
            return self.isKernelEnabled
                ? AppLanguage.text("Pi 已就绪", en: "Pi Ready")
                : AppLanguage.text("Pi 已暂停", en: "Pi Paused")
        }
        return AppLanguage.text("未安装 Pi", en: "Pi Not Installed")
    }
    
    
    init(customAgentDirectoryURL: URL? = nil, database: CotLocalDatabase = .shared) {
        self.database = database
        if let customAgentDirectoryURL {
            self.agentDirectoryURL = customAgentDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
            self.agentDirectoryURL = appSupport
                .appending(path: "Cot", directoryHint: .isDirectory)
                .appending(path: "PiKernel", directoryHint: .isDirectory)
        }
        
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        if isTesting {
            self.piBinaryPath = Self.discoverPiBinary(customOverride: database.string(forKey: Self.customBinaryConfigKey))
        } else {
            self.piBinaryPath = nil
            self.terminationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    await self?.shutdownHarnessForTermination()
                }
            }
            Task { @MainActor [weak self] in
                await self?.refreshEnvironment()
            }
        }
    }
    
    
    // MARK: Binary Discovery & Runtime Environment
    
    nonisolated static func discoverPiBinary(customOverride: String? = nil) -> String? {
        Self.discoverHarnessBinary(
            executableName: "pi",
            miseInstallDirectoryName: "npm-earendil-works-pi-coding-agent",
            miseDirectoryFilter: "pi",
            customOverride: customOverride
        )
    }


    /// Discovers the `omp` binary, mirroring `discoverPiBinary`'s candidate order and mise scan.
    nonisolated static func discoverOmpBinary(customOverride: String? = nil) -> String? {
        Self.discoverHarnessBinary(
            executableName: "omp",
            miseInstallDirectoryName: "npm-oh-my-pi-pi-coding-agent",
            miseDirectoryFilter: "omp",
            customOverride: customOverride
        )
    }


    /// Shared discovery for both harness families: an executable custom override, then the fixed candidate
    /// list, then every `PATH` entry, then a mise-installs scan. The candidate order is part of the
    /// contract — `pi` resolves through exactly the list it used before this was parameterized.
    nonisolated static func discoverHarnessBinary(
        executableName: String,
        miseInstallDirectoryName: String,
        miseDirectoryFilter: String,
        customOverride: String? = nil,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false),
        pathEnvironment: String? = ProcessInfo.processInfo.environment["PATH"],
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        if let custom = customOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           isExecutable(custom)
        {
            return custom
        }

        var candidates: [String] = [
            "\(home)/.\(executableName)/bin/\(executableName)",
            "\(home)/.local/bin/\(executableName)",
            "\(home)/.local/share/mise/shims/\(executableName)",
            "\(home)/.local/share/mise/installs/\(miseInstallDirectoryName)/latest/bin/\(executableName)",
            "\(home)/.bun/bin/\(executableName)",
            "\(home)/.volta/bin/\(executableName)",
            "\(home)/.nix-profile/bin/\(executableName)",
            "\(home)/.npm-global/bin/\(executableName)",
            "/opt/homebrew/bin/\(executableName)",
            "/usr/local/bin/\(executableName)",
        ]

        if let pathEnv = pathEnvironment {
            for entry in pathEnv.split(separator: ":") {
                candidates.append("\(entry)/\(executableName)")
            }
        }

        // Check mise installs directory (both `latest` and versioned subdirectories)
        let miseRoot = URL(filePath: "\(home)/.local/share/mise/installs", directoryHint: .isDirectory)
        if let subdirs = try? FileManager.default.contentsOfDirectory(at: miseRoot, includingPropertiesForKeys: nil) {
            for dir in subdirs where dir.lastPathComponent.localizedCaseInsensitiveContains(miseDirectoryFilter) {
                candidates.append(dir.appending(path: "latest/bin/\(executableName)").path(percentEncoded: false))
                if let versions = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for ver in versions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                        candidates.append(ver.appending(path: "bin/\(executableName)").path(percentEncoded: false))
                    }
                }
            }
        }

        for candidate in candidates {
            if isExecutable(candidate) {
                return candidate
            }
        }
        return nil
    }
    
    
    /// Augments `PATH` for GUI-launched macOS apps so `#!/usr/bin/env node` / Bun / mise shims resolve reliably.
    nonisolated static func augmentedRuntimeEnvironment(
        binaryPath: String? = nil,
        agentDirectoryPath: String? = nil,
        databasePath: String? = nil,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path(percentEncoded: false)
        var extraBins: [String] = []
        if let binaryPath {
            let parent = URL(filePath: binaryPath).deletingLastPathComponent().path(percentEncoded: false)
            if !parent.isEmpty { extraBins.append(parent) }
        }
        extraBins.append(contentsOf: [
            "\(home)/.pi/bin",
            "\(home)/.local/bin",
            "\(home)/.local/share/mise/shims",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/.fnm/current/bin",
            "\(home)/.nix-profile/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
        ])
        
        // Include mise/nvm Node runtimes if present for npm-installed Pi 1.6+ (`#!/usr/bin/env node`), cached 60s.
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let nodeBins: [String] = {
            Self.extraBinsLock.lock()
            if let cached = Self.cachedNodeRuntimeBins, nowUptime < cached.expiresAt {
                let bins = cached.bins
                Self.extraBinsLock.unlock()
                return bins
            }
            Self.extraBinsLock.unlock()
            
            var discovered: [String] = []
            let miseNodeDir = URL(filePath: "\(home)/.local/share/mise/installs/node", directoryHint: .isDirectory)
            if let versions = try? fm.contentsOfDirectory(at: miseNodeDir, includingPropertiesForKeys: nil) {
                for ver in versions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                    discovered.append(ver.appending(path: "bin").path(percentEncoded: false))
                }
            }
            let nvmNodeDir = URL(filePath: "\(home)/.nvm/versions/node", directoryHint: .isDirectory)
            if let versions = try? fm.contentsOfDirectory(at: nvmNodeDir, includingPropertiesForKeys: nil) {
                for ver in versions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                    discovered.append(ver.appending(path: "bin").path(percentEncoded: false))
                }
            }
            Self.extraBinsLock.lock()
            Self.cachedNodeRuntimeBins = (nowUptime + 60.0, discovered)
            Self.extraBinsLock.unlock()
            return discovered
        }()
        extraBins.append(contentsOf: nodeBins)
        
        let existingPath = base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        var seen = Set<String>()
        var merged: [String] = []
        for entry in extraBins + existingPath.split(separator: ":").map(String.init) {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            merged.append(trimmed)
        }
        
        var env = base
        env["PATH"] = merged.joined(separator: ":")
        if let agentDirectoryPath {
            env["PI_CODING_AGENT_DIR"] = agentDirectoryPath
        }
        env["PI_OFFLINE"] = "1"
        env["PI_SKIP_VERSION_CHECK"] = "1"
        env["PI_TELEMETRY"] = "0"
        if let databasePath, !databasePath.isEmpty {
            env["COT_DB_PATH"] = databasePath
        }
        return env
    }
    
    
    func refreshEnvironment() async {
        let custom = self.database.string(forKey: Self.customBinaryConfigKey)
        let dbPath = self.database.databaseURL.path(percentEncoded: false)
        let resolvedPath = await Task.detached(priority: .utility) {
            Self.discoverPiBinary(customOverride: custom)
        }.value
        self.piBinaryPath = resolvedPath
        
        guard let resolvedPath else {
            self.piVersion = nil
            _ = try? self.syncWorkspace()
            return
        }
        
        let detectedVersion = await Task.detached(priority: .utility) { () -> String? in
            let proc = Process()
            proc.executableURL = URL(filePath: resolvedPath)
            proc.arguments = ["--version"]
            proc.environment = Self.augmentedRuntimeEnvironment(binaryPath: resolvedPath, databasePath: dbPath)
            let outPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = Pipe()
            do {
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { return nil }
                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                return String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return nil
            }
        }.value
        
        if let detectedVersion, !detectedVersion.isEmpty {
            self.piVersion = detectedVersion
        }
        _ = try? self.syncWorkspace()
    }
    
    
    // MARK: Gateway & Bot Workspace Synchronization
    
    nonisolated static func providerID(for profile: AIEndpointProfile) -> String {
        let compact = profile.id.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return "cot-gw-\(compact.prefix(10))"
    }
    
    
    nonisolated static func piAPIType(for endpoint: AIEndpoint) -> String {
        switch endpoint {
            case .openAIChatCompletions, .ollama:
                "openai-completions"
            case .openAIResponses:
                "openai-responses"
            case .anthropicMessages:
                "anthropic-messages"
            case .googleGemini:
                "google-generative-ai"
        }
    }
    
    
    nonisolated static func normalizedPiBaseURL(_ rawBaseURL: String, endpoint: AIEndpoint) -> String {
        var url = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty {
            url = endpoint.defaultBaseURL
        }
        while url.hasSuffix("/") {
            url.removeLast()
        }
        for op in ["/chat/completions", "/responses", "/messages"] {
            if url.hasSuffix(op) {
                url.removeLast(op.count)
                break
            }
        }
        if endpoint == .anthropicMessages {
            // `@anthropic-ai/sdk` inside Pi's `anthropic-messages` provider always appends `/v1/messages`.
            if url.hasSuffix("/v1") {
                url.removeLast(3)
            }
        } else if endpoint == .ollama, !url.hasSuffix("/v1") {
            url += "/v1"
        }
        return url
    }
    
    
    /// Debounces non-urgent `syncWorkspace()` calls so rapid memory/bot edits coalesce into one write.
    func scheduleWorkspaceSync(delayMs: Int = 250) {
        self.workspaceSyncTask?.cancel()
        self.workspaceSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(max(10, delayMs)))
            guard let self, !Task.isCancelled else { return }
            self.workspaceSyncTask = nil
            _ = try? self.syncWorkspace()
        }
    }
    
    
    private func ensureDirectory(_ url: URL, fileManager: FileManager = .default) throws {
        let path = url.path(percentEncoded: false)
        if self.ensuredDirectoryPaths.contains(path), fileManager.fileExists(atPath: path) {
            return
        }
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        self.ensuredDirectoryPaths.insert(path)
    }
    
    
    @discardableResult
    private func writeIfChanged(
        _ data: Data,
        to url: URL,
        permissions: Int? = nil,
        fileManager: FileManager = .default
    ) throws -> Bool {
        let path = url.path(percentEncoded: false)
        if self.writtenFileCache[path] == data, fileManager.fileExists(atPath: path) {
            return false
        }
        try data.write(to: url, options: .atomic)
        if let permissions {
            try? fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
        }
        self.writtenFileCache[path] = data
        return true
    }
    
    
    /// Synchronizes all configured API Gateways and Bots into `<agentDirectoryURL>/models.json`,
    /// `auth.json` (`0o600`), and `agents/<botID>/` manifests + `SYSTEM.md` instructions.
    @discardableResult
    func syncWorkspace(
        endpoints: [AIEndpointProfile]? = nil,
        botStore: AIBotStore? = nil,
        keyLookup: ((AIEndpointProfile) -> String)? = nil
    ) throws -> PiWorkspaceSyncSummary {
        
        let fm = FileManager.default
        let resolvedEndpoints = endpoints ?? AIEndpointStore.profiles
        let resolvedBotStore = botStore ?? AIBotStore.shared
        let activeID = AIEndpointStore.activeID ?? resolvedEndpoints.first?.id
        let activeEndpoint = resolvedEndpoints.first(where: { $0.id == activeID }) ?? resolvedEndpoints.first
        let globalPersona = self.database.aiPersona.trimmingCharacters(in: .whitespacesAndNewlines)
        let kycContext = CotMemoryStore.shared.compiledKYCContext()
        let workspaceContext = CotAgentCoordinator.shared.workspaceContextSummary()
        
        try self.ensureDirectory(self.agentDirectoryURL, fileManager: fm)
        let agentsDir = self.agentDirectoryURL.appending(path: "agents", directoryHint: .isDirectory)
        let sessionsDir = self.agentDirectoryURL.appending(path: "sessions", directoryHint: .isDirectory)
        let extensionsDir = self.agentDirectoryURL.appending(path: "extensions", directoryHint: .isDirectory)
        let runtimeDir = self.agentDirectoryURL.appending(path: "runtime", directoryHint: .isDirectory)
        let workspaceDir = self.agentDirectoryURL.appending(path: "workspace", directoryHint: .isDirectory)
        try self.ensureDirectory(agentsDir, fileManager: fm)
        try self.ensureDirectory(sessionsDir, fileManager: fm)
        try self.ensureDirectory(extensionsDir, fileManager: fm)
        try self.ensureDirectory(runtimeDir, fileManager: fm)
        try self.ensureDirectory(workspaceDir, fileManager: fm)
        
        // Collect extra model overrides referenced by individual Bots
        var extraModelsByEndpoint: [UUID: Set<String>] = [:]
        for botID in AIBotID.allCases {
            let cfg = resolvedBotStore.config(for: botID)
            let overrideModel = cfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !overrideModel.isEmpty else { continue }
            if let epID = cfg.endpointID ?? activeEndpoint?.id {
                extraModelsByEndpoint[epID, default: []].insert(overrideModel)
            }
        }
        
        var providersDict: [String: Any] = [:]
        var authDict: [String: Any] = [:]
        var totalModels = 0
        
        for profile in resolvedEndpoints {
            let pid = Self.providerID(for: profile)
            let wireEndpoint = profile.configuration(apiKey: "").wireConfiguration.endpoint
            let apiType = Self.piAPIType(for: wireEndpoint)
            let baseURL = Self.normalizedPiBaseURL(profile.baseURL, endpoint: wireEndpoint)
            guard !baseURL.isEmpty else { continue }
            
            var seenModelIDs: Set<String> = []
            var modelEntries: [[String: Any]] = []
            let candidates = profile.availableModelIDs
                + Array(extraModelsByEndpoint[profile.id] ?? [])
                + (profile.provider == .custom ? [] : ([profile.provider.defaultModel] + profile.provider.recommendedModels))
            
            for rawModel in candidates {
                let mid = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !mid.isEmpty, seenModelIDs.insert(mid).inserted else { continue }
                var modelEntry: [String: Any] = [
                    "id": mid,
                    "name": mid,
                    "reasoning": Self.isReasoningModelID(mid),
                    "input": ["text", "image"],
                    "contextWindow": 128_000,
                    "maxTokens": 16_384,
                    "cost": [
                        "input": 0,
                        "output": 0,
                        "cacheRead": 0,
                        "cacheWrite": 0,
                    ],
                ]
                var perModelCfg = profile.configuration(apiKey: "")
                perModelCfg.model = mid
                let perModelWireEndpoint = perModelCfg.wireConfiguration.endpoint
                if perModelWireEndpoint != wireEndpoint {
                    modelEntry["api"] = Self.piAPIType(for: perModelWireEndpoint)
                    let perModelBaseURL = Self.normalizedPiBaseURL(profile.baseURL, endpoint: perModelWireEndpoint)
                    if !perModelBaseURL.isEmpty, perModelBaseURL != baseURL {
                        modelEntry["baseUrl"] = perModelBaseURL
                    }
                }
                modelEntries.append(modelEntry)
                totalModels += 1
            }
            
            var providerObj: [String: Any] = [
                "name": profile.displayName,
                "baseUrl": baseURL,
                "api": apiType,
                "models": modelEntries,
            ]
            if wireEndpoint == .openAIChatCompletions || wireEndpoint == .openAIResponses {
                providerObj["authHeader"] = true
            }
            var sanitizedHeaders: [String: String] = [:]
            for (rawKey, rawValue) in profile.customHeaders {
                let k = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
                let v = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.isEmpty, !v.isEmpty else { continue }
                sanitizedHeaders[k] = v
            }
            if profile.provider == .openCodeGo, sanitizedHeaders["x-opencode-session"] == nil {
                sanitizedHeaders["x-opencode-session"] = "coteditor-go-session"
            }
            if !sanitizedHeaders.isEmpty {
                providerObj["headers"] = sanitizedHeaders
            }
            providersDict[pid] = providerObj
            
            let resolvedKey = (keyLookup?(profile) ?? AIEndpointStore.apiKey(for: profile))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveKey = resolvedKey.isEmpty && wireEndpoint == .ollama ? "ollama" : resolvedKey
            if !effectiveKey.isEmpty {
                authDict[pid] = [
                    "type": "api_key",
                    "key": effectiveKey,
                ]
            }
        }
        
        var didWriteAnyFile = false
        var didWriteRuntimeConfig = false
        let modelsPayload: [String: Any] = [
            "$schema": "https://pi.dev/schemas/models.schema.json",
            "providers": providersDict,
        ]
        let modelsData = try JSONSerialization.data(withJSONObject: modelsPayload, options: [.prettyPrinted, .sortedKeys])
        if try self.writeIfChanged(modelsData, to: self.agentDirectoryURL.appending(path: "models.json"), fileManager: fm) {
            didWriteAnyFile = true
            didWriteRuntimeConfig = true
        }
        
        // Write auth.json with strict owner-only 0o600 permissions
        let authURL = self.agentDirectoryURL.appending(path: "auth.json")
        let authData = try JSONSerialization.data(withJSONObject: authDict, options: [.prettyPrinted, .sortedKeys])
        if try self.writeIfChanged(authData, to: authURL, permissions: 0o600, fileManager: fm) {
            didWriteAnyFile = true
            didWriteRuntimeConfig = true
        }
        
        // Write native CotEditor Pi extension (`extensions/cot-tools.ts`) for live quotes, news, search, DB & UI control
        let cotToolsURL = extensionsDir.appending(path: PiCotToolsExtension.filename)
        if try self.writeIfChanged(Data(PiCotToolsExtension.source.utf8), to: cotToolsURL, fileManager: fm) {
            didWriteAnyFile = true
            didWriteRuntimeConfig = true
        }
        if didWriteRuntimeConfig || self.workspaceConfigStamp == "initial" {
            self.workspaceConfigStamp = UUID().uuidString
        }
        
        // Write Pi 1.6+ schema-compliant settings.json (quiet startup, no slow auto-retry loops during headless runs)
        let settingsPayload: [String: Any] = [
            "$schema": "https://pi.dev/schemas/settings.schema.json",
            "quietStartup": true,
            "lastChangelogVersion": self.piVersion ?? Self.minimumRecommendedVersion,
            "retry": [
                "enabled": false,
            ],
        ]
        if let settingsData = try? JSONSerialization.data(withJSONObject: settingsPayload, options: [.prettyPrinted, .sortedKeys]) {
            if (try? self.writeIfChanged(settingsData, to: self.agentDirectoryURL.appending(path: "settings.json"), fileManager: fm)) == true {
                didWriteAnyFile = true
            }
        }
        
        // Write live CotEditor perception & SQLite control contract for autonomous Pi runs
        let dbFilePath = self.database.databaseURL.path(percentEncoded: false)
        let cotContextDoc = """
        # CotEditor Live Perception & Takeover Contract
        
        - `COT_DB_PATH`: `\(dbFilePath)`
        - Core SQLite tables:
          - `documents (id, title, file_path, syntax, content, group_name, updated_at)`
          - `user_kyc_memories (id, dimension, fact_key, title, detail, confidence, is_pinned)`
          - `user_watchlist_stocks (instrument_id, namespace, symbol, name, eastmoney_secid, tencent_code, last_price, last_change_pct)`
          - `user_podcasts (id, platform, title, show_name, source_url, audio_url, playback_position_sec, is_saved)`
          - `user_followed_feeds (id, title, site_url, feed_url, category)`
          - `user_followed_creators (id, platform, handle, display_name, profile_url, focus_tags)`
          - `workspace_live_state (slot, payload_json, updated_at)`
          - `agent_command_queue (action_type, payload_json, status='pending')` — insert JSON rows (`convert_tab`, `open_board`, `open_document`, `upsert_memory`, `watch_stock`, `play_podcast`, `follow_feed`, `follow_creator`, `update_bot`) to drive the live editor UI.
        
        \(kycContext)
        
        \(workspaceContext.isEmpty ? "" : "## 实时工作区上下文\n\(workspaceContext)")
        """
        if (try? self.writeIfChanged(Data(cotContextDoc.utf8), to: self.agentDirectoryURL.appending(path: "COT_CONTEXT.md"), fileManager: fm)) == true {
            didWriteAnyFile = true
        }
        
        // Write per-bot agent workspace (SYSTEM.md + bot-manifest.json + session directory)
        for botID in AIBotID.allCases {
            let botCfg = resolvedBotStore.config(for: botID)
            let botDir = agentsDir.appending(path: botID.rawValue, directoryHint: .isDirectory)
            let botSessionDir = sessionsDir.appending(path: botID.rawValue, directoryHint: .isDirectory)
            try self.ensureDirectory(botDir, fileManager: fm)
            try self.ensureDirectory(botSessionDir, fileManager: fm)
            
            let customPersona = botCfg.customPersona.trimmingCharacters(in: .whitespacesAndNewlines)
            // Every bot reads its own `SOUL.md` / `MEMORY.md`; the DB persona only stands in when it has no folder.
            CotMemoryStore.shared.ensureBotWorkspace(botID)
            let soul = CotMemoryStore.shared.soul(botID)
            let effectivePersona = soul ?? (customPersona.isEmpty ? globalPersona : customPersona)
            let stagePrompt = resolvedBotStore.systemPrompt(for: botID)
            let memoryContext = CotMemoryStore.shared.compiledKYCContext(botID: botID)
            let promptParts = [effectivePersona, memoryContext, stagePrompt].filter { !$0.isEmpty }
            let fullPrompt = promptParts.joined(separator: "\n\n")
            if try self.writeIfChanged(Data(fullPrompt.utf8), to: botDir.appending(path: "SYSTEM.md"), fileManager: fm) {
                didWriteAnyFile = true
            }
            
            let targetEndpoint = botCfg.endpointID.flatMap { id in resolvedEndpoints.first(where: { $0.id == id }) } ?? activeEndpoint
            let effectiveModel = botCfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (targetEndpoint?.displayModel ?? "")
                : botCfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            let character = AIGijinkaCharacter.resolve(
                modelName: effectiveModel,
                endpointName: targetEndpoint?.displayName,
                baseURL: targetEndpoint?.baseURL
            )
            let artwork = character?.artwork(for: botID, variantOverride: botCfg.artworkVariantIndex)
            let toolProfile = botCfg.effectiveToolProfile(for: botID)
            
            let manifest: [String: Any] = [
                "id": botID.rawValue,
                "handle": botID.handle,
                "displayName": botID.displayName,
                "isEnabled": botCfg.isEnabled,
                "provider": targetEndpoint.map(Self.providerID(for:)) ?? "",
                "gatewayName": targetEndpoint?.displayName ?? "",
                "model": effectiveModel,
                "personaBrand": character?.brand ?? "",
                "artworkID": artwork?.id ?? "",
                "toolProfile": toolProfile.rawValue,
            ]
            let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            if try self.writeIfChanged(manifestData, to: botDir.appending(path: "bot-manifest.json"), fileManager: fm) {
                didWriteAnyFile = true
            }
        }
        
        if didWriteAnyFile || self.lastSyncedAt == nil || self.syncedProviderCount != providersDict.count || self.syncedBotCount != AIBotID.allCases.count {
            self.syncedProviderCount = providersDict.count
            self.syncedBotCount = AIBotID.allCases.count
            self.lastSyncedAt = Date()
        }
        
        return PiWorkspaceSyncSummary(
            agentDirectory: self.agentDirectoryURL,
            providerCount: providersDict.count,
            modelCount: totalModels,
            botCount: AIBotID.allCases.count
        )
    }
    
    
    nonisolated static func isReasoningModelID(_ modelID: String) -> Bool {
        let lower = modelID.lowercased()
        let markers = [
            "reasoner", "deepseek-r1", "deepseek-v4", "gpt-5", "gpt-6",
            "o1", "o3", "o4", "claude-3-7", "claude-4", "claude-opus-4", "claude-sonnet-4",
            "gemini-2.5", "gemini-3", "qwen4", "qwq", "thinking",
        ]
        return markers.contains { lower.contains($0) }
    }
    
    
    /// Stateful accumulator for Pi 1.6+ delta-only JSONL event streams (`--mode json` / `--mode rpc`).
    nonisolated struct JSONLStreamState: Sendable {
        var textBlocks: [Int: String] = [:]
        var thinkingBlocks: [Int: String] = [:]
        var finalAssistantText: String?
        var errorMessage: String?
        var activeToolName: String?
        var completedTools: [String] = []
        var isSettled: Bool = false
        
        var streamedText: String {
            if self.textBlocks.count <= 1 {
                return self.textBlocks.values.first ?? ""
            }
            return self.textBlocks.keys.sorted().compactMap { self.textBlocks[$0] }.joined()
        }
        
        var streamedThinking: String {
            self.thinkingBlocks.keys.sorted().compactMap { self.thinkingBlocks[$0] }.joined()
        }
        
        var resolvedOutput: String {
            (self.finalAssistantText ?? self.streamedText).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        mutating func ingest(
            _ json: [String: Any],
            includePartialUpdates: Bool = true
        ) -> (partialSnapshot: String?, toolHint: String?) {
            guard let eventType = json["type"] as? String else { return (nil, nil) }
            switch eventType {
                case "message_update":
                    if let assistantEvent = json["assistantMessageEvent"] as? [String: Any],
                       let subType = assistantEvent["type"] as? String
                    {
                        let idx = assistantEvent["contentIndex"] as? Int ?? 0
                        switch subType {
                            case "thinking_delta":
                                if let delta = assistantEvent["delta"] as? String, !delta.isEmpty {
                                    self.thinkingBlocks[idx, default: ""] += delta
                                }
                            case "thinking_end":
                                if let content = assistantEvent["content"] as? String {
                                    self.thinkingBlocks[idx] = content
                                }
                            case "text_delta":
                                if let delta = assistantEvent["delta"] as? String, !delta.isEmpty {
                                    self.textBlocks[idx, default: ""] += delta
                                    return (includePartialUpdates ? self.streamedText : nil, nil)
                                }
                            case "text_end":
                                if let content = assistantEvent["content"] as? String {
                                    self.textBlocks[idx] = content
                                    return (includePartialUpdates ? self.streamedText : nil, nil)
                                }
                            case "error":
                                if let errStr = assistantEvent["error"] as? String, !errStr.isEmpty {
                                    self.errorMessage = errStr
                                } else if let errObj = assistantEvent["error"] as? [String: Any],
                                          let errMsg = errObj["errorMessage"] as? String, !errMsg.isEmpty
                                {
                                    self.errorMessage = errMsg
                                }
                            default:
                                break
                        }
                    }
                    
                case "tool_execution_start":
                    if let toolName = json["toolName"] as? String, !toolName.isEmpty {
                        self.activeToolName = toolName
                        if includePartialUpdates, self.textBlocks.values.allSatisfy(\.isEmpty) {
                            return (nil, "▸ Pi Agent 正在执行工具 `\(toolName)`…\n")
                        }
                    }
                    
                case "tool_execution_end":
                    if let toolName = json["toolName"] as? String, !toolName.isEmpty {
                        self.completedTools.append(toolName)
                        if self.activeToolName == toolName {
                            self.activeToolName = nil
                        }
                    }
                    
                case "message_end":
                    if let message = json["message"] as? [String: Any],
                       (message["role"] as? String) == "assistant"
                    {
                        if let errMsg = message["errorMessage"] as? String, !errMsg.isEmpty {
                            self.errorMessage = errMsg
                        }
                        if let blocks = message["content"] as? [[String: Any]] {
                            let joined = blocks.compactMap { block -> String? in
                                guard (block["type"] as? String) == "text" else { return nil }
                                return block["text"] as? String
                            }.joined()
                            if !joined.isEmpty {
                                self.finalAssistantText = joined
                                return (includePartialUpdates ? joined : nil, nil)
                            }
                        }
                    }
                    
                case "auto_retry_end":
                    if (json["success"] as? Bool) == false,
                       let finalErr = json["finalError"] as? String, !finalErr.isEmpty
                    {
                        self.errorMessage = finalErr
                    }
                    
                case "agent_settled":
                    self.isSettled = true
                    
                default:
                    break
            }
            return (nil, nil)
        }
    }
    
    
    // MARK: Active Run Ref-Counting
    
    private func beginBotRun(_ botID: AIBotID) {
        let next = (self.activeBotRunCounts[botID] ?? 0) + 1
        self.activeBotRunCounts[botID] = next
        if !self.activeBotRuns.contains(botID) {
            self.activeBotRuns.insert(botID)
        }
    }
    
    
    private func endBotRun(_ botID: AIBotID) {
        let next = max(0, (self.activeBotRunCounts[botID] ?? 1) - 1)
        if next == 0 {
            self.activeBotRunCounts.removeValue(forKey: botID)
            self.activeBotRuns.remove(botID)
        } else {
            self.activeBotRunCounts[botID] = next
        }
    }
    
    
    // MARK: Headless Pi JSONL Streaming Execution
    
    /// Determines whether `AIService` should route a single-shot Bot call through a cold-booted `pi --mode json -p` subprocess.
    ///
    /// Persistent multi-turn agents (Chief Butler & NEWS Companion) run directly on warm `PiRPCRuntime` via `runRPCTurn(...)`,
    /// and interactive coding/file agents launch inside Terminal via `launchBotInFrontmostTerminal(...)`.
    /// Single-shot editor text/JSON/HTML transforms (`AIAction` bots) stay on direct `AIClient` SSE so they stream immediately
    /// without 2s Node cold-boot latency or autonomous filesystem/shell tools hijacking structured outputs.
    func shouldRouteThroughKernel(for botID: AIBotID, hasImages: Bool) -> Bool {
        _ = botID
        _ = hasImages
        return false
    }
    
    
    /// Executes a Bot task on the `pi` kernel in `--mode json -p` mode, streaming deltas progressively,
    /// with safe non-root working directory, temp system-prompt file, cooperative cancellation, and a hard timeout.
    func runBot(
        _ botID: AIBotID,
        systemPrompt: String,
        userPrompt: String,
        endpointProfile: AIEndpointProfile,
        configuration: AIConfiguration,
        workingDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 90,
        onPartial: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> String {
        
        if self.piBinaryPath == nil {
            self.piBinaryPath = Self.discoverPiBinary(customOverride: self.database.string(forKey: Self.customBinaryConfigKey))
        }
        guard let binaryPath = self.piBinaryPath, FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw AIError.http(status: 503, message: AppLanguage.text("未找到 pi 可执行文件", en: "pi executable not found"))
        }
        
        _ = try? self.syncWorkspace()
        
        let providerID = Self.providerID(for: endpointProfile)
        let modelID = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let botConfig = AIBotStore.shared.config(for: botID)
        let toolProfile = botConfig.effectiveToolProfile(for: botID)
        let sessionDir = self.agentDirectoryURL
            .appending(path: "sessions", directoryHint: .isDirectory)
            .appending(path: botID.rawValue, directoryHint: .isDirectory)
        let runtimeDir = self.agentDirectoryURL
            .appending(path: "runtime", directoryHint: .isDirectory)
        try? self.ensureDirectory(runtimeDir)
        let tempPromptURL = runtimeDir.appending(path: "bot-\(botID.rawValue)-\(UUID().uuidString).md")
        let systemPromptArg: String
        if (try? Data(systemPrompt.utf8).write(to: tempPromptURL, options: .atomic)) != nil {
            systemPromptArg = tempPromptURL.path(percentEncoded: false)
        } else {
            systemPromptArg = systemPrompt
        }
        defer { try? FileManager.default.removeItem(at: tempPromptURL) }
        
        let safeWorkingDir = PiRPCRuntime.safeWorkingDirectory(
            preferred: workingDirectory,
            agentDirectoryURL: self.agentDirectoryURL
        )
        let agentDirPath = self.agentDirectoryURL.path(percentEncoded: false)
        let apiKey = configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let thinking = configuration.reasoningEffort?.trimmingCharacters(in: .whitespacesAndNewlines)
        
        var args: [String] = [
            "--mode", "json",
            "-p",
            "--offline",
            "--no-extensions",
            "--no-mcp",
            "--no-skills",
            "--no-prompt-templates",
            "--no-themes",
            "--provider", providerID,
            "--model", modelID,
            "--system-prompt", systemPromptArg,
        ]
        if let thinking, !thinking.isEmpty {
            args.append(contentsOf: ["--thinking", thinking])
        }
        if toolProfile == .pureChat {
            args.append("--no-context-files")
            args.append("--no-session")
        } else {
            args.append(contentsOf: ["--session-dir", sessionDir.path(percentEncoded: false)])
            args.append("--no-approve")
        }
        args.append(contentsOf: toolProfile.cliArguments)
        if !apiKey.isEmpty {
            args.append(contentsOf: ["--api-key", apiKey])
        }
        args.append("--")
        args.append(userPrompt)
        
        self.beginBotRun(botID)
        defer { self.endBotRun(botID) }
        
        let dbPath = self.database.databaseURL.path(percentEncoded: false)
        let clampedTimeout = max(5, timeoutSeconds)
        
        final class RunControl: @unchecked Sendable {
            private let lock = NSLock()
            private var terminated = false
            private var timedOutFlag = false
            private var process: Process?
            private var stdoutHandle: FileHandle?
            private var finishStream: (() -> Void)?
            
            var didTimeout: Bool {
                self.lock.lock()
                defer { self.lock.unlock() }
                return self.timedOutFlag
            }
            
            func attach(process: Process, stdoutHandle: FileHandle, finishStream: @escaping () -> Void) {
                self.lock.lock()
                self.process = process
                self.stdoutHandle = stdoutHandle
                self.finishStream = finishStream
                let alreadyTerminated = self.terminated
                self.lock.unlock()
                if alreadyTerminated {
                    self.stop(asTimeout: false)
                }
            }
            
            func stop(asTimeout: Bool) {
                self.lock.lock()
                if asTimeout { self.timedOutFlag = true }
                let proc = self.process
                let handle = self.stdoutHandle
                let finish = self.finishStream
                let wasTerminated = self.terminated
                self.terminated = true
                self.lock.unlock()
                
                handle?.readabilityHandler = nil
                finish?()
                
                guard !wasTerminated, let proc else { return }
                if proc.isRunning {
                    let pid = proc.processIdentifier
                    proc.terminate()
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2) {
                        if proc.isRunning, pid > 0 {
                            _ = Darwin.kill(pid, SIGKILL)
                        }
                    }
                }
            }
        }
        
        let control = RunControl()
        
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                let process = Process()
                process.executableURL = URL(filePath: binaryPath)
                process.arguments = args
                process.currentDirectoryURL = safeWorkingDir
                process.environment = Self.augmentedRuntimeEnvironment(
                    binaryPath: binaryPath,
                    agentDirectoryPath: agentDirPath,
                    databasePath: dbPath
                )
                
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice
                
                let stdoutHandle = stdoutPipe.fileHandleForReading
                let stderrHandle = stderrPipe.fileHandleForReading
                
                let stream = AsyncStream<Data> { continuation in
                    stdoutHandle.readabilityHandler = { handle in
                        let data = handle.availableData
                        if data.isEmpty {
                            handle.readabilityHandler = nil
                            continuation.finish()
                        } else {
                            continuation.yield(data)
                        }
                    }
                    control.attach(process: process, stdoutHandle: stdoutHandle) {
                        continuation.finish()
                    }
                }
                
                let stderrTask = Task.detached(priority: .utility) { () -> Data in
                    stderrHandle.readDataToEndOfFile()
                }
                
                do {
                    try process.run()
                } catch {
                    control.stop(asTimeout: false)
                    stderrTask.cancel()
                    throw error
                }
                
                let timeoutTask = Task.detached(priority: .utility) {
                    try? await Task.sleep(for: .seconds(clampedTimeout))
                    guard !Task.isCancelled else { return }
                    control.stop(asTimeout: true)
                }
                defer {
                    timeoutTask.cancel()
                    stdoutHandle.readabilityHandler = nil
                }
                
                var lineBuffer = Data()
                var streamState = JSONLStreamState()
                var lastEmitUptime: TimeInterval = 0
                var pendingPartial: String?
                
                for await chunk in stream {
                    if Task.isCancelled {
                        control.stop(asTimeout: false)
                        stderrTask.cancel()
                        throw CancellationError()
                    }
                    lineBuffer.append(chunk)
                    
                    // Strict LF framing per Pi 1.6+ JSONL protocol specification
                    var recordStart = lineBuffer.startIndex
                    while let newlineIndex = lineBuffer[recordStart...].firstIndex(of: 0x0A) {
                        var recordBytes = lineBuffer.subdata(in: recordStart..<newlineIndex)
                        recordStart = lineBuffer.index(after: newlineIndex)
                        if recordBytes.last == 0x0D {
                            recordBytes.removeLast()
                        }
                        guard !recordBytes.isEmpty,
                              let json = try? JSONSerialization.jsonObject(with: recordBytes) as? [String: Any]
                        else { continue }
                        
                        let update = streamState.ingest(json, includePartialUpdates: onPartial != nil)
                        if let onPartial, let snapshot = update.partialSnapshot ?? update.toolHint {
                            let now = ProcessInfo.processInfo.systemUptime
                            if now - lastEmitUptime >= 0.035 {
                                lastEmitUptime = now
                                pendingPartial = nil
                                await MainActor.run { onPartial(snapshot) }
                            } else {
                                pendingPartial = snapshot
                            }
                        }
                    }
                    lineBuffer.removeSubrange(..<recordStart)
                }
                
                if control.didTimeout {
                    stderrTask.cancel()
                    throw AIError.http(
                        status: 504,
                        message: AppLanguage.text(
                            "Pi 内核执行超时（超过 \(Int(clampedTimeout)) 秒）",
                            en: "Pi kernel execution timed out after \(Int(clampedTimeout))s"
                        )
                    )
                }
                if Task.isCancelled {
                    control.stop(asTimeout: false)
                    stderrTask.cancel()
                    throw CancellationError()
                }
                
                if let onPartial, let trailing = pendingPartial {
                    await MainActor.run { onPartial(trailing) }
                }
                
                if process.isRunning {
                    process.waitUntilExit()
                }
                let stderrData = await stderrTask.value
                let stderrString = String(data: stderrData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                
                let resolvedOutput = streamState.resolvedOutput
                if !resolvedOutput.isEmpty {
                    return resolvedOutput
                }
                if let errMsg = streamState.errorMessage, !errMsg.isEmpty {
                    throw AIError.http(status: 502, message: errMsg)
                }
                if process.terminationStatus != 0 {
                    let detail = stderrString.isEmpty ? "exit \(process.terminationStatus)" : stderrString
                    throw AIError.http(status: 502, message: "Pi 内核执行失败：\(detail)")
                }
                throw AIError.emptyResponse
            }.value
        } onCancel: {
            control.stop(asTimeout: false)
        }
    }
    
    
    // MARK: Warm Persistent RPC Runtime (Butler & NEWS AI)
    
    /// Whether the warm persistent Pi RPC kernel can execute turns right now.
    var canRunRPC: Bool {
        self.isKernelEnabled && self.isAvailable
    }
    
    
    // MARK: - Subagent Control

    /// Subagent commands go through the injected harness handle, so tests never spawn a daemon.
    func listSubagents(channel: PiAgentChannel = .butler, slot: Int = 0) async -> PiSubagentCommandOutcome {
        await self.harnessSession.listSubagents(channel: channel, slot: slot)
    }


    func cancelSubagent(id: String, channel: PiAgentChannel = .butler, slot: Int = 0) async -> PiSubagentCommandOutcome {
        await self.harnessSession.cancelSubagent(id: id, channel: channel, slot: slot)
    }


    func steerSubagent(id: String, message: String, channel: PiAgentChannel = .butler, slot: Int = 0) async -> PiSubagentCommandOutcome {
        await self.harnessSession.steerSubagent(id: id, message: message, channel: channel, slot: slot)
    }


    func subagentTranscript(id: String, fromByte: Int? = nil, channel: PiAgentChannel = .butler, slot: Int = 0) async -> PiSubagentCommandOutcome {
        await self.harnessSession.subagentTranscript(id: id, fromByte: fromByte, channel: channel, slot: slot)
    }


    /// One entry point for the queued `cancel_subagent` / `steer_subagent` / `read_subagent_transcript` actions.
    func subagentCommand(_ request: PiSubagentCommandRequest) async -> PiSubagentCommandOutcome {
        switch request.kind {
            case .cancel:
                return await self.cancelSubagent(id: request.subagentID)
            case .steer:
                return await self.steerSubagent(id: request.subagentID, message: request.message)
            case .transcript:
                return await self.subagentTranscript(id: request.subagentID)
        }
    }


    /// Runs a streaming conversation turn on a warm persistent `pi --mode rpc` daemon
    /// loaded with CotEditor's native `extensions/cot-tools.ts`.
    ///
    /// `harness` names the session running the turn; `nil` keeps `PiRPCRuntime.shared`.
    /// `botID` names the bot this turn belongs to, which is what confines the extension's topic-note tools to
    /// that bot's own `agents/<botID>/memory/`; `nil` marks no bot, so those tools refuse.
    func runRPCTurn(
        channel: PiAgentChannel,
        logicalSessionKey: String,
        systemPrompt: String,
        userPrompt: String,
        priorHistoryContext: String? = nil,
        endpointProfile: AIEndpointProfile,
        configuration: AIConfiguration,
        thinkingLevel: String? = nil,
        workingDirectory: URL? = nil,
        concurrentSlot: Int? = nil,
        botID: AIBotID? = nil,
        harness: (any AgentHarnessSession)? = nil,
        onEvent: @escaping @MainActor @Sendable (PiAgentStreamEvent) -> Void
    ) async throws -> PiAgentRunResult {
        let dialect = self.harnessDialect
        let binaryPath: String
        if dialect == .omp {
            if self.ompBinaryPath == nil {
                self.ompBinaryPath = Self.discoverOmpBinary(customOverride: self.database.string(forKey: Self.ompBinaryConfigKey))
            }
            guard let resolved = self.ompBinaryPath, FileManager.default.isExecutableFile(atPath: resolved) else {
                throw AIError.http(status: 503, message: AppLanguage.text("未找到 omp 可执行文件", en: "omp executable not found"))
            }
            binaryPath = resolved
        } else {
            if self.piBinaryPath == nil {
                self.piBinaryPath = Self.discoverPiBinary(customOverride: self.database.string(forKey: Self.customBinaryConfigKey))
            }
            guard let resolved = self.piBinaryPath, FileManager.default.isExecutableFile(atPath: resolved) else {
                throw AIError.http(status: 503, message: AppLanguage.text("未找到 pi 可执行文件", en: "pi executable not found"))
            }
            binaryPath = resolved
        }
        
        _ = try? self.syncWorkspace()
        
        let providerID = Self.providerID(for: endpointProfile)
        let modelID = configuration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveThinking = thinkingLevel ?? configuration.reasoningEffort
        let dbPath = self.database.databaseURL.path(percentEncoded: false)
        
        let trackedBot: AIBotID = channel == .butler ? .butler : .readingCompanion
        self.beginBotRun(trackedBot)
        defer { self.endBotRun(trackedBot) }
        
        // An unresolved bot (e.g. a custom meeting bot without its own folder) writes an empty marker, so the
        // extension's topic-note tools refuse instead of reaching into another bot's folder.
        self.writeTurnBotMarker(botID, channel: channel, slot: concurrentSlot ?? 0)
        
        let request = PiRPCTurnRequest(
            channel: channel,
            dialect: dialect,
            binaryPath: binaryPath,
            agentDirectoryURL: self.agentDirectoryURL,
            databasePath: dbPath,
            workspaceConfigStamp: self.workspaceConfigStamp,
            workingDirectoryURL: workingDirectory,
            logicalSessionKey: logicalSessionKey,
            providerID: providerID,
            modelID: modelID,
            thinkingLevel: effectiveThinking,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            priorHistoryContext: priorHistoryContext,
            concurrentSlot: concurrentSlot
        )
        let session: any AgentHarnessSession = harness ?? PiRPCRuntime.shared
        return try await session.runTurn(request, onEvent: onEvent)
    }
    
    
    /// Names the bot this turn belongs to next to the daemon's dynamic system prompt, so `cot-tools.ts` can
    /// confine its topic-note tools to that bot's own `agents/<botID>/memory/`.
    private func writeTurnBotMarker(_ botID: AIBotID?, channel: PiAgentChannel, slot: Int) {
        let runtimeDir = self.agentDirectoryURL.appending(path: "runtime", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
        let stem = PiDaemonKey(channel: channel, slot: slot).fileStem
        try? Data((botID?.rawValue ?? "").utf8).write(to: runtimeDir.appending(path: "\(stem)-bot.txt"), options: .atomic)
    }
    
    
    func abortRPCTurn(channel: PiAgentChannel) {
        Task {
            await PiRPCRuntime.shared.abort(channel: channel)
        }
    }
    
    
    func resetRPCSession(channel: PiAgentChannel, forceAbort: Bool = true) {
        Task {
            await PiRPCRuntime.shared.resetSession(channel: channel, forceAbort: forceAbort)
        }
    }
    
    
    func shutdownRPCDaemons() {
        Task {
            await PiRPCRuntime.shared.shutdownAll()
        }
    }


    /// Reaps every warm harness daemon through the injected handle; the app-termination observer calls this so the
    /// shutdown path depends on `AgentHarnessSession` instead of the concrete runtime.
    func shutdownHarnessForTermination() async {
        await self.harnessSession.shutdownAll()
    }

    
    // MARK: Interactive Terminal Launch
    
    /// Builds a clean shell command to launch `botID` interactively inside CotEditor's built-in Terminal
    /// using `PiKernel`'s synchronized `models.json`, `auth.json`, session directory, and `SYSTEM.md`.
    func interactiveTerminalCommand(for botID: AIBotID, workingDirectory: URL? = nil) -> String? {
        if self.piBinaryPath == nil {
            self.piBinaryPath = Self.discoverPiBinary(customOverride: self.database.string(forKey: Self.customBinaryConfigKey))
        }
        guard let binaryPath = self.piBinaryPath else { return nil }
        _ = try? self.syncWorkspace()
        
        let endpoints = AIEndpointStore.profiles
        let activeID = AIEndpointStore.activeID ?? endpoints.first?.id
        let botCfg = AIBotStore.shared.config(for: botID)
        let targetEndpoint = botCfg.endpointID.flatMap { id in endpoints.first(where: { $0.id == id }) }
            ?? endpoints.first(where: { $0.id == activeID })
            ?? endpoints.first
        
        let agentDir = self.agentDirectoryURL.path(percentEncoded: false)
        let dbPath = self.database.databaseURL.path(percentEncoded: false)
        let cotToolsFile = self.agentDirectoryURL
            .appending(path: "extensions/\(PiCotToolsExtension.filename)")
            .path(percentEncoded: false)
        let botPromptFile = self.agentDirectoryURL
            .appending(path: "agents/\(botID.rawValue)/SYSTEM.md")
            .path(percentEncoded: false)
        let sessionDir = self.agentDirectoryURL
            .appending(path: "sessions/\(botID.rawValue)")
            .path(percentEncoded: false)
        let toolProfile = botCfg.effectiveToolProfile(for: botID)
        
        var parts: [String] = []
        if let workingDirectory {
            parts.append("cd \(Self.shellQuote(workingDirectory.path(percentEncoded: false))) &&")
        }
        parts.append("PI_CODING_AGENT_DIR=\(Self.shellQuote(agentDir))")
        parts.append("COT_DB_PATH=\(Self.shellQuote(dbPath))")
        parts.append("PI_SKIP_VERSION_CHECK=1")
        parts.append(Self.shellQuote(binaryPath))
        parts.append("-e \(Self.shellQuote(cotToolsFile))")
        
        if let targetEndpoint {
            let pid = Self.providerID(for: targetEndpoint)
            let modelID = botCfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (targetEndpoint.displayModel ?? "")
                : botCfg.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if !modelID.isEmpty {
                parts.append("--provider \(Self.shellQuote(pid))")
                parts.append("--model \(Self.shellQuote(modelID))")
            }
        }
        parts.append("--session-dir \(Self.shellQuote(sessionDir))")
        parts.append("--append-system-prompt \(Self.shellQuote(botPromptFile))")
        parts.append("--name \(Self.shellQuote("\(botID.displayName) (\(botID.handle))"))")
        for arg in toolProfile.cliArguments {
            parts.append(Self.shellQuote(arg))
        }
        
        return parts.joined(separator: " ")
    }
    
    
    /// Opens the frontmost document window's built-in Terminal (creating a document window if none exists)
    /// and starts `botID` as an interactive `pi` coding/working agent session.
    @discardableResult
    func launchBotInFrontmostTerminal(_ botID: AIBotID) -> Bool {
        let docWindowController = NSApp.orderedWindows
            .compactMap { $0.windowController as? DocumentWindowController }
            .first
        let workingDir = (docWindowController?.documentViewController?.focusedDocument.fileURL
            ?? (NSDocumentController.shared.currentDocument as? NSDocument)?.fileURL)?
            .deletingLastPathComponent()
        
        guard let command = self.interactiveTerminalCommand(for: botID, workingDirectory: workingDir) else {
            return false
        }
        
        if let workspaceVC = docWindowController?.workspaceContentViewController {
            docWindowController?.window?.makeKeyAndOrderFront(nil)
            workspaceVC.launchCommandInTerminal(command)
            return true
        }
        
        // Open a new document window first if none was open
        NSDocumentController.shared.newDocument(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if let freshWC = NSApp.orderedWindows.compactMap({ $0.windowController as? DocumentWindowController }).first {
                freshWC.window?.makeKeyAndOrderFront(nil)
                freshWC.workspaceContentViewController?.launchCommandInTerminal(command)
            }
        }
        return true
    }
    
    
    private nonisolated static func shellQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
