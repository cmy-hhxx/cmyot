//
//  Round35AIBackendAndDashboardHeroTests.swift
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
import Foundation
import SwiftUI
import Testing
@testable import CotEditor

@Suite(.serialized)
@MainActor
struct Round35AIBackendAndDashboardHeroTests {
    
    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "coteditor-round35-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    
    /// Writes a self-contained executable mock `pi --mode rpc` script using `/usr/bin/python3`
    /// so timeout, cancellation, reset, and recovery paths run deterministically with zero network calls.
    private func writeMockPiRPCScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-pi-rpc.py")
        let script = """
        #!/usr/bin/env python3
        import json, sys, time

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
                if "CASE_HANDLED" in msg:
                    emit({"type": "response", "id": cid, "command": "prompt", "success": True, "data": {"disposition": "handled"}})
                    continue

                emit({"type": "response", "id": cid, "command": "prompt", "success": True})

                if "CASE_HANG_TOOL" in msg:
                    emit({
                        "type": "tool_execution_start",
                        "toolCallId": "tc-hang-1",
                        "toolName": "lookup_stock_quote",
                        "args": {"query": "NVDA"}
                    })
                    # Intentionally hang without ending tool or settling turn
                    time.sleep(30)
                    continue

                if "CASE_HANG_IDLE" in msg:
                    time.sleep(30)
                    continue

                # Normal fast turn with thinking + tool + text
                emit({"type": "message_update", "assistantMessageEvent": {"type": "thinking_start", "contentIndex": 0}})
                emit({"type": "message_update", "assistantMessageEvent": {"type": "thinking_delta", "contentIndex": 0, "delta": "Checking live quote"}})
                time.sleep(0.06)
                emit({"type": "message_update", "assistantMessageEvent": {"type": "thinking_end", "contentIndex": 0, "content": "Checking live quote"}})
                emit({
                    "type": "tool_execution_start",
                    "toolCallId": "tc-ok-1",
                    "toolName": "lookup_stock_quote",
                    "args": {"query": "600703"}
                })
                time.sleep(0.08)
                emit({
                    "type": "tool_execution_end",
                    "toolCallId": "tc-ok-1",
                    "toolName": "lookup_stock_quote",
                    "isError": False,
                    "result": "三安光电 14.20 (+2.1%)"
                })
                emit({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "contentIndex": 1, "delta": "OK_RECOVERY_REPLY"}})
                emit({"type": "agent_settled"})
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }
    
    
    private func makeRGBImage(
        width: Int,
        height: Int,
        pixelColor: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8)
    ) -> NSImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixelColor(x, y)
                let i = (y * width + x) * 4
                bytes[i] = r
                bytes[i + 1] = g
                bytes[i + 2] = b
                bytes[i + 3] = 255
            }
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: info),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }
    
    
    // MARK: 1. Pi Base URL Normalization, Safe CWD & Non-Blocking cot-tools.ts
    
    @Test func piKernelNormalizesAnthropicBaseURLAndWritesAsyncTools() throws {
        #expect(PiKernelManager.normalizedPiBaseURL("https://api.anthropic.com/v1", endpoint: .anthropicMessages) == "https://api.anthropic.com")
        #expect(PiKernelManager.normalizedPiBaseURL("https://api.anthropic.com/v1/messages", endpoint: .anthropicMessages) == "https://api.anthropic.com")
        #expect(PiKernelManager.normalizedPiBaseURL("https://opencode.ai/zen/go/v1", endpoint: .anthropicMessages) == "https://opencode.ai/zen/go")
        #expect(PiKernelManager.normalizedPiBaseURL("https://opencode.ai/zen/go", endpoint: .anthropicMessages) == "https://opencode.ai/zen/go")
        #expect(PiKernelManager.normalizedPiBaseURL("https://api.openai.com/v1/chat/completions", endpoint: .openAIChatCompletions) == "https://api.openai.com/v1")
        #expect(PiKernelManager.normalizedPiBaseURL("http://localhost:11434", endpoint: .ollama) == "http://localhost:11434/v1")
        
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "cot.sqlite3"))
        let piDir = tempDir.appending(path: "PiKernel", directoryHint: .isDirectory)
        let manager = PiKernelManager(customAgentDirectoryURL: piDir, database: db)
        
        let profile = AIProvider.openCodeGo.makeProfile(customName: "OpenCode Go", modelOverride: "glm-5.3")
        _ = try manager.syncWorkspace(endpoints: [profile], keyLookup: { _ in "sk-test" })
        
        // Workspace dir exists and safeWorkingDirectory never falls back to `/`
        let safeNil = PiRPCRuntime.safeWorkingDirectory(preferred: nil, agentDirectoryURL: piDir)
        let safeRoot = PiRPCRuntime.safeWorkingDirectory(preferred: URL(filePath: "/"), agentDirectoryURL: piDir)
        #expect(safeNil.path(percentEncoded: false) != "/")
        #expect(safeRoot.path(percentEncoded: false) != "/")
        #expect(safeRoot.lastPathComponent == "workspace")
        
        // Non-blocking cot-tools.ts (no event-loop-freezing execFileSync) + bash timeout & root guard
        let extURL = piDir.appending(path: "extensions/\(PiCotToolsExtension.filename)")
        let extSource = try String(contentsOf: extURL, encoding: .utf8)
        #expect(!extSource.contains("execFileSync"))
        #expect(extSource.contains("execFileAsync"))
        #expect(extSource.contains("pi.on(\"tool_call\""))
        
        // All recommended models for provider synced into models.json
        let modelsData = try Data(contentsOf: piDir.appending(path: "models.json"))
        let root = try #require(try JSONSerialization.jsonObject(with: modelsData) as? [String: Any])
        let providers = try #require(root["providers"] as? [String: Any])
        let providerEntry = try #require(providers[PiKernelManager.providerID(for: profile)] as? [String: Any])
        let models = try #require(providerEntry["models"] as? [[String: Any]])
        let modelIDs = Set(models.compactMap { $0["id"] as? String })
        for recommended in AIProvider.openCodeGo.recommendedModels {
            #expect(modelIDs.contains(recommended))
        }
    }
    
    
    // MARK: 2. Accurate Tool Duration Resolution
    
    @Test func piRPCRuntimeResolvesToolDurationsFromNumbersAndWallClockFallback() {
        let t0 = Date(timeIntervalSince1970: 1_000.0)
        let t1 = Date(timeIntervalSince1970: 1_001.25)
        
        #expect(PiRPCRuntime.resolvedToolDurationMs(rawDurationValue: 345, startedAt: t0, now: t1) == 345)
        #expect(PiRPCRuntime.resolvedToolDurationMs(rawDurationValue: 412.6, startedAt: t0, now: t1) == 413)
        #expect(PiRPCRuntime.resolvedToolDurationMs(rawDurationValue: NSNumber(value: 88.2), startedAt: t0, now: t1) == 88)
        #expect(PiRPCRuntime.resolvedToolDurationMs(rawDurationValue: nil, startedAt: t0, now: t1) == 1250)
        #expect(PiRPCRuntime.resolvedToolDurationMs(rawDurationValue: 0, startedAt: t0, now: t1) == 1250)
    }
    
    
    // MARK: 3. Tool Timeout Recycles Wedged Daemon & Next Turn Succeeds (Zero Session Lock)
    
    @Test func piRPCRuntimeRecoversFromHungToolWithoutSessionLock() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockPiRPCScript(in: tempDir)
        let piDir = tempDir.appending(path: "PiKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: piDir.appending(path: "extensions", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("// noop".utf8).write(to: piDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))
        
        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 0.45,
            workspaceToolTimeoutSeconds: 0.45,
            idleTurnTimeoutSeconds: 4,
            maxTurnDurationSeconds: 10,
            abortGraceMilliseconds: 120
        ))
        defer {
            Task { await runtime.shutdownAll() }
        }
        
        var sawTimedOutToolEnd = false
        var measuredTimeoutDurationMs = 0
        
        let hangReq = PiRPCTurnRequest(
            channel: .butler,
            binaryPath: mockPi.path(percentEncoded: false),
            agentDirectoryURL: piDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: "sess-1",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: "CASE_HANG_TOOL",
            priorHistoryContext: nil
        )
        
        do {
            _ = try await runtime.runTurn(hangReq) { event in
                if case .toolEnd(_, let name, let isError, let durationMs, _) = event, name == "lookup_stock_quote" {
                    sawTimedOutToolEnd = isError
                    measuredTimeoutDurationMs = durationMs ?? 0
                }
            }
            Issue.record("Expected hung tool turn to fail with timeout")
        } catch {
            // Expected timeout failure
        }
        
        #expect(sawTimedOutToolEnd == true)
        #expect(measuredTimeoutDurationMs >= 300)
        
        // Immediately send a second turn on a brand new session — must NOT be locked!
        let recoveryReq = PiRPCTurnRequest(
            channel: .butler,
            binaryPath: mockPi.path(percentEncoded: false),
            agentDirectoryURL: piDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: "sess-2",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: "NORMAL_SECOND_TURN",
            priorHistoryContext: nil
        )
        let result = try await runtime.runTurn(recoveryReq) { _ in }
        #expect(result.text == "OK_RECOVERY_REPLY")
        #expect(result.toolNames == ["lookup_stock_quote"])
        
        // Verify thinking step is separated (`kind == "thinking"`) and tool step has real measured durationMs
        let thinkingStep = try #require(result.steps.first(where: { $0.kind == "thinking" }))
        #expect((thinkingStep.durationMs ?? 0) >= 30)
        let toolStep = try #require(result.steps.first(where: { $0.kind == "tool" }))
        #expect(toolStep.status == "done")
        #expect((toolStep.durationMs ?? 0) >= 40)
    }
    
    
    // MARK: 4. Cooperative Cancellation, ResetSession & Handled Disposition
    
    @Test func piRPCRuntimeHandlesTaskCancellationAndHandledDispositionCleanly() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockPiRPCScript(in: tempDir)
        let piDir = tempDir.appending(path: "PiKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: piDir.appending(path: "extensions", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("// noop".utf8).write(to: piDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))
        
        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 15,
            abortGraceMilliseconds: 100
        ))
        defer {
            Task { await runtime.shutdownAll() }
        }
        
        let idleReq = PiRPCTurnRequest(
            channel: .news,
            binaryPath: mockPi.path(percentEncoded: false),
            agentDirectoryURL: piDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: "news-1",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: "CASE_HANG_IDLE",
            priorHistoryContext: nil
        )
        
        let task = Task {
            try await runtime.runTurn(idleReq) { _ in }
        }
        try await Task.sleep(for: .milliseconds(250))
        task.cancel()
        
        do {
            _ = try await task.value
            Issue.record("Expected CancellationError")
        } catch is CancellationError {
            // Expected instant cooperative cancellation
        }
        
        // Immediately follow up with a `disposition == "handled"` command — must settle without hanging
        let handledReq = PiRPCTurnRequest(
            channel: .news,
            binaryPath: mockPi.path(percentEncoded: false),
            agentDirectoryURL: piDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: "news-2",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: "CASE_HANDLED",
            priorHistoryContext: nil
        )
        let handledResult = try await runtime.runTurn(handledReq) { _ in }
        #expect(handledResult.aborted == false)
    }
    
    
    // MARK: 5. CotButlerManager Session Switching & New Session Never Lock
    
    @Test func butlerManagerSessionOperationsStayUnlockedAndConsistent() {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "butler.sqlite3"))
        let mem = CotMemoryStore(database: db)
        let manager = CotButlerManager(database: db, memoryStore: mem)
        
        let initialSessionID = manager.activeSessionID
        #expect(!initialSessionID.isEmpty)
        #expect(manager.isStreaming == false)
        
        // Add a message to the initial session, then create a new session
        db.appendButlerMessage(ButlerChatMessage(
            id: UUID().uuidString,
            sessionID: initialSessionID,
            role: "user",
            content: "第一条消息",
            actionsJSON: "[]",
            createdAt: Date()
        ))
        manager.reloadFromDatabase()
        #expect(manager.messages.count == 1)
        
        manager.startNewSession()
        #expect(manager.activeSessionID != initialSessionID)
        #expect(manager.messages.isEmpty)
        #expect(manager.isStreaming == false)
        
        // Switch back, abort (no-op when idle), clear, and delete cleanly
        manager.selectSession(initialSessionID)
        #expect(manager.activeSessionID == initialSessionID)
        #expect(manager.messages.count == 1)
        manager.abortStreaming()
        #expect(manager.isStreaming == false)
        manager.clearCurrentSession()
        #expect(manager.messages.isEmpty)
        manager.deleteSession(initialSessionID)
        #expect(manager.activeSessionID != initialSessionID)
        #expect(manager.isStreaming == false)
    }
    
    
    // MARK: 6. Dashboard Hero Cover Real-Time Regional Tone Sampler & Adaptive Glass
    
    @Test func heroCoverToneSamplerAdaptsBackAndDanmakuAcrossLightDarkSplitAndFocalShift() {
        let lightPalette = DashPalette(.light)
        
        // 1. Pure bright white image -> light background, dark ink (never pure black glass)
        let whiteImg = self.makeRGBImage(width: 120, height: 40) { _, _ in (248, 250, 252) }
        let whiteSample = HeroCoverToneSampler.sample(
            image: whiteImg,
            focalY: 0.5,
            canvasAspect: 3.0,
            fallbackRGB: (0.95, 0.95, 0.96)
        )
        #expect(whiteSample.hasPhoto == true)
        #expect(whiteSample.topLeft.isLightBackground == true)
        #expect(whiteSample.topRight.isLightBackground == true)
        #expect(HeroAdaptiveGlassTokens.resolve(for: whiteSample.topLeft, hasPhoto: true, palette: lightPalette).usesLightInk == false)
        
        // 2. Deep dark twilight image -> dark background, luminous light ink
        let darkImg = self.makeRGBImage(width: 120, height: 40) { _, _ in (18, 28, 48) }
        let darkSample = HeroCoverToneSampler.sample(
            image: darkImg,
            focalY: 0.5,
            canvasAspect: 3.0,
            fallbackRGB: (0.95, 0.95, 0.96)
        )
        #expect(darkSample.topLeft.isLightBackground == false)
        #expect(HeroAdaptiveGlassTokens.resolve(for: darkSample.topLeft, hasPhoto: true, palette: lightPalette).usesLightInk == true)
        
        // 3. Left-bright / Right-dark split -> Back button & top-right controls adapt independently,
        //    and danmakuTone(atNormalizedX:) adapts smoothly as a pill glides from right to left!
        let splitImg = self.makeRGBImage(width: 120, height: 40) { x, _ in
            x < 60 ? (245, 245, 248) : (16, 22, 34)
        }
        let splitSample = HeroCoverToneSampler.sample(
            image: splitImg,
            focalY: 0.5,
            canvasAspect: 3.0,
            fallbackRGB: (0.5, 0.5, 0.5)
        )
        #expect(splitSample.topLeft.isLightBackground == true)
        #expect(splitSample.topRight.isLightBackground == false)
        let leftDanmaku = splitSample.danmakuTone(atNormalizedX: 0.12)
        let midDanmaku = splitSample.danmakuTone(atNormalizedX: 0.50)
        let rightDanmaku = splitSample.danmakuTone(atNormalizedX: 0.88)
        #expect(leftDanmaku.isLightBackground == true)
        #expect(rightDanmaku.isLightBackground == false)
        #expect(leftDanmaku.luminance > midDanmaku.luminance)
        #expect(midDanmaku.luminance > rightDanmaku.luminance)
        
        // 4. Tall top-bright / bottom-dark image: shifting focalY from 0.0 -> 1.0 flips sampled tone in real time!
        let verticalSplit = self.makeRGBImage(width: 120, height: 240) { _, y in
            y < 120 ? (245, 248, 250) : (14, 20, 30)
        }
        let focusedTop = HeroCoverToneSampler.sample(
            image: verticalSplit,
            focalY: 0.0,
            canvasAspect: 3.0,
            fallbackRGB: (0.5, 0.5, 0.5)
        )
        let focusedBottom = HeroCoverToneSampler.sample(
            image: verticalSplit,
            focalY: 1.0,
            canvasAspect: 3.0,
            fallbackRGB: (0.5, 0.5, 0.5)
        )
        #expect(focusedTop.topLeft.isLightBackground == true)
        #expect(focusedBottom.topLeft.isLightBackground == false)
    }
    
    
    // MARK: 7. Workspace-Scoped Butler Sessions & @Document + @Bot Delegation
    
    @Test func butlerWorkspaceSessionsPersistAndInjectContext() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let wsAlpha = tempDir.appending(path: "AlphaProject", directoryHint: .isDirectory)
        let wsBeta = tempDir.appending(path: "BetaNotes", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: wsAlpha, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsBeta, withIntermediateDirectories: true)
        try "# Alpha README\nArchitecture details.".write(to: wsAlpha.appending(path: "README.md"), atomically: true, encoding: .utf8)
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "ws-butler.sqlite3"))
        let mem = CotMemoryStore(database: db)
        let manager = CotButlerManager(database: db, memoryStore: mem)
        
        // Bind initial empty session to wsAlpha
        manager.startNewSession(workspacePath: wsAlpha.path(percentEncoded: false))
        let alphaSessionID = manager.activeSessionID
        #expect(manager.activeWorkspacePath == wsAlpha.standardizedFileURL.path(percentEncoded: false))
        #expect(manager.activeSession?.workspaceName == "AlphaProject")
        
        // Append a message so starting a new session in wsBeta creates a distinct session
        db.appendButlerMessage(ButlerChatMessage(
            id: UUID().uuidString,
            sessionID: alphaSessionID,
            role: "user",
            content: "分析 Alpha 架构",
            actionsJSON: "[]",
            createdAt: Date()
        ))
        manager.reloadFromDatabase()
        
        manager.startNewSession(workspacePath: wsBeta.path(percentEncoded: false))
        let betaSessionID = manager.activeSessionID
        #expect(betaSessionID != alphaSessionID)
        #expect(manager.activeSession?.workspaceName == "BetaNotes")
        
        // Update beta session to unbound (general) and verify persistence on fresh manager instance
        manager.setSessionWorkspace(betaSessionID, workspacePath: nil)
        #expect(manager.activeWorkspacePath == nil)
        
        let reloaded = CotButlerManager(database: db, memoryStore: mem)
        let reloadedAlpha = try #require(reloaded.sessions.first(where: { $0.id == alphaSessionID }))
        #expect(reloadedAlpha.workspaceName == "AlphaProject")
        
        // Verify workspace files listing and system prompt injection
        let files = CotAgentCoordinator.listWorkspaceFiles(at: wsAlpha, limit: 10)
        #expect(files.contains(where: { $0.title == "README.md" }))
        let sysPrompt = reloaded.buildButlerSystemPrompt(workspacePath: wsAlpha.path(percentEncoded: false))
        #expect(sysPrompt.contains("AlphaProject"))
        #expect(sysPrompt.contains("README.md"))
    }
    
    
    @Test func butlerResolvesAtDocumentsAndAtBotDelegationCleanly() throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let wsDir = tempDir.appending(path: "DocsWS", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
        let specFile = wsDir.appending(path: "launch-plan.md")
        try "Launch Q4 milestone with zero downtime.".write(to: specFile, atomically: true, encoding: .utf8)
        
        let db = CotLocalDatabase(customURL: tempDir.appending(path: "delegate.sqlite3"))
        let mem = CotMemoryStore(database: db)
        let manager = CotButlerManager(database: db, memoryStore: mem)
        let botStore = AIBotStore(database: db)
        
        // Bot mention resolution across explicit ID, Chinese nickname, display name, and handle
        #expect(CotButlerManager.resolveDelegatedBot(in: "帮我处理", explicitBotID: "translate", botStore: botStore) == .translate)
        #expect(CotButlerManager.resolveDelegatedBot(in: "@翻译 这段文字", explicitBotID: nil, botStore: botStore) == .translate)
        #expect(CotButlerManager.resolveDelegatedBot(in: "@极简提炼师 总结要点", explicitBotID: nil, botStore: botStore) == .summarize)
        #expect(CotButlerManager.resolveDelegatedBot(in: "交给 @WeeklyBot 整理", explicitBotID: nil, botStore: botStore) == .weeklyReport)
        #expect(CotButlerManager.resolveDelegatedBot(in: "普通聊天内容", explicitBotID: nil, botStore: botStore) == nil)
        
        // Inline @document matching & content resolution
        let inlineMatched = manager.resolveInlineDocumentMentions(
            in: "请帮我把 @launch-plan.md 交给 @翻译",
            excluding: [],
            workspacePath: wsDir.path(percentEncoded: false)
        )
        #expect(inlineMatched.count == 1)
        #expect(inlineMatched.first?.title == "launch-plan.md")
        
        let prompt = manager.buildTurnUserPrompt(
            userText: "翻成中文",
            quote: nil,
            contextSources: [],
            attachedDocuments: inlineMatched,
            delegatedBotID: .translate
        )
        #expect(prompt.contains("<attached_document title=\"launch-plan.md\""))
        #expect(prompt.contains("Launch Q4 milestone with zero downtime."))
        
        // Metadata round-trip for delegated bot + attached documents
        let meta = ButlerMessageMetadata(
            thinkingDurationMs: 680,
            attachedDocuments: ["launch-plan.md"],
            delegatedBotID: "translate",
            delegatedBotName: "双语翻译官",
            delegatedModel: "deepseek-chat"
        )
        let encoded = CotButlerManager.encodeMetadata(meta)
        let decoded = CotButlerManager.decodeMetadata(from: encoded)
        #expect(decoded == meta)
        
        // Clean compiled WebUI bundle check: no "已连接 Pi 内核", no cheap 4-point sparkle SVG, includes @文档 and @Bots
        let html = BeautifulAgentUIBundle.htmlDocument()
        #expect(!html.contains("已连接 Pi 内核"))
        #expect(!html.contains("M12 2l2.4 7.2"))
        #expect(html.contains("@文档"))
        #expect(html.contains("@Bots"))
        #expect(html.contains("createWorkspace"))
    }
    
    
    // MARK: 8. Single-Page Dashboard Responsive Viewport Layout
    
    @Test func dashboardViewportLayoutFitsStandardWindowsWithoutVerticalScroll() {
        // Standard 13"/14" laptop window (1280x700) with hero cover photo -> single page, zero vertical scroll
        let laptop = DashboardViewportLayout.resolve(
            viewportSize: CGSize(width: 1280, height: 700),
            isEmbeddedInSettings: false,
            hasHeroPhoto: true
        )
        #expect(laptop.needsVerticalScroll == false)
        #expect(laptop.totalContentHeight <= 700)
        #expect(laptop.heroHeight >= 110 && laptop.heroHeight <= 144)
        #expect(laptop.row1Height >= 216)
        #expect(laptop.row2Height >= 196 && laptop.row2Height <= 238)
        #expect(laptop.unifiedTopStageHeight >= 340)
        
        // Large display (1440x960) -> void-free full-viewport fill (~60% Row 1 / ~40% Row 2) capped at 144 / 456 / 324
        let desktop = DashboardViewportLayout.resolve(
            viewportSize: CGSize(width: 1440, height: 960),
            isEmbeddedInSettings: false,
            hasHeroPhoto: true
        )
        #expect(desktop.needsVerticalScroll == false)
        #expect(desktop.totalContentHeight >= 920 && desktop.totalContentHeight <= 960)
        #expect(desktop.heroHeight >= 110 && desktop.heroHeight <= 144)
        #expect(desktop.row1Height >= 360 && desktop.row1Height <= 456)
        #expect(desktop.row2Height >= 260 && desktop.row2Height <= 324)
        
        // Embedded Settings pane (980x620) -> single page, zero vertical scroll
        let settings = DashboardViewportLayout.resolve(
            viewportSize: CGSize(width: 980, height: 620),
            isEmbeddedInSettings: true,
            hasHeroPhoto: true
        )
        #expect(settings.needsVerticalScroll == false)
        #expect(settings.totalContentHeight <= 620)
        
        // Very short window (1000x520) -> gracefully enables vertical scrolling instead of crushing cards
        let tiny = DashboardViewportLayout.resolve(
            viewportSize: CGSize(width: 1000, height: 520),
            isEmbeddedInSettings: false,
            hasHeroPhoto: true
        )
        #expect(tiny.needsVerticalScroll == true)
    }
    
    
    // MARK: 9. ButlerCommandHubView Multi-Pass SwiftUI Layout (No Closure Box Cycle)
    
    @Test func butlerCommandHubViewRelayoutsWithoutAttributeGraphRecursionCrash() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        var pinned = false
        let pinnedBinding = Binding<Bool>(
            get: { pinned },
            set: { pinned = $0 }
        )
        let makeRoot: (Bool) -> AnyView = { isDocked in
            AnyView(
                ButlerCommandHubView(
                    hostWindow: window,
                    isDockedPane: isDocked,
                    isPinnedPanel: pinnedBinding,
                    onDismiss: {}
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
        }
        
        let hosting = NSHostingController(rootView: makeRoot(false))
        hosting.sizingOptions = []
        window.contentView = hosting.view
        defer {
            window.contentView = nil
            window.close()
        }
        
        window.layoutIfNeeded()
        // Trigger multiple AttributeGraph comparisons across PlatformViewChild updates,
        // including consecutive updates with identical `state` so AttributeGraph walks past
        // `BeautifulAgentHostStatePayload` into `BeautifulAgentWebActionCallbacks`.
        // A self-referential capture of `cb` in `buildCallbacks()` overflows the stack here.
        for isDocked in [false, true, true, false] {
            hosting.rootView = makeRoot(isDocked)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            window.layoutIfNeeded()
        }
        
        #expect(hosting.view.superview != nil || window.contentView === hosting.view)
    }


    // MARK: 10. Harness Dialect Descriptor (pi argv pinned, omp argv filtered)

    @Test func piDialectLaunchArgumentsAndSignalsStayByteIdentical() {
        let butlerArgs = PiHarnessDialect.pi.launchArguments(
            extensionPath: "/tmp/agent/extensions/cot-tools.ts",
            providerID: "cot-gw-abcdef0123",
            modelID: "mock-model",
            sessionDirectoryPath: "/tmp/agent/sessions/rpc-butler",
            systemPromptFilePath: "/tmp/agent/runtime/butler-system.md",
            allowsBuiltinTools: true,
            thinkingLevel: nil
        )
        #expect(butlerArgs == [
            "--mode", "rpc",
            "--offline",
            "--no-extensions",
            "-e", "/tmp/agent/extensions/cot-tools.ts",
            "--no-mcp",
            "--no-skills",
            "--no-prompt-templates",
            "--no-themes",
            "--no-context-files",
            "--no-approve",
            "--provider", "cot-gw-abcdef0123",
            "--model", "mock-model",
            "--session-dir", "/tmp/agent/sessions/rpc-butler",
            "--system-prompt", "/tmp/agent/runtime/butler-system.md",
        ])

        let newsArgs = PiHarnessDialect.pi.launchArguments(
            extensionPath: "/tmp/agent/extensions/cot-tools.ts",
            providerID: "cot-gw-abcdef0123",
            modelID: "mock-model",
            sessionDirectoryPath: "/tmp/agent/sessions/rpc-news",
            systemPromptFilePath: "/tmp/agent/runtime/news-system.md",
            allowsBuiltinTools: false,
            thinkingLevel: "high"
        )
        #expect(newsArgs == [
            "--mode", "rpc",
            "--offline",
            "--no-extensions",
            "-e", "/tmp/agent/extensions/cot-tools.ts",
            "--no-mcp",
            "--no-skills",
            "--no-prompt-templates",
            "--no-themes",
            "--no-context-files",
            "--no-approve",
            "--provider", "cot-gw-abcdef0123",
            "--model", "mock-model",
            "--session-dir", "/tmp/agent/sessions/rpc-news",
            "--system-prompt", "/tmp/agent/runtime/news-system.md",
            "--no-builtin-tools",
            "--thinking", "high",
        ])

        #expect(PiHarnessDialect.pi.executableName == "pi")
        #expect(PiHarnessDialect.pi.requiresReadyHandshake == false)
        #expect(PiHarnessDialect.pi.readyEventName == nil)
        #expect(PiHarnessDialect.pi.promptResultEventName == nil)
        #expect(PiHarnessDialect.pi.settledEventNames == ["agent_settled"])
        #expect(PiHarnessDialect.pi.commandsCatalogCommand == "get_commands")
    }


    @Test func ompDialectFiltersPiOnlySwitchesAndDeclaresItsHandshakeSignals() {
        // Butler: host dialogs are answered, so the extension keeps its tool UI.
        let args = PiHarnessDialect.omp.launchArguments(
            extensionPath: "/tmp/agent/extensions/cot-tools.ts",
            providerID: "cot-gw-abcdef0123",
            modelID: "mock-model",
            sessionDirectoryPath: "/tmp/agent/sessions/rpc-butler",
            systemPromptFilePath: "/tmp/agent/runtime/butler-system.md",
            allowsBuiltinTools: true,
            allowsHostDialogs: true,
            thinkingLevel: "low"
        )
        #expect(args == [
            "--mode", "rpc",
            "--offline",
            "--no-extensions",
            "-e", "/tmp/agent/extensions/cot-tools.ts",
            "--no-skills",
            "--no-context-files",
            "--session-dir", "/tmp/agent/sessions/rpc-butler",
            "--system-prompt", "/tmp/agent/runtime/butler-system.md",
            "--thinking", "low",
        ])
        for piOnly in ["--no-mcp", "--no-approve", "--no-prompt-templates", "--no-themes", "--no-builtin-tools", "--provider", "--model"] {
            #expect(!args.contains(piOnly))
        }

        // NEWS: no host dialogs (headless), and the tool surface is narrowed by name instead of `--no-builtin-tools`.
        let newsArgs = PiHarnessDialect.omp.launchArguments(
            extensionPath: "/tmp/agent/extensions/cot-tools.ts",
            providerID: "cot-gw-abcdef0123",
            modelID: "mock-model",
            sessionDirectoryPath: "/tmp/agent/sessions/rpc-news",
            systemPromptFilePath: "/tmp/agent/runtime/news-system.md",
            allowsBuiltinTools: false,
            allowsHostDialogs: false,
            thinkingLevel: nil
        )
        #expect(newsArgs == [
            "--mode", "rpc",
            "--offline",
            "--no-extensions",
            "-e", "/tmp/agent/extensions/cot-tools.ts",
            "--no-skills",
            "--no-context-files",
            "--no-ui",
            "--session-dir", "/tmp/agent/sessions/rpc-news",
            "--system-prompt", "/tmp/agent/runtime/news-system.md",
            "--tools", PiCotToolsExtension.toolNames.joined(separator: ","),
        ])

        #expect(PiHarnessDialect.omp.executableName == "omp")
        #expect(PiHarnessDialect.omp.requiresReadyHandshake == true)
        #expect(PiHarnessDialect.omp.readyEventName == "ready")
        #expect(PiHarnessDialect.omp.promptResultEventName == "prompt_result")
        #expect(PiHarnessDialect.omp.settledEventNames == ["session_settled"])
        #expect(PiHarnessDialect.omp.commandsCatalogCommand == "get_available_commands")
        #expect(PiHarnessDialect.omp.modelCatalogCommand == "get_available_models")
        #expect(PiHarnessDialect.omp.resolvesModelAtRuntime)
        #expect(PiHarnessDialect.pi.modelCatalogCommand == nil)
        #expect(!PiHarnessDialect.pi.resolvesModelAtRuntime)
    }


    @Test func ompDialectNarrowsNewsToolsToExactlyTheRegisteredExtensionTools() {
        // Every name the NEWS narrowing passes must really be registered by the generated extension.
        for name in PiCotToolsExtension.toolNames {
            #expect(PiCotToolsExtension.source.contains("name: \"\(name)\""))
        }
        #expect(PiCotToolsExtension.toolNames.contains("ask_user"))
        #expect(!PiCotToolsExtension.toolNames.contains("bash"))
        #expect(!PiCotToolsExtension.toolNames.contains("read"))
    }


    @Test func harnessDialectResolvesModelsExactlyAndRecognizesAskUserCalls() {
        let catalog = [
            PiHarnessDialect.ModelEntry(provider: "other", id: "shared-model"),
            PiHarnessDialect.ModelEntry(provider: "omp-gw", id: "shared-model"),
            PiHarnessDialect.ModelEntry(provider: "omp-gw", id: "only-here"),
        ]
        // An exact `provider/id` wins over a same-id entry of another provider.
        #expect(PiHarnessDialect.omp.resolveModel(providerID: "omp-gw", modelID: "shared-model", in: catalog)
            == PiHarnessDialect.ModelEntry(provider: "omp-gw", id: "shared-model"))
        // A bare id resolves through the catalog; an unknown provider falls back to the catalog's own provider.
        #expect(PiHarnessDialect.omp.resolveModel(providerID: "cot-gw-1", modelID: "only-here", in: catalog)
            == PiHarnessDialect.ModelEntry(provider: "omp-gw", id: "only-here"))
        #expect(PiHarnessDialect.omp.resolveModel(providerID: "cot-gw-1", modelID: "shared-model", in: catalog)
            == PiHarnessDialect.ModelEntry(provider: "other", id: "shared-model"))
        // Unknown or empty model ids never resolve — the caller must fail loudly.
        #expect(PiHarnessDialect.omp.resolveModel(providerID: "omp-gw", modelID: "missing", in: catalog) == nil)
        #expect(PiHarnessDialect.omp.resolveModel(providerID: "omp-gw", modelID: "  ", in: catalog) == nil)

        // pi exposes `ask_user` directly; omp wraps it in its `eval` bridge, so the outer call must count too.
        let evalArgs: [String: Any] = ["language": "py", "code": "await tool.ask_user({\"question\": \"q\"})"]
        #expect(PiHarnessDialect.pi.isAskUserToolCall(toolName: "ask_user", args: nil))
        #expect(!PiHarnessDialect.pi.isAskUserToolCall(toolName: "eval", args: evalArgs))
        #expect(PiHarnessDialect.omp.isAskUserToolCall(toolName: "ask_user", args: nil))
        #expect(PiHarnessDialect.omp.isAskUserToolCall(toolName: "eval", args: evalArgs))
        #expect(!PiHarnessDialect.omp.isAskUserToolCall(toolName: "bash", args: ["command": "ls"]))
        #expect(!PiHarnessDialect.omp.isAskUserToolCall(toolName: "eval", args: nil))
    }


    // MARK: 11. omp Dialect Runs One Turn Behind The `ready` Handshake

    /// Writes a self-contained mock `omp --mode rpc` script: it delays `ready`, records any command that
    /// arrives before the handshake, and answers one prompt with omp-shaped frames.
    private func writeMockOmpRPCScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-omp-rpc.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, threading, time

        HERE = os.path.dirname(os.path.abspath(__file__))
        MARKER = os.path.join(HERE, "early-command.txt")
        lock = threading.Lock()
        state = {"ready": False}

        def emit(obj):
            sys.stdout.write(json.dumps(obj) + "\\n")
            sys.stdout.flush()

        def handle(cmd):
            cid = cmd.get("id")
            ctype = cmd.get("type")
            if ctype == "get_available_models":
                emit({"type": "response", "id": cid, "command": ctype, "success": True,
                      "data": {"models": [{"id": "mock-model", "provider": "mock-provider"},
                                          {"id": "other-model", "provider": "mock-provider"}]}})
                return
            if ctype in ("set_model", "set_thinking_level", "new_session", "get_state", "abort"):
                emit({"type": "response", "id": cid, "command": ctype, "success": True})
                return
            if ctype == "negotiate_protocol":
                emit({"type": "response", "id": cid, "command": ctype, "success": True,
                      "data": {"protocolVersion": cmd.get("protocolVersion")}})
                return
            if ctype == "set_subagent_subscription":
                emit({"type": "response", "id": cid, "command": ctype, "success": True,
                      "data": {"level": cmd.get("level")}})
                return
            if ctype != "prompt":
                return
            emit({"type": "response", "id": cid, "command": "prompt", "success": True})
            if "CASE_ERROR" in cmd.get("message", ""):
                emit({"type": "agent_end", "messages": [], "isTerminal": True, "yielded": True})
                emit({"type": "prompt_result", "id": cid, "agentInvoked": True, "status": "error", "error": {"message": "omp mock failure"}})
                emit({"type": "session_settled"})
                return
            emit({"type": "thinking_level_changed", "thinkingLevel": "low"})
            emit({"type": "agent_start"})
            emit({"type": "turn_start"})
            emit({"type": "message_start", "message": {"role": "assistant", "content": []}, "messageId": "msg-1"})
            emit({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "contentIndex": 0, "delta": "OMP_"}})
            emit({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "contentIndex": 0, "delta": "MOCK_OK"}})
            emit({"type": "message_update", "assistantMessageEvent": {"type": "text_end", "contentIndex": 0, "content": "OMP_MOCK_OK"}})
            emit({"type": "message_end", "message": {"role": "assistant", "content": [{"type": "text", "text": "OMP_MOCK_OK"}], "stopReason": "stop"}, "messageId": "msg-1"})
            emit({"type": "turn_end"})
            emit({"type": "agent_end", "messages": [], "isTerminal": True, "yielded": True})
            emit({"type": "prompt_result", "id": cid, "agentInvoked": True, "status": "completed", "sessionSettled": True})
            emit({"type": "session_settled"})

        def reader():
            for raw in sys.stdin:
                raw = raw.strip()
                if not raw:
                    continue
                with lock:
                    if not state["ready"]:
                        with open(MARKER, "w") as fh:
                            fh.write(raw)
                try:
                    cmd = json.loads(raw)
                except Exception:
                    continue
                handle(cmd)

        threading.Thread(target=reader, daemon=True).start()
        time.sleep(0.6)
        with lock:
            state["ready"] = True
        emit({"type": "ready", "protocolVersion": 1, "supportedProtocolVersions": [1, 2], "maxFrameBytes": 1048576, "maxReassembledFrameBytes": 67108864})
        emit({"type": "available_commands_update", "commands": []})
        emit({"type": "rpc_chunk", "id": "chunk-1", "index": 0, "total": 1, "data": "{}"})
        threading.Event().wait()
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }


    private func makeOmpTurnRequest(in tempDir: URL, agentDir: URL, mockOmp: URL, userPrompt: String) -> PiRPCTurnRequest {
        PiRPCTurnRequest(
            channel: .butler,
            dialect: .omp,
            binaryPath: mockOmp.path(percentEncoded: false),
            agentDirectoryURL: agentDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "omp-1",
            workingDirectoryURL: nil,
            logicalSessionKey: "omp-sess-1",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: userPrompt,
            priorHistoryContext: nil
        )
    }


    private func makeOmpRuntime() -> PiRPCRuntime {
        PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 20,
            abortGraceMilliseconds: 120
        ))
    }


    @Test func ompDialectWaitsForReadyFrameAndSettlesOnPromptResult() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpRPCScript(in: tempDir)
        let agentDir = tempDir.appending(path: "OmpKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: agentDir.appending(path: "extensions", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("// noop".utf8).write(to: agentDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))

        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        var sawSettled = false
        let result = try await runtime.runTurn(
            self.makeOmpTurnRequest(in: tempDir, agentDir: agentDir, mockOmp: mockOmp, userPrompt: "hello omp")
        ) { event in
            if case .settled = event { sawSettled = true }
        }

        #expect(result.text == "OMP_MOCK_OK")
        #expect(result.toolNames.isEmpty)
        #expect(sawSettled)
        // No command may reach the daemon before its `ready` frame.
        #expect(!FileManager.default.fileExists(atPath: tempDir.appending(path: "early-command.txt").path(percentEncoded: false)))
    }


    @Test func ompDialectFailsTurnOnErrorPromptResult() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpRPCScript(in: tempDir)
        let agentDir = tempDir.appending(path: "OmpKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: agentDir.appending(path: "extensions", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("// noop".utf8).write(to: agentDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))

        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        do {
            _ = try await runtime.runTurn(
                self.makeOmpTurnRequest(in: tempDir, agentDir: agentDir, mockOmp: mockOmp, userPrompt: "CASE_ERROR")
            ) { _ in }
            Issue.record("Expected an error prompt_result to fail the turn")
        } catch {
            #expect("\(error)".contains("omp mock failure"))
        }
    }


    // MARK: 12. Idle Daemon Reclaim Rule (Pure) & One-Shot Reclaim Scheduling

    @Test func piDaemonIdleReclaimRuleReclaimsOnlyQuietRunningDaemons() {
        let threshold = PiDaemonIdleReclaim.defaultIdleThresholdSeconds
        #expect(threshold == 300.0)

        func snapshot(
            idleSeconds: Double = threshold + 1,
            isDaemonRunning: Bool = true,
            hasInFlightTurn: Bool = false,
            hasPendingExtensionUI: Bool = false,
            hasPendingResponses: Bool = false
        ) -> PiDaemonIdleReclaim.Snapshot {
            PiDaemonIdleReclaim.Snapshot(
                idleSeconds: idleSeconds,
                isDaemonRunning: isDaemonRunning,
                hasInFlightTurn: hasInFlightTurn,
                hasPendingExtensionUI: hasPendingExtensionUI,
                hasPendingResponses: hasPendingResponses
            )
        }

        // Quiet past the threshold → reclaim (boundary included)
        #expect(PiDaemonIdleReclaim.shouldReclaim(snapshot()))
        #expect(PiDaemonIdleReclaim.shouldReclaim(snapshot(idleSeconds: threshold)))
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(idleSeconds: threshold - 0.5)))
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(idleSeconds: 0)))

        // Any in-flight work keeps the daemon alive
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(hasInFlightTurn: true)))
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(hasPendingExtensionUI: true)))
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(hasPendingResponses: true)))
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(
            hasInFlightTurn: true,
            hasPendingExtensionUI: true,
            hasPendingResponses: true
        )))

        // An already-exited daemon is never reclaimed twice
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(isDaemonRunning: false)))
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(isDaemonRunning: false, hasInFlightTurn: true)))

        // Custom threshold is honored
        #expect(PiDaemonIdleReclaim.shouldReclaim(snapshot(idleSeconds: 1), idleThresholdSeconds: 0.5))
        #expect(!PiDaemonIdleReclaim.shouldReclaim(snapshot(idleSeconds: 1), idleThresholdSeconds: 5))
    }


    @Test func piRPCRuntimeReclaimsIdleDaemonAndRespawnsOnNextTurn() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockPi = try self.writeMockPiRPCScript(in: tempDir)
        let piDir = tempDir.appending(path: "PiKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: piDir.appending(path: "extensions", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("// noop".utf8).write(to: piDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))

        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 15,
            abortGraceMilliseconds: 120,
            idleReclaimSeconds: 0.4
        ))
        defer { Task { await runtime.shutdownAll() } }

        let request = PiRPCTurnRequest(
            channel: .butler,
            binaryPath: mockPi.path(percentEncoded: false),
            agentDirectoryURL: piDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: "idle-sess",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: "NORMAL_IDLE_TURN",
            priorHistoryContext: nil
        )

        let first = try await runtime.runTurn(request) { _ in }
        #expect(first.text == "OK_RECOVERY_REPLY")
        #expect(await runtime.hasWarmDaemon(channel: .butler))

        // Quiet past the threshold → the armed one-shot timer reclaims the daemon.
        try await Task.sleep(for: .seconds(1.2))
        #expect(!(await runtime.hasWarmDaemon(channel: .butler)))

        // The next turn must respawn a fresh daemon on its own.
        let second = try await runtime.runTurn(request) { _ in }
        #expect(second.text == "OK_RECOVERY_REPLY")
        #expect(await runtime.hasWarmDaemon(channel: .butler))
    }
    
    
    // MARK: 13. Opt-In Slot Concurrency (M4(b) Prerequisite)
    
    /// Thread-safe event sink: `runTurn`'s `onEvent` is `@MainActor @Sendable`, so a locked box keeps the
    /// per-turn assertions independent of scheduling.
    private final class TurnEventRecorder: @unchecked Sendable {
        
        private let lock = NSLock()
        private var storage: [PiAgentStreamEvent] = []
        
        func record(_ event: PiAgentStreamEvent) {
            self.lock.lock()
            self.storage.append(event)
            self.lock.unlock()
        }
        
        var events: [PiAgentStreamEvent] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.storage
        }
        
        var texts: [String] {
            self.events.compactMap { event in
                switch event {
                    case .textDelta(let text), .textEnd(let text): text
                    default: nil
                }
            }
        }
        
        var toolCallIDs: [String] {
            self.events.compactMap { event in
                switch event {
                    case .toolStart(let id, _, _, _, _): id
                    case .toolEnd(let id, _, _, _, _): id
                    default: nil
                }
            }
        }
    }
    
    
    /// Writes a mock `pi --mode rpc` script that answers each prompt on its own thread, echoes the turn marker
    /// into every frame, logs every received command per daemon, and emits a decoy response for a foreign id.
    private func writeMockConcurrentPiRPCScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-pi-concurrent-rpc.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, threading, time

        args = sys.argv[1:]
        session_dir = ""
        for i, a in enumerate(args):
            if a == "--session-dir" and i + 1 < len(args):
                session_dir = args[i + 1]
        TAG = os.path.basename(session_dir.rstrip("/")) or "main"
        LOG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cmds-" + TAG + ".log")
        lock = threading.Lock()

        def emit(obj):
            with lock:
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()

        def log_cmd(raw):
            with lock:
                with open(LOG, "a") as fh:
                    fh.write(raw + "\\n")

        def marker_of(msg):
            for m in ("TURN_A", "TURN_B", "TURN_C"):
                if m in msg:
                    return m
            return "UNKNOWN"

        def hold_seconds(msg):
            if "SLOW2" in msg:
                return 2.0
            if "SLOW" in msg:
                return 0.9
            return 0.05

        def handle_prompt(cmd):
            cid = cmd.get("id")
            msg = cmd.get("message", "")
            marker = marker_of(msg)
            emit({"type": "response", "id": cid, "command": "prompt", "success": True})
            # Decoy: a response for an id this runtime never issued must never settle another caller.
            emit({"type": "response", "id": "decoy-foreign-id", "command": "prompt", "success": True})
            emit({"type": "tool_execution_start", "toolCallId": "tc-" + marker, "toolName": "lookup_stock_quote", "args": {"query": marker}})
            time.sleep(hold_seconds(msg))
            emit({"type": "tool_execution_end", "toolCallId": "tc-" + marker, "toolName": "lookup_stock_quote", "isError": False, "result": "RESULT_" + marker})
            emit({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "contentIndex": 0, "delta": "REPLY_" + marker}})
            emit({"type": "agent_settled"})

        def handle(cmd):
            ctype = cmd.get("type")
            if ctype == "prompt":
                threading.Thread(target=handle_prompt, args=(cmd,), daemon=True).start()
                return
            emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True})

        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            log_cmd(raw)
            try:
                cmd = json.loads(raw)
            except Exception:
                continue
            handle(cmd)
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }
    
    
    private func commandLog(in dir: URL, daemonTag: String) -> String {
        let url = dir.appending(path: "cmds-\(daemonTag).log")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
    
    
    private func makeConcurrentTurnRequest(
        mockPi: URL,
        piDir: URL,
        tempDir: URL,
        userPrompt: String,
        sessionKey: String,
        slot: Int?
    ) -> PiRPCTurnRequest {
        PiRPCTurnRequest(
            channel: .butler,
            binaryPath: mockPi.path(percentEncoded: false),
            agentDirectoryURL: piDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: sessionKey,
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: userPrompt,
            priorHistoryContext: nil,
            concurrentSlot: slot
        )
    }
    
    
    private func makeConcurrentPiDirectory(in tempDir: URL) throws -> URL {
        let piDir = tempDir.appending(path: "PiKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: piDir.appending(path: "extensions", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("// noop".utf8).write(to: piDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))
        return piDir
    }
    
    
    @Test func piRPCRuntimeRunsConcurrentSlotTurnsWithoutCancellingEachOther() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockConcurrentPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        
        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 15,
            abortGraceMilliseconds: 120,
            idleReclaimSeconds: 30
        ))
        defer { Task { await runtime.shutdownAll() } }
        
        let recorderA = TurnEventRecorder()
        let recorderB = TurnEventRecorder()
        
        // Slot 1 is still streaming when slot 2 starts: neither turn may cancel the other.
        async let slowTurn = runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_A SLOW", sessionKey: "sess-a", slot: 1
            )
        ) { event in recorderA.record(event) }
        try await Task.sleep(for: .milliseconds(150))
        let fastResult = try await runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_B", sessionKey: "sess-b", slot: 2
            )
        ) { event in recorderB.record(event) }
        let slowResult = try await slowTurn
        
        #expect(slowResult.text == "REPLY_TURN_A")
        #expect(fastResult.text == "REPLY_TURN_B")
        #expect(slowResult.toolNames == ["lookup_stock_quote"])
        #expect(fastResult.toolNames == ["lookup_stock_quote"])
        
        // Responses never cross: each turn only ever saw its own text, tool calls, and result.
        #expect(!recorderA.texts.isEmpty)
        #expect(!recorderB.texts.isEmpty)
        #expect(recorderA.texts.allSatisfy { $0.contains("TURN_A") && !$0.contains("TURN_B") })
        #expect(recorderB.texts.allSatisfy { $0.contains("TURN_B") && !$0.contains("TURN_A") })
        #expect(recorderA.toolCallIDs.allSatisfy { $0 == "tc-TURN_A" })
        #expect(recorderB.toolCallIDs.allSatisfy { $0 == "tc-TURN_B" })
        
        // Neither daemon was ever told to abort, and the decoy foreign response settled nobody.
        let logA = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s1")
        let logB = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s2")
        #expect(!logA.isEmpty && !logB.isEmpty)
        #expect(!logA.contains("\"type\":\"abort\""))
        #expect(!logB.contains("\"type\":\"abort\""))
        #expect(logA.contains("TURN_A") && !logA.contains("TURN_B"))
        #expect(logB.contains("TURN_B") && !logB.contains("TURN_A"))
        
        // Two independent warm daemons; the channel's main daemon was never spawned.
        #expect(await runtime.hasWarmDaemon(channel: .butler, slot: 1))
        #expect(await runtime.hasWarmDaemon(channel: .butler, slot: 2))
        #expect(!(await runtime.hasWarmDaemon(channel: .butler)))
    }
    
    
    @Test func piRPCRuntimeReclaimsOnlyTheQuietSlotWhileAnotherSlotIsInFlight() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockConcurrentPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        
        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 15,
            abortGraceMilliseconds: 120,
            idleReclaimSeconds: 0.4
        ))
        defer { Task { await runtime.shutdownAll() } }
        
        async let slowTurn = runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_A SLOW2", sessionKey: "sess-a", slot: 1
            )
        ) { _ in }
        try await Task.sleep(for: .milliseconds(150))
        let fastResult = try await runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_B", sessionKey: "sess-b", slot: 2
            )
        ) { _ in }
        #expect(fastResult.text == "REPLY_TURN_B")
        
        // Slot 2 has been quiet past the threshold while slot 1 still streams: only slot 2 may be reclaimed.
        try await Task.sleep(for: .seconds(1.2))
        #expect(!(await runtime.hasWarmDaemon(channel: .butler, slot: 2)))
        #expect(await runtime.hasWarmDaemon(channel: .butler, slot: 1))
        
        let slowResult = try await slowTurn
        #expect(slowResult.text == "REPLY_TURN_A")
        #expect(await runtime.hasWarmDaemon(channel: .butler, slot: 1))
    }
    
    
    @Test func piRPCRuntimeStillCancelsThePreviousTurnWithoutOptIn() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockConcurrentPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        
        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 15,
            abortGraceMilliseconds: 120,
            idleReclaimSeconds: 30
        ))
        defer { Task { await runtime.shutdownAll() } }
        
        // Default path: no `concurrentSlot`, so the second turn cancels the first exactly like today.
        let first = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_A SLOW2", sessionKey: "sess-main-1", slot: nil
                )
            ) { _ in }
        }
        try await Task.sleep(for: .milliseconds(250))
        let second = try await runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_B", sessionKey: "sess-main-2", slot: nil
            )
        ) { _ in }
        #expect(second.text == "REPLY_TURN_B")
        
        do {
            _ = try await first.value
            Issue.record("Expected the second default-path turn to cancel the first")
        } catch is CancellationError {
            // Expected: unchanged single-daemon semantics.
        }
        
        #expect(self.commandLog(in: tempDir, daemonTag: "rpc-butler").contains("\"type\":\"abort\""))
        #expect(await runtime.hasWarmDaemon(channel: .butler))
        #expect(!(await runtime.hasWarmDaemon(channel: .butler, slot: 1)))
    }
    
    
    @Test func piRPCRuntimeRefusesMoreSlotDaemonsThanThePolicyAllows() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockConcurrentPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        
        let runtime = PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 5,
            workspaceToolTimeoutSeconds: 5,
            idleTurnTimeoutSeconds: 10,
            maxTurnDurationSeconds: 15,
            abortGraceMilliseconds: 120,
            idleReclaimSeconds: 30,
            maxConcurrentSlotDaemons: 1
        ))
        defer { Task { await runtime.shutdownAll() } }
        
        let first = try await runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_A", sessionKey: "sess-a", slot: 1
            )
        ) { _ in }
        #expect(first.text == "REPLY_TURN_A")
        
        do {
            _ = try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_B", sessionKey: "sess-b", slot: 2
                )
            ) { _ in }
            Issue.record("Expected the slot budget to refuse a second concurrent daemon")
        } catch {
            #expect("\(error)".contains("上限") || "\(error)".contains("limit"))
        }
        #expect(!(await runtime.hasWarmDaemon(channel: .butler, slot: 2)))
    }
    
    
    @Test func piRPCTurnRequestKeepsSingleDaemonSemanticsByDefault() {
        let request = PiRPCTurnRequest(
            channel: .butler,
            binaryPath: "/bin/echo",
            agentDirectoryURL: URL(filePath: "/tmp"),
            databasePath: "/tmp/cot.sqlite3",
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: "sess",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: "hello",
            priorHistoryContext: nil
        )
        #expect(request.concurrentSlot == nil)
        #expect(request.dialect == .pi)
    }
    
    
    // MARK: 14. Needs-you Questions On Opt-In Slot Daemons
    
    /// Thread-safe Needs-you sink: keeps the questions one turn raised and the ids it was told are closed.
    private final class NeedsYouEventRecorder: @unchecked Sendable {
        
        private let lock = NSLock()
        private var raised: [PiExtensionUIRequest] = []
        private var closed: [String] = []
        
        func record(_ event: PiAgentStreamEvent) {
            self.lock.lock()
            switch event {
                case .needsYou(let request): self.raised.append(request)
                case .needsYouClosed(let id): self.closed.append(id)
                default: break
            }
            self.lock.unlock()
        }
        
        var questions: [PiExtensionUIRequest] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.raised
        }
        
        var closedIDs: [String] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.closed
        }
    }
    
    
    private func waitForQuestion(_ recorder: NeedsYouEventRecorder, timeoutSeconds: Double = 8) async throws -> PiExtensionUIRequest? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let request = recorder.questions.first { return request }
            try await Task.sleep(for: .milliseconds(40))
        }
        return nil
    }
    
    
    private func waitForClosedID(_ recorder: NeedsYouEventRecorder, timeoutSeconds: Double = 8) async throws -> String? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let id = recorder.closedIDs.first { return id }
            try await Task.sleep(for: .milliseconds(40))
        }
        return nil
    }
    
    
    /// Polls one daemon's command log until `needle` shows up: the mock child logs a command only after it read it.
    private func waitForCommandLog(in dir: URL, daemonTag: String, containing needle: String, timeoutSeconds: Double = 5) async throws -> String {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var log = ""
        while Date() < deadline {
            log = self.commandLog(in: dir, daemonTag: daemonTag)
            if log.contains(needle) { return log }
            try await Task.sleep(for: .milliseconds(40))
        }
        return log
    }
    
    
    private func makeNeedsYouRuntime(idleReclaimSeconds: Double = 30) -> PiRPCRuntime {
        PiRPCRuntime(timeoutPolicy: .init(
            promptAckSeconds: 6,
            cotToolTimeoutSeconds: 20,
            workspaceToolTimeoutSeconds: 20,
            idleTurnTimeoutSeconds: 20,
            maxTurnDurationSeconds: 30,
            abortGraceMilliseconds: 120,
            idleReclaimSeconds: idleReclaimSeconds
        ))
    }
    
    
    /// Writes a mock `pi --mode rpc` script that raises one blocking `ask_user` dialog per prompt and keeps the tool
    /// call blocked until the host answers it. Every daemon assigns the SAME raw dialog id (`ext-1`), so the host
    /// must keep two daemons apart by daemon key. `NOASK` prompts settle without a dialog; `NOASKTOOL` prompts raise
    /// a dialog with no in-flight `ask_user` tool call, which must stay headless.
    private func writeMockNeedsYouPiRPCScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-pi-needsyou-rpc.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, threading, time

        args = sys.argv[1:]
        session_dir = ""
        for i, a in enumerate(args):
            if a == "--session-dir" and i + 1 < len(args):
                session_dir = args[i + 1]
        TAG = os.path.basename(session_dir.rstrip("/")) or "main"
        LOG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cmds-" + TAG + ".log")
        lock = threading.Lock()
        pending = {}

        def emit(obj):
            with lock:
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()

        def log_cmd(raw):
            with lock:
                with open(LOG, "a") as fh:
                    fh.write(raw + "\\n")

        def marker_of(msg):
            for m in ("TURN_A", "TURN_B", "TURN_C"):
                if m in msg:
                    return m
            return "UNKNOWN"

        def settle(marker, text):
            emit({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "contentIndex": 0, "delta": text}})
            emit({"type": "agent_settled"})

        def handle_prompt(cmd):
            cid = cmd.get("id")
            msg = cmd.get("message", "")
            marker = marker_of(msg)
            emit({"type": "response", "id": cid, "command": "prompt", "success": True})
            if "NOASKTOOL" in msg:
                emit({"type": "extension_ui_request", "id": "ext-headless", "method": "select", "title": "Q_" + marker, "options": ["YES"]})
                time.sleep(0.2)
                settle(marker, "REPLY_" + marker)
                return
            if "NOASK" in msg:
                emit({"type": "tool_execution_start", "toolCallId": "tc-" + marker, "toolName": "lookup_stock_quote", "args": {"query": marker}})
                emit({"type": "tool_execution_end", "toolCallId": "tc-" + marker, "toolName": "lookup_stock_quote", "isError": False, "result": "RESULT_" + marker})
                settle(marker, "REPLY_" + marker)
                return
            emit({"type": "tool_execution_start", "toolCallId": "tc-" + marker, "toolName": "ask_user", "args": {"question": "Q_" + marker}})
            entry = {"event": threading.Event(), "value": "NONE"}
            with lock:
                pending["ext-1"] = entry
            emit({"type": "extension_ui_request", "id": "ext-1", "method": "select", "title": "Q_" + marker, "options": ["YES_" + marker, "NO_" + marker]})
            entry["event"].wait(timeout=25)
            answer = entry["value"]
            emit({"type": "tool_execution_end", "toolCallId": "tc-" + marker, "toolName": "ask_user", "isError": False, "result": "ANSWERED_" + marker})
            settle(marker, "REPLY_" + marker + "_" + str(answer))

        def handle(cmd):
            ctype = cmd.get("type")
            if ctype == "prompt":
                threading.Thread(target=handle_prompt, args=(cmd,), daemon=True).start()
                return
            if ctype == "extension_ui_response":
                with lock:
                    entry = pending.get(cmd.get("id"))
                if entry is not None:
                    entry["value"] = "CANCELLED" if cmd.get("cancelled") else str(cmd.get("value", ""))
                    entry["event"].set()
                return
            emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True})

        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            log_cmd(raw)
            try:
                cmd = json.loads(raw)
            except Exception:
                continue
            handle(cmd)
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }
    
    
    @Test func piDaemonKeyQualifiesNeedsYouIdsPerSlotOnly() {
        // The main daemon keeps Pi's raw request id byte-identical; a slot gets a slot-qualified host id.
        #expect(PiDaemonKey.main(.butler).needsYouRequestID("ext-1") == "ext-1")
        #expect(PiDaemonKey(channel: .butler, slot: 1).needsYouRequestID("ext-1") == "ext-1#slot1")
        #expect(PiDaemonKey(channel: .butler, slot: 2).needsYouRequestID("ext-1") == "ext-1#slot2")
        #expect(PiDaemonKey(channel: .butler, slot: 1).needsYouRequestID("ext-1")
            != PiDaemonKey(channel: .butler, slot: 2).needsYouRequestID("ext-1"))
    }
    
    
    @Test func piRPCRuntimeEscalatesSlotAskUserIntoTheSharedNeedsYouQueue() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockNeedsYouPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        let runtime = self.makeNeedsYouRuntime()
        defer { Task { await runtime.shutdownAll() } }
        
        let recorder = NeedsYouEventRecorder()
        let turn = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_A ASK", sessionKey: "sess-a", slot: 1
                )
            ) { event in recorder.record(event) }
        }
        
        let question = try await self.waitForQuestion(recorder)
        #expect(question?.id == "ext-1#slot1")
        #expect(question?.channel == .butler)
        #expect(question?.method == "select")
        #expect(question?.question == "Q_TURN_A")
        #expect(question?.options == ["YES_TURN_A", "NO_TURN_A"])
        // The channel's main daemon was never spawned, so this question can only belong to the slot.
        #expect(!(await runtime.hasWarmDaemon(channel: .butler)))
        #expect(await runtime.hasWarmDaemon(channel: .butler, slot: 1))
        
        let delivered = await runtime.respondToExtensionUI(requestID: "ext-1#slot1", value: "YES_TURN_A")
        #expect(delivered)
        let result = try await turn.value
        #expect(result.text == "REPLY_TURN_A_YES_TURN_A")
        
        // The answer went back to the slot's own daemon under the id that daemon assigned.
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s1")
        #expect(log.contains("\"type\":\"extension_ui_response\""))
        #expect(log.contains("\"id\":\"ext-1\""))
        #expect(log.contains("\"value\":\"YES_TURN_A\""))
    }
    
    
    @Test func piRPCRuntimeRoutesSlotAnswersToTheirOwnDaemon() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockNeedsYouPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        let runtime = self.makeNeedsYouRuntime()
        defer { Task { await runtime.shutdownAll() } }
        
        let recorderA = NeedsYouEventRecorder()
        let recorderB = NeedsYouEventRecorder()
        let turnA = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_A ASK", sessionKey: "sess-a", slot: 1
                )
            ) { event in recorderA.record(event) }
        }
        let turnB = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_B ASK", sessionKey: "sess-b", slot: 2
                )
            ) { event in recorderB.record(event) }
        }
        
        let questionA = try await self.waitForQuestion(recorderA)
        let questionB = try await self.waitForQuestion(recorderB)
        // Both daemons assigned the same raw id: the host queue must keep them apart by daemon key.
        #expect(questionA?.id == "ext-1#slot1")
        #expect(questionB?.id == "ext-1#slot2")
        #expect(questionA?.id != questionB?.id)
        
        // Answer out of order: slot 2 first, while slot 1 stays blocked and answerable.
        let deliveredB = await runtime.respondToExtensionUI(requestID: "ext-1#slot2", value: "YES_TURN_B")
        #expect(deliveredB)
        let resultB = try await turnB.value
        #expect(resultB.text == "REPLY_TURN_B_YES_TURN_B")
        #expect(recorderA.closedIDs.isEmpty)
        
        let deliveredA = await runtime.respondToExtensionUI(requestID: "ext-1#slot1", value: "YES_TURN_A")
        #expect(deliveredA)
        let resultA = try await turnA.value
        #expect(resultA.text == "REPLY_TURN_A_YES_TURN_A")
        
        // Each daemon received only its own answer.
        let logA = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s1")
        let logB = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s2")
        #expect(logA.contains("\"value\":\"YES_TURN_A\""))
        #expect(!logA.contains("\"value\":\"YES_TURN_B\""))
        #expect(logB.contains("\"value\":\"YES_TURN_B\""))
        #expect(!logB.contains("\"value\":\"YES_TURN_A\""))
    }
    
    
    @Test func piRPCRuntimeAbortOfOneSlotClosesOnlyItsOwnQuestion() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockNeedsYouPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        let runtime = self.makeNeedsYouRuntime()
        defer { Task { await runtime.shutdownAll() } }
        
        let recorderMain = NeedsYouEventRecorder()
        let recorderA = NeedsYouEventRecorder()
        let recorderB = NeedsYouEventRecorder()
        let mainTurn = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_C ASK", sessionKey: "sess-main", slot: nil
                )
            ) { event in recorderMain.record(event) }
        }
        let turnA = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_A ASK", sessionKey: "sess-a", slot: 1
                )
            ) { event in recorderA.record(event) }
        }
        let turnB = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_B ASK", sessionKey: "sess-b", slot: 2
                )
            ) { event in recorderB.record(event) }
        }
        
        let questionMain = try await self.waitForQuestion(recorderMain)
        let questionA = try await self.waitForQuestion(recorderA)
        let questionB = try await self.waitForQuestion(recorderB)
        #expect(questionMain?.id == "ext-1")
        #expect(questionA?.id == "ext-1#slot1")
        #expect(questionB?.id == "ext-1#slot2")
        
        await runtime.abort(channel: .butler, slot: 1)
        
        let closedA = try await self.waitForClosedID(recorderA)
        #expect(closedA == "ext-1#slot1")
        // The sibling slot and the main daemon keep their own questions.
        #expect(recorderB.closedIDs.isEmpty)
        #expect(recorderMain.closedIDs.isEmpty)
        // A released dialog can no longer be answered, so the host can mark it expired.
        let staleA = await runtime.respondToExtensionUI(requestID: "ext-1#slot1", value: "YES_TURN_A")
        #expect(!staleA)
        
        // Only slot 1's daemon was told to cancel its dialog.
        let logA = try await self.waitForCommandLog(in: tempDir, daemonTag: "rpc-butler-s1", containing: "\"cancelled\":true")
        #expect(logA.contains("\"cancelled\":true"))
        
        let deliveredB = await runtime.respondToExtensionUI(requestID: "ext-1#slot2", value: "YES_TURN_B")
        let deliveredMain = await runtime.respondToExtensionUI(requestID: "ext-1", value: "YES_TURN_C")
        #expect(deliveredB)
        #expect(deliveredMain)
        #expect(try await turnB.value.text == "REPLY_TURN_B_YES_TURN_B")
        #expect(try await mainTurn.value.text == "REPLY_TURN_C_YES_TURN_C")
        
        // Both surviving questions were answered on their own daemons and neither was ever cancelled.
        let logB = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s2")
        let logMain = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(logB.contains("\"value\":\"YES_TURN_B\""))
        #expect(!logB.contains("\"cancelled\":true"))
        #expect(logMain.contains("\"value\":\"YES_TURN_C\""))
        #expect(!logMain.contains("\"cancelled\":true"))
        
        do {
            _ = try await turnA.value
            Issue.record("Expected the aborted slot turn to be cancelled")
        } catch is CancellationError {
            // Expected: only slot 1 was aborted.
        }
    }
    
    
    @Test func piRPCRuntimeReclaimingOneSlotKeepsAnotherSlotsQuestion() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockNeedsYouPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        let runtime = self.makeNeedsYouRuntime(idleReclaimSeconds: 0.4)
        defer { Task { await runtime.shutdownAll() } }
        
        let recorderA = NeedsYouEventRecorder()
        let turnA = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_A ASK", sessionKey: "sess-a", slot: 1
                )
            ) { event in recorderA.record(event) }
        }
        let questionA = try await self.waitForQuestion(recorderA)
        #expect(questionA?.id == "ext-1#slot1")
        
        // Slot 2 runs a plain turn and goes quiet past the reclaim threshold while slot 1 still blocks on its question.
        let quiet = try await runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_B NOASK", sessionKey: "sess-b", slot: 2
            )
        ) { _ in }
        #expect(quiet.text == "REPLY_TURN_B")
        
        try await Task.sleep(for: .seconds(1.2))
        #expect(!(await runtime.hasWarmDaemon(channel: .butler, slot: 2)))
        // Reclaiming slot 2 released nothing of slot 1: its daemon, its question, and its answer route are intact.
        #expect(await runtime.hasWarmDaemon(channel: .butler, slot: 1))
        #expect(recorderA.closedIDs.isEmpty)
        
        let delivered = await runtime.respondToExtensionUI(requestID: "ext-1#slot1", value: "YES_TURN_A")
        #expect(delivered)
        #expect(try await turnA.value.text == "REPLY_TURN_A_YES_TURN_A")
    }
    
    
    @Test func piRPCRuntimeKeepsMainDaemonNeedsYouIdsAndHeadlessCancelsOtherDialogs() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let mockPi = try self.writeMockNeedsYouPiRPCScript(in: tempDir)
        let piDir = try self.makeConcurrentPiDirectory(in: tempDir)
        let runtime = self.makeNeedsYouRuntime()
        defer { Task { await runtime.shutdownAll() } }
        
        // Default path (no slot): the host id is Pi's raw request id, exactly as before this cut.
        let recorder = NeedsYouEventRecorder()
        let mainTurn = Task {
            try await runtime.runTurn(
                self.makeConcurrentTurnRequest(
                    mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                    userPrompt: "TURN_A ASK", sessionKey: "sess-main-1", slot: nil
                )
            ) { event in recorder.record(event) }
        }
        let question = try await self.waitForQuestion(recorder)
        #expect(question?.id == "ext-1")
        let delivered = await runtime.respondToExtensionUI(requestID: "ext-1", value: "YES_TURN_A")
        #expect(delivered)
        #expect(try await mainTurn.value.text == "REPLY_TURN_A_YES_TURN_A")
        
        // A dialog with no in-flight `ask_user` tool call stays headless on the main daemon...
        let headlessMain = NeedsYouEventRecorder()
        let second = try await runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_C NOASKTOOL", sessionKey: "sess-main-2", slot: nil
            )
        ) { event in headlessMain.record(event) }
        #expect(second.text == "REPLY_TURN_C")
        #expect(headlessMain.questions.isEmpty)
        let mainLog = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(mainLog.contains("\"id\":\"ext-headless\""))
        #expect(mainLog.contains("\"cancelled\":true"))
        
        // ...and on a slot daemon, under the same escalation rule.
        let headlessSlot = NeedsYouEventRecorder()
        let third = try await runtime.runTurn(
            self.makeConcurrentTurnRequest(
                mockPi: mockPi, piDir: piDir, tempDir: tempDir,
                userPrompt: "TURN_C NOASKTOOL", sessionKey: "sess-slot-1", slot: 1
            )
        ) { event in headlessSlot.record(event) }
        #expect(third.text == "REPLY_TURN_C")
        #expect(headlessSlot.questions.isEmpty)
        let slotLog = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s1")
        #expect(slotLog.contains("\"id\":\"ext-headless\""))
        #expect(slotLog.contains("\"cancelled\":true"))
    }


    // MARK: AgentHarnessSession Conformance (the real runtime answers through the abstraction)

    @Test func piRPCRuntimeRunsATurnAndItsControlSurfaceThroughAgentHarnessSession() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockPi = try self.writeMockPiRPCScript(in: tempDir)
        let piDir = tempDir.appending(path: "PiKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: piDir.appending(path: "extensions", directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )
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

        // The consumer only ever sees the protocol.
        let session: any AgentHarnessSession = runtime
        #expect(await session.hasWarmDaemon(channel: .butler) == false)
        #expect(await session.hasWarmDaemon(channel: .butler, slot: 1) == false)

        let request = PiRPCTurnRequest(
            channel: .butler,
            binaryPath: mockPi.path(percentEncoded: false),
            agentDirectoryURL: piDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "s1",
            workingDirectoryURL: nil,
            logicalSessionKey: "protocol-1",
            providerID: "mock-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: "NORMAL_TURN",
            priorHistoryContext: nil
        )
        var sawSettled = false
        let result = try await session.runTurn(request) { event in
            if case .settled = event { sawSettled = true }
        }
        #expect(result.text == "OK_RECOVERY_REPLY")
        #expect(result.toolNames == ["lookup_stock_quote"])
        #expect(sawSettled)
        #expect(await session.hasWarmDaemon(channel: .butler))

        // Abort, session reset, dialog answering, and shutdown all answer through the same abstraction.
        await session.abort(channel: .butler)
        await session.abort(channel: .butler, slot: 1)
        await session.resetSession(channel: .butler, forceAbort: true)
        await session.resetSession(channel: .butler, slot: 1, forceAbort: true)
        #expect(await session.respondToExtensionUI(requestID: "unknown", value: nil, confirmed: nil, cancelled: true) == false)

        await session.shutdownAll()
        #expect(await session.hasWarmDaemon(channel: .butler) == false)
    }


    // MARK: omp Ask-User Round Trip (real omp shapes: `eval`-bridged tool call + `extension_ui_request`)

    /// Writes a mock `omp --mode rpc` daemon that answers `get_available_models` / `set_model`, records its argv
    /// and every command it receives, and raises one blocking dialog through the `eval` bridge the way omp does:
    /// the outer tool call is `eval`, its code mentions `ask_user`, and the dialog keeps the tool blocked until
    /// the host answers it. `CANCEL_NOTICE` makes the daemon drop that dialog itself and report it the way omp
    /// does (`method: "cancel"` naming the dropped dialog); `NOASKTOOL` raises a dialog with no `ask_user` call;
    /// `UNKNOWN_MODEL` answers the catalog without the requested model.
    private func writeMockOmpNeedsYouRPCScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-omp-needsyou-rpc.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, threading, time

        args = sys.argv[1:]
        HERE = os.path.dirname(os.path.abspath(__file__))
        session_dir = ""
        for i, a in enumerate(args):
            if a == "--session-dir" and i + 1 < len(args):
                session_dir = args[i + 1]
        TAG = os.path.basename(session_dir.rstrip("/")) or "main"
        LOG = os.path.join(HERE, "cmds-" + TAG + ".log")
        ARGV = os.path.join(HERE, "argv-" + TAG + ".log")
        lock = threading.Lock()
        pending = {}

        with open(ARGV, "w") as fh:
            fh.write(json.dumps(args))

        def emit(obj):
            with lock:
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()

        def log_cmd(raw):
            with lock:
                with open(LOG, "a") as fh:
                    fh.write(raw + "\\n")

        def settle(text):
            emit({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "contentIndex": 0, "delta": text}})
            emit({"type": "message_end", "message": {"role": "assistant", "content": [{"type": "text", "text": text}], "stopReason": "stop"}, "messageId": "msg-1"})
            emit({"type": "agent_end", "messages": [], "isTerminal": True, "yielded": True})
            emit({"type": "prompt_result", "id": pending.get("prompt_id"), "agentInvoked": True, "status": "completed", "sessionSettled": True})
            emit({"type": "session_settled"})

        def handle_prompt(cmd):
            cid = cmd.get("id")
            msg = cmd.get("message", "")
            pending["prompt_id"] = cid
            emit({"type": "response", "id": cid, "command": "prompt", "success": True})
            emit({"type": "agent_start"})
            emit({"type": "turn_start"})
            if "NOASKTOOL" in msg:
                emit({"type": "extension_ui_request", "id": "omp-ext-headless", "method": "select", "title": "Q_HEADLESS", "options": ["YES"]})
                time.sleep(0.2)
                settle("REPLY_HEADLESS")
                return
            # omp reaches extension tools through its `eval` bridge: the outer tool call is `eval`.
            emit({"type": "tool_execution_start", "toolCallId": "tc-omp-1", "toolName": "eval",
                  "args": {"language": "py", "code": "await tool.ask_user({\\"question\\": \\"Q_OMP\\"})"}})
            entry = {"event": threading.Event(), "value": "NONE"}
            with lock:
                pending["omp-ext-1"] = entry
            emit({"type": "extension_ui_request", "id": "omp-ext-1", "method": "select", "title": "Q_OMP", "options": ["YES_OMP", "NO_OMP"]})
            if "CANCEL_NOTICE" in msg:
                time.sleep(0.3)
                with lock:
                    pending.pop("omp-ext-1", None)
                emit({"type": "extension_ui_request", "id": "omp-cancel-1", "method": "cancel", "targetId": "omp-ext-1"})
                emit({"type": "tool_execution_end", "toolCallId": "tc-omp-1", "toolName": "eval", "isError": False, "result": "DROPPED"})
                settle("REPLY_OMP_DROPPED")
                return
            entry["event"].wait(timeout=25)
            answer = entry["value"]
            emit({"type": "tool_execution_end", "toolCallId": "tc-omp-1", "toolName": "eval", "isError": False, "result": "ANSWERED"})
            settle("REPLY_OMP_" + str(answer))

        def handle(cmd):
            ctype = cmd.get("type")
            if ctype == "prompt":
                threading.Thread(target=handle_prompt, args=(cmd,), daemon=True).start()
                return
            if ctype == "extension_ui_response":
                with lock:
                    entry = pending.get(cmd.get("id"))
                if entry is not None:
                    entry["value"] = "CANCELLED" if cmd.get("cancelled") else str(cmd.get("value", ""))
                    entry["event"].set()
                return
            if ctype == "get_available_models":
                models = [{"id": "other-model", "provider": "omp-provider"}]
                if "UNKNOWN_MODEL" not in open(LOG).read():
                    models.append({"id": "mock-model", "provider": "omp-provider"})
                emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True, "data": {"models": models}})
                return
            if ctype == "set_model":
                emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True, "data": {}})
                return
            emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True})

        emit({"type": "ready", "protocolVersion": 1, "supportedProtocolVersions": [1, 2], "maxFrameBytes": 1048576, "maxReassembledFrameBytes": 67108864})
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            log_cmd(raw)
            try:
                cmd = json.loads(raw)
            except Exception:
                continue
            handle(cmd)
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }


    private func makeOmpNeedsYouRequest(
        mockOmp: URL,
        agentDir: URL,
        tempDir: URL,
        userPrompt: String,
        sessionKey: String = "omp-needsyou-1",
        concurrentSlot: Int? = nil
    ) -> PiRPCTurnRequest {
        PiRPCTurnRequest(
            channel: .butler,
            dialect: .omp,
            binaryPath: mockOmp.path(percentEncoded: false),
            agentDirectoryURL: agentDir,
            databasePath: tempDir.appending(path: "cot.sqlite3").path(percentEncoded: false),
            workspaceConfigStamp: "omp-needsyou",
            workingDirectoryURL: nil,
            logicalSessionKey: sessionKey,
            providerID: "omp-provider",
            modelID: "mock-model",
            thinkingLevel: nil,
            systemPrompt: "sys",
            userPrompt: userPrompt,
            priorHistoryContext: nil,
            concurrentSlot: concurrentSlot
        )
    }


    private func makeOmpNeedsYouDirectory(in tempDir: URL) throws -> URL {
        let agentDir = tempDir.appending(path: "OmpKernel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: agentDir.appending(path: "extensions", directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )
        try Data("// noop".utf8).write(to: agentDir.appending(path: "extensions/\(PiCotToolsExtension.filename)"))
        return agentDir
    }


    @Test func ompDialectEscalatesAskUserBehindTheEvalBridgeAndAnswersTheSameDialog() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpNeedsYouRPCScript(in: tempDir)
        let agentDir = try self.makeOmpNeedsYouDirectory(in: tempDir)
        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        let recorder = NeedsYouEventRecorder()
        let turn = Task {
            try await runtime.runTurn(
                self.makeOmpNeedsYouRequest(mockOmp: mockOmp, agentDir: agentDir, tempDir: tempDir, userPrompt: "ASK")
            ) { event in recorder.record(event) }
        }

        let question = try await self.waitForQuestion(recorder)
        #expect(question?.id == "omp-ext-1")
        #expect(question?.channel == .butler)
        #expect(question?.method == "select")
        #expect(question?.question == "Q_OMP")
        #expect(question?.options == ["YES_OMP", "NO_OMP"])

        let delivered = await runtime.respondToExtensionUI(requestID: "omp-ext-1", value: "YES_OMP")
        #expect(delivered)
        #expect(try await turn.value.text == "REPLY_OMP_YES_OMP")

        // The answer went back under the id that daemon assigned, and the model was resolved through omp's catalog.
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(log.contains("\"type\":\"extension_ui_response\""))
        #expect(log.contains("\"id\":\"omp-ext-1\""))
        #expect(log.contains("\"value\":\"YES_OMP\""))
        #expect(log.contains("\"type\":\"get_available_models\""))
        #expect(log.contains("\"type\":\"set_model\""))
        #expect(log.contains("\"provider\":\"omp-provider\""))
        #expect(log.contains("\"modelId\":\"mock-model\""))

        // omp must start without `--model` (unknown ids kill the process) and without `--no-ui` (dialogs need it).
        let argv = (try? String(contentsOf: tempDir.appending(path: "argv-rpc-butler.log"), encoding: .utf8)) ?? ""
        #expect(!argv.contains("--model"))
        #expect(!argv.contains("--no-ui"))
        #expect(argv.contains("--no-skills"))
    }


    @Test func ompDialectClosesTheQuestionWhenTheHarnessDropsTheDialogItself() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpNeedsYouRPCScript(in: tempDir)
        let agentDir = try self.makeOmpNeedsYouDirectory(in: tempDir)
        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        let recorder = NeedsYouEventRecorder()
        let result = try await runtime.runTurn(
            self.makeOmpNeedsYouRequest(mockOmp: mockOmp, agentDir: agentDir, tempDir: tempDir, userPrompt: "ASK CANCEL_NOTICE")
        ) { event in recorder.record(event) }

        #expect(result.text == "REPLY_OMP_DROPPED")
        #expect(recorder.questions.map(\.id) == ["omp-ext-1"])
        // The `cancel` notice closes the card, and the host must not answer a dialog the harness already dropped.
        let closed = try await self.waitForClosedID(recorder)
        #expect(closed == "omp-ext-1")
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(!log.contains("\"type\":\"extension_ui_response\""))
        #expect(await runtime.respondToExtensionUI(requestID: "omp-ext-1", value: "YES_OMP") == false)
    }


    @Test func ompDialectKeepsDialogsHeadlessWithoutAnInFlightAskUserCall() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpNeedsYouRPCScript(in: tempDir)
        let agentDir = try self.makeOmpNeedsYouDirectory(in: tempDir)
        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        let recorder = NeedsYouEventRecorder()
        let result = try await runtime.runTurn(
            self.makeOmpNeedsYouRequest(
                mockOmp: mockOmp, agentDir: agentDir, tempDir: tempDir,
                userPrompt: "NOASKTOOL", sessionKey: "omp-needsyou-2"
            )
        ) { event in recorder.record(event) }

        #expect(result.text == "REPLY_HEADLESS")
        #expect(recorder.questions.isEmpty)
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(log.contains("\"id\":\"omp-ext-headless\""))
        #expect(log.contains("\"cancelled\":true"))
    }


    @Test func ompDialectFailsTheTurnLoudlyWhenItsCatalogHasNoSuchModel() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpNeedsYouRPCScript(in: tempDir)
        let agentDir = try self.makeOmpNeedsYouDirectory(in: tempDir)
        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        // The daemon's catalog deliberately omits `mock-model` for this turn.
        try Data("UNKNOWN_MODEL\n".utf8).write(to: tempDir.appending(path: "cmds-rpc-butler.log"), options: .atomic)

        do {
            _ = try await runtime.runTurn(
                self.makeOmpNeedsYouRequest(
                    mockOmp: mockOmp, agentDir: agentDir, tempDir: tempDir,
                    userPrompt: "ASK", sessionKey: "omp-needsyou-3"
                )
            ) { _ in }
            Issue.record("Expected an unresolvable omp model to fail the turn")
        } catch {
            #expect("\(error)".contains("mock-model"))
        }
        // No prompt may be submitted when the model could not be resolved.
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(!log.contains("\"type\":\"prompt\""))
        #expect(!log.contains("\"type\":\"set_model\""))
    }


    // MARK: Harness Handle Call Sites (no consumer reaches `PiRPCRuntime.shared` directly any more)

    /// Records how often one stub session was asked to reap its daemons; never spawns a process.
    private actor ShutdownRecordingHarnessSession: AgentHarnessSession {

        private var shutdowns = 0

        var shutdownCount: Int { self.shutdowns }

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
        func hasWarmDaemon(channel: PiAgentChannel) async -> Bool { false }
        func hasWarmDaemon(channel: PiAgentChannel, slot: Int) async -> Bool { false }

        func respondToExtensionUI(
            requestID: String,
            value: String?,
            confirmed: Bool?,
            cancelled: Bool
        ) async -> Bool { false }

        func shutdownAll() async {
            self.shutdowns += 1
        }
    }


    @Test func kernelManagerReapsDaemonsThroughTheInjectedHarnessHandle() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = CotLocalDatabase(customURL: tempDir.appending(path: "kernel-handle.sqlite3"))
        let kernel = PiKernelManager(
            customAgentDirectoryURL: tempDir.appending(path: "KernelHandle", directoryHint: .isDirectory),
            database: db
        )
        let stub = ShutdownRecordingHarnessSession()
        kernel.harnessSession = stub

        // The termination path reaps through the handle, not through `PiRPCRuntime.shared`.
        await kernel.shutdownHarnessForTermination()
        #expect(await stub.shutdownCount == 1)
    }


    // MARK: omp Wire Features (chunked transport, subagent frames, approval dialogs)

    /// Builds one `rpc_chunk` frame for `payload` exactly the way omp slices it.
    private func chunkFrame(chunkID: String, index: Int, count: Int, byteLength: Int, slice: Data) -> [String: Any] {
        [
            "type": "rpc_chunk",
            "chunkId": chunkID,
            "index": index,
            "count": count,
            "byteLength": byteLength,
            "data": slice.base64EncodedString(),
        ]
    }


    @Test func ompChunkReassemblerRebuildsOversizedFramesAndDropsMalformedSequences() throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "type": "message_update",
            "assistantMessageEvent": ["type": "text_end", "contentIndex": 0, "content": "CHUNKED"],
        ])
        let cut = payload.count / 2
        var reassembler = PiRPCChunkReassembler()

        // A well-formed sequence is buffered until its last slice, then yields the frame it carries.
        #expect(!reassembler.hasPendingSequence)
        let first = reassembler.consume(self.chunkFrame(
            chunkID: "rpc-1", index: 0, count: 2, byteLength: payload.count, slice: payload.subdata(in: 0..<cut)
        ))
        guard case .incomplete = first else { return #expect(Bool(false), "first slice must stay buffered") }
        #expect(reassembler.hasPendingSequence)
        let second = reassembler.consume(self.chunkFrame(
            chunkID: "rpc-1", index: 1, count: 2, byteLength: payload.count, slice: payload.subdata(in: cut..<payload.count)
        ))
        guard case .frame(let rebuilt) = second else { return #expect(Bool(false), "last slice must yield the frame") }
        #expect((rebuilt["assistantMessageEvent"] as? [String: Any])?["content"] as? String == "CHUNKED")
        #expect(!reassembler.hasPendingSequence)

        // Non-chunk frames pass straight through.
        guard case .notChunk = reassembler.consume(["type": "ready"]) else { return #expect(Bool(false)) }

        // The legacy `id` / `total` shape carries no sequence identity and is dropped instead of guessed at.
        guard case .invalid = reassembler.consume(["type": "rpc_chunk", "id": "chunk-1", "index": 0, "total": 1, "data": "{}"])
        else { return #expect(Bool(false), "a chunk without chunkId/count/byteLength is malformed") }

        // Out-of-order slices, a mismatched identity, and a wrong declared length never produce a frame.
        var ordered = PiRPCChunkReassembler()
        guard case .invalid = ordered.consume(self.chunkFrame(
            chunkID: "rpc-2", index: 1, count: 2, byteLength: payload.count, slice: payload.subdata(in: cut..<payload.count)
        )) else { return #expect(Bool(false), "a sequence must start at index 0") }

        var mismatched = PiRPCChunkReassembler()
        _ = mismatched.consume(self.chunkFrame(
            chunkID: "rpc-3", index: 0, count: 2, byteLength: payload.count, slice: payload.subdata(in: 0..<cut)
        ))
        guard case .invalid = mismatched.consume(self.chunkFrame(
            chunkID: "rpc-other", index: 1, count: 2, byteLength: payload.count, slice: payload.subdata(in: cut..<payload.count)
        )) else { return #expect(Bool(false), "a foreign chunkId must not continue a sequence") }

        var short = PiRPCChunkReassembler()
        _ = short.consume(self.chunkFrame(
            chunkID: "rpc-4", index: 0, count: 2, byteLength: payload.count + 8, slice: payload.subdata(in: 0..<cut)
        ))
        guard case .invalid = short.consume(self.chunkFrame(
            chunkID: "rpc-4", index: 1, count: 2, byteLength: payload.count + 8, slice: payload.subdata(in: cut..<payload.count)
        )) else { return #expect(Bool(false), "a short sequence must not be decoded") }

        // A payload that is not base64 is rejected before anything is buffered.
        var notBase64 = PiRPCChunkReassembler()
        guard case .invalid = notBase64.consume([
            "type": "rpc_chunk", "chunkId": "rpc-5", "index": 0, "count": 2, "byteLength": 16, "data": "not base64!!",
        ]) else { return #expect(Bool(false)) }
    }


    @Test func ompTransportNegotiatesChunkedProtocolOnlyWhenReadyAdvertisesIt() {
        let advertised: [String: Any] = [
            "type": "ready",
            "protocolVersion": 1,
            "supportedProtocolVersions": [1, 2],
            "maxFrameBytes": PiRPCTransport.defaultMaxFrameBytes,
            "maxReassembledFrameBytes": PiRPCTransport.defaultMaxReassembledFrameBytes,
        ]
        #expect(PiRPCTransport.negotiatedVersion(readyFrame: advertised) == 2)
        #expect(PiRPCTransport.negotiatedVersion(
            supportedProtocolVersions: [1, 2],
            maxFrameBytes: PiRPCTransport.defaultMaxFrameBytes,
            maxReassembledFrameBytes: PiRPCTransport.defaultMaxReassembledFrameBytes
        ) == 2)

        // Version 1 only, missing transport fields, or a reassembly ceiling below the frame ceiling: no negotiation.
        var v1Only = advertised
        v1Only["supportedProtocolVersions"] = [1]
        #expect(PiRPCTransport.negotiatedVersion(readyFrame: v1Only) == nil)
        var noTransport = advertised
        noTransport["maxFrameBytes"] = nil
        noTransport["maxReassembledFrameBytes"] = nil
        #expect(PiRPCTransport.negotiatedVersion(readyFrame: noTransport) == nil)
        #expect(PiRPCTransport.negotiatedVersion(readyFrame: ["type": "agent_start"]) == nil)
        #expect(PiRPCTransport.negotiatedVersion(
            supportedProtocolVersions: [],
            maxFrameBytes: nil,
            maxReassembledFrameBytes: nil
        ) == nil)

        // Only omp speaks this dialect; pi never negotiates and never subscribes to subagent frames.
        #expect(PiHarnessDialect.omp.protocolNegotiationCommand == "negotiate_protocol")
        #expect(PiHarnessDialect.pi.protocolNegotiationCommand == nil)
        #expect(PiHarnessDialect.omp.subagentSubscriptionLevel == "progress")
        #expect(PiHarnessDialect.pi.subagentSubscriptionLevel == nil)
    }


    @Test func ompSubagentFramesMapOntoExistingStreamEvents() {
        let started = PiSubagentFrame.streamEvent(frame: [
            "type": "subagent_lifecycle",
            "payload": ["id": "OkReply", "agent": "task", "status": "started", "index": 0, "agentSource": "bundled"],
        ], nowMs: 1234)
        guard case .toolStart(let id, let name, _, _, let startedAtMs) = started else {
            return #expect(Bool(false), "a started subagent must open a tool step")
        }
        #expect(id == "subagent:OkReply")
        #expect(name == "task")
        #expect(startedAtMs == 1234)

        let progress = PiSubagentFrame.streamEvent(frame: [
            "type": "subagent_progress",
            "payload": [
                "index": 0,
                "agent": "task",
                "progress": ["id": "OkReply", "status": "running", "recentOutput": ["half done"]],
            ],
        ], nowMs: 2000)
        guard case .toolUpdate(let progressID, let preview) = progress else {
            return #expect(Bool(false), "progress must update the subagent step")
        }
        #expect(progressID == "subagent:OkReply")
        #expect(preview.contains("half done"))

        let completed = PiSubagentFrame.streamEvent(frame: [
            "type": "subagent_lifecycle",
            "payload": ["id": "OkReply", "agent": "task", "status": "completed", "index": 0],
        ], nowMs: 3000)
        guard case .toolEnd(_, _, let isError, _, _) = completed else {
            return #expect(Bool(false), "a finished subagent must close its step")
        }
        #expect(!isError)

        let failed = PiSubagentFrame.streamEvent(frame: [
            "type": "subagent_lifecycle",
            "payload": ["id": "OkReply", "agent": "task", "status": "failed", "index": 0],
        ], nowMs: 3000)
        guard case .toolEnd(_, _, let failedIsError, _, _) = failed else {
            return #expect(Bool(false))
        }
        #expect(failedIsError)

        // Raw session events and payloads without an id carry nothing the host shows.
        #expect(PiSubagentFrame.streamEvent(frame: [
            "type": "subagent_event",
            "payload": ["id": "OkReply", "event": ["type": "agent_start"]],
        ], nowMs: 1) == nil)
        #expect(PiSubagentFrame.streamEvent(frame: ["type": "subagent_lifecycle", "payload": ["status": "started"]], nowMs: 1) == nil)
        #expect(PiSubagentFrame.streamEvent(frame: ["type": "agent_start"], nowMs: 1) == nil)
    }


    @Test func ompToolApprovalDialogsAreRecognisedAndNeverTreatedAsQuestions() {
        // The measured omp approval prompt: `select` titled `Allow tool: …` with Approve / Deny options.
        #expect(PiHarnessDialect.omp.isToolApprovalDialog(
            title: "Allow tool: bash\nCommand: echo probe-approval-marker",
            options: ["Approve", "Approve bash for this session", "Deny"]
        ))
        #expect(PiHarnessDialect.omp.isToolApprovalDialog(title: "  Allow tool: write ", options: []))
        // An `ask_user` question keeps its normal route.
        #expect(!PiHarnessDialect.omp.isToolApprovalDialog(title: "Q_OMP", options: ["YES_OMP", "NO_OMP"]))
        // pi runs with `--no-approve` and never raises one.
        #expect(!PiHarnessDialect.pi.isToolApprovalDialog(title: "Allow tool: bash", options: ["Approve", "Deny"]))
    }


    @Test func discoverPiBinaryKeepsItsCandidateOrderWhileOmpMirrorsIt() {
        let home = "/tmp/fake-home"
        var probed: [String] = []
        let pi = PiKernelManager.discoverHarnessBinary(
            executableName: "pi",
            miseInstallDirectoryName: "npm-earendil-works-pi-coding-agent",
            miseDirectoryFilter: "pi",
            home: home,
            pathEnvironment: "/opt/bin:/usr/bin",
            isExecutable: { path in
                probed.append(path)
                return false
            }
        )
        #expect(pi == nil)
        // The pi candidate list is byte-identical to the pre-merge implementation, in the same order.
        #expect(probed == [
            "\(home)/.pi/bin/pi",
            "\(home)/.local/bin/pi",
            "\(home)/.local/share/mise/shims/pi",
            "\(home)/.local/share/mise/installs/npm-earendil-works-pi-coding-agent/latest/bin/pi",
            "\(home)/.bun/bin/pi",
            "\(home)/.volta/bin/pi",
            "\(home)/.nix-profile/bin/pi",
            "\(home)/.npm-global/bin/pi",
            "/opt/homebrew/bin/pi",
            "/usr/local/bin/pi",
            "/opt/bin/pi",
            "/usr/bin/pi",
        ])

        // The first executable candidate wins, and an executable override wins over all of them.
        #expect(PiKernelManager.discoverHarnessBinary(
            executableName: "pi",
            miseInstallDirectoryName: "npm-earendil-works-pi-coding-agent",
            miseDirectoryFilter: "pi",
            home: home,
            pathEnvironment: nil,
            isExecutable: { $0 == "\(home)/.local/bin/pi" || $0 == "\(home)/.bun/bin/pi" }
        ) == "\(home)/.local/bin/pi")
        #expect(PiKernelManager.discoverHarnessBinary(
            executableName: "pi",
            miseInstallDirectoryName: "npm-earendil-works-pi-coding-agent",
            miseDirectoryFilter: "pi",
            customOverride: " /custom/pi ",
            home: home,
            pathEnvironment: nil,
            isExecutable: { $0 == "/custom/pi" || $0 == "\(home)/.pi/bin/pi" }
        ) == "/custom/pi")
        // A non-executable override falls through to the candidate list.
        #expect(PiKernelManager.discoverHarnessBinary(
            executableName: "pi",
            miseInstallDirectoryName: "npm-earendil-works-pi-coding-agent",
            miseDirectoryFilter: "pi",
            customOverride: "/custom/pi",
            home: home,
            pathEnvironment: nil,
            isExecutable: { $0 == "\(home)/.pi/bin/pi" }
        ) == "\(home)/.pi/bin/pi")

        // omp probes only `omp` paths, with its own mise install directory.
        var ompProbed: [String] = []
        #expect(PiKernelManager.discoverHarnessBinary(
            executableName: "omp",
            miseInstallDirectoryName: "npm-oh-my-pi-pi-coding-agent",
            miseDirectoryFilter: "omp",
            home: home,
            pathEnvironment: nil,
            isExecutable: { path in
                ompProbed.append(path)
                return false
            }
        ) == nil)
        #expect(ompProbed.first == "\(home)/.omp/bin/omp")
        #expect(ompProbed.contains("\(home)/.local/share/mise/installs/npm-oh-my-pi-pi-coding-agent/latest/bin/omp"))
        #expect(!ompProbed.contains { $0.hasSuffix("/pi") })

        // Both public entry points still resolve through the shared implementation.
        #expect(PiKernelManager.discoverPiBinary(customOverride: nil) == PiKernelManager.discoverHarnessBinary(
            executableName: "pi",
            miseInstallDirectoryName: "npm-earendil-works-pi-coding-agent",
            miseDirectoryFilter: "pi",
            customOverride: nil
        ))
        #expect(PiKernelManager.discoverOmpBinary(customOverride: nil) == PiKernelManager.discoverHarnessBinary(
            executableName: "omp",
            miseInstallDirectoryName: "npm-oh-my-pi-pi-coding-agent",
            miseDirectoryFilter: "omp",
            customOverride: nil
        ))
    }


    /// Mock `omp --mode rpc` daemon answering the wire features of this cut: it logs every command, negotiates
    /// protocol 2, raises one tool-approval dialog, forwards subagent frames, and delivers its final text and
    /// `prompt_result` only as `rpc_chunk` slices.
    private func writeMockOmpWireFeatureScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-omp-wire-rpc.py")
        let script = """
        #!/usr/bin/env python3
        import base64, json, os, sys, threading, time

        args = sys.argv[1:]
        HERE = os.path.dirname(os.path.abspath(__file__))
        session_dir = ""
        for i, a in enumerate(args):
            if a == "--session-dir" and i + 1 < len(args):
                session_dir = args[i + 1]
        TAG = os.path.basename(session_dir.rstrip("/")) or "main"
        LOG = os.path.join(HERE, "cmds-" + TAG + ".log")
        lock = threading.Lock()
        pending = {}

        def emit(obj):
            with lock:
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()

        def log_cmd(raw):
            with lock:
                with open(LOG, "a") as fh:
                    fh.write(raw + "\\n")

        def emit_chunked(obj, chunk_id):
            payload = json.dumps(obj).encode("utf-8")
            cut = len(payload) // 2
            slices = [payload[:cut], payload[cut:]]
            for index, part in enumerate(slices):
                emit({"type": "rpc_chunk", "chunkId": chunk_id, "index": index, "count": len(slices),
                      "byteLength": len(payload), "data": base64.b64encode(part).decode("ascii")})

        def handle_prompt(cmd):
            cid = cmd.get("id")
            pending["prompt_id"] = cid
            emit({"type": "response", "id": cid, "command": "prompt", "success": True})
            emit({"type": "agent_start"})
            emit({"type": "turn_start"})
            # A tool-approval prompt shares the dialog channel with questions; the host must deny it.
            emit({"type": "tool_execution_start", "toolCallId": "tc-approve-1", "toolName": "bash",
                  "args": {"command": "echo probe-approval-marker"}})
            emit({"type": "extension_ui_request", "id": "omp-approve-1", "method": "select",
                  "title": "Allow tool: bash\\nCommand: echo probe-approval-marker",
                  "options": ["Approve", "Approve bash for this session", "Deny"]})
            emit({"type": "subagent_lifecycle", "payload": {"id": "OkReply", "agent": "task", "status": "started", "index": 0}})
            emit({"type": "subagent_progress", "payload": {"index": 0, "agent": "task",
                  "progress": {"id": "OkReply", "status": "running", "recentOutput": ["half done"]}}})
            emit({"type": "subagent_lifecycle", "payload": {"id": "OkReply", "agent": "task", "status": "completed", "index": 0}})
            # A malformed chunk in the middle of the stream must not break the turn.
            emit({"type": "rpc_chunk", "id": "legacy-1", "index": 0, "total": 1, "data": "{}"})
            emit_chunked({"type": "message_update", "assistantMessageEvent": {"type": "text_end", "contentIndex": 0,
                           "content": "CHUNKED_OK"}}, "rpc-text")
            emit({"type": "agent_end", "messages": [], "isTerminal": True, "yielded": True})
            emit_chunked({"type": "prompt_result", "id": cid, "agentInvoked": True, "status": "completed",
                          "sessionSettled": True}, "rpc-settle")
            emit({"type": "session_settled"})

        def handle(cmd):
            ctype = cmd.get("type")
            if ctype == "prompt":
                threading.Thread(target=handle_prompt, args=(cmd,), daemon=True).start()
                return
            if ctype == "get_available_models":
                emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True,
                      "data": {"models": [{"id": "mock-model", "provider": "mock-provider"}]}})
                return
            if ctype == "negotiate_protocol":
                emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True,
                      "data": {"protocolVersion": cmd.get("protocolVersion")}})
                return
            if ctype == "set_subagent_subscription":
                emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True,
                      "data": {"level": cmd.get("level")}})
                return
            emit({"type": "response", "id": cmd.get("id"), "command": ctype, "success": True})

        emit({"type": "ready", "protocolVersion": 1, "supportedProtocolVersions": [1, 2],
              "maxFrameBytes": 1048576, "maxReassembledFrameBytes": 67108864})
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            log_cmd(raw)
            try:
                cmd = json.loads(raw)
            except Exception:
                continue
            handle(cmd)
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }


    /// Captures every stream event of one turn (the shared needs-you recorder keeps questions only).
    private final class WireEventRecorder: @unchecked Sendable {

        private let lock = NSLock()
        private var recorded: [PiAgentStreamEvent] = []

        func record(_ event: PiAgentStreamEvent) {
            self.lock.lock()
            self.recorded.append(event)
            self.lock.unlock()
        }

        var events: [PiAgentStreamEvent] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.recorded
        }
    }


    @Test func ompDaemonNegotiatesChunksForwardsSubagentsAndEscalatesApprovalDialogs() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpWireFeatureScript(in: tempDir)
        let agentDir = try self.makeOmpNeedsYouDirectory(in: tempDir)
        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        let recorder = WireEventRecorder()
        let result = try await runtime.runTurn(
            self.makeOmpNeedsYouRequest(mockOmp: mockOmp, agentDir: agentDir, tempDir: tempDir, userPrompt: "WIRE")
        ) { event in recorder.record(event) }

        // The final text and the settle signal both arrived as `rpc_chunk` slices and were reassembled.
        #expect(result.text == "CHUNKED_OK")

        // Subagent existence and status surface as existing tool-step events.
        let events = recorder.events
        #expect(events.contains { if case .toolStart(let id, _, _, _, _) = $0 { return id == "subagent:OkReply" } else { return false } })
        #expect(events.contains { if case .toolUpdate(let id, let preview) = $0 { return id == "subagent:OkReply" && preview.contains("half done") } else { return false } })
        #expect(events.contains { if case .toolEnd(let id, _, let isError, _, _) = $0 { return id == "subagent:OkReply" && !isError } else { return false } })

        // On the main daemon the approval became an answerable card, and nothing was denied behind the user's back.
        #expect(events.contains {
            if case .needsYou(let request) = $0 {
                return request.id == "omp-approve-1" && request.isToolApproval && request.question.contains("Allow tool: bash")
            }
            return false
        })
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(!log.contains("\"id\":\"omp-approve-1\""))

        // Answering the card sends the approval back on the same dialog channel.
        #expect(await runtime.respondToExtensionUI(requestID: "omp-approve-1", value: "Approve", confirmed: nil, cancelled: false))
        // The mock daemon logs stdin lines as it reads them, so wait for it to consume the reply.
        var answered = ""
        for _ in 0..<40 {
            answered = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
            if answered.contains("\"id\":\"omp-approve-1\"") { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(answered.contains("\"id\":\"omp-approve-1\""))
        #expect(answered.contains("\"value\":\"Approve\""))
        #expect(!answered.contains("\"cancelled\":true"))

        // The daemon was moved onto chunked transport and subscribed to subagent progress.
        #expect(log.contains("\"type\":\"negotiate_protocol\""))
        #expect(log.contains("\"protocolVersion\":2"))
        #expect(log.contains("\"type\":\"set_subagent_subscription\""))
        #expect(log.contains("\"level\":\"progress\""))
    }


    @Test func ompSlotDaemonStillDeniesApprovalDialogsWithoutBlocking() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpWireFeatureScript(in: tempDir)
        let agentDir = try self.makeOmpNeedsYouDirectory(in: tempDir)
        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        let recorder = WireEventRecorder()
        let result = try await runtime.runTurn(
            self.makeOmpNeedsYouRequest(
                mockOmp: mockOmp,
                agentDir: agentDir,
                tempDir: tempDir,
                userPrompt: "WIRE",
                sessionKey: "omp-needsyou-slot",
                concurrentSlot: 1
            )
        ) { event in recorder.record(event) }

        // Nobody is watching a slot daemon, so its approval is denied outright and the turn still settles.
        #expect(result.text == "CHUNKED_OK")
        #expect(!recorder.events.contains { if case .needsYou = $0 { return true } else { return false } })
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler-s1")
        #expect(log.contains("\"id\":\"omp-approve-1\""))
        #expect(log.contains("\"cancelled\":true"))
        #expect(!log.contains("\"value\":\"Approve\""))
    }


    @Test func ompApprovalModeOnlyReachesDaemonsThatAskForIt() {
        func argv(
            _ dialect: PiHarnessDialect,
            allowsHostDialogs: Bool = false,
            asksToolApproval: Bool = false
        ) -> [String] {
            dialect.launchArguments(
                extensionPath: "/tmp/ext.ts",
                providerID: "p",
                modelID: "m",
                sessionDirectoryPath: "/tmp/s",
                systemPromptFilePath: "/tmp/sys.md",
                allowsBuiltinTools: true,
                allowsHostDialogs: allowsHostDialogs,
                asksToolApproval: asksToolApproval,
                thinkingLevel: nil
            )
        }

        // The butler's main turn asks; a slot daemon (and every other channel) keeps today's argv.
        let asking = argv(.omp, allowsHostDialogs: true, asksToolApproval: true)
        #expect(asking.contains("--approval-mode"))
        #expect(asking[asking.firstIndex(of: "--approval-mode").map { $0 + 1 } ?? 0] == "always-ask")
        #expect(!asking.contains("--no-ui"))

        let slot = argv(.omp, allowsHostDialogs: true)
        #expect(!slot.contains("--approval-mode"))
        #expect(!slot.contains("--no-ui"))

        // An unattended daemon without host dialogs still runs headless and unapproved.
        let headless = argv(.omp)
        #expect(headless.contains("--no-ui"))
        #expect(!headless.contains("--approval-mode"))

        // pi never raises approvals, so its argv is untouched.
        #expect(!argv(.pi, allowsHostDialogs: true, asksToolApproval: true).contains("--approval-mode"))
        #expect(argv(.pi).contains("--no-approve"))
    }


    @Test func toolApprovalAnswersOnlyApproveOnAnExplicitApprove() {
        #expect(PiToolApprovalAnswer.reply(for: "Approve").cancelled == false)
        #expect(PiToolApprovalAnswer.reply(for: "Approve").value == "Approve")
        #expect(PiToolApprovalAnswer.reply(for: "  Approve bash for this session  ").value == "Approve bash for this session")
        #expect(PiToolApprovalAnswer.reply(for: "approve").cancelled == false)

        // Deny, free text, and silence all deny the tool call.
        #expect(PiToolApprovalAnswer.reply(for: "Deny").cancelled == true)
        #expect(PiToolApprovalAnswer.reply(for: "Deny").value == nil)
        #expect(PiToolApprovalAnswer.reply(for: "好").cancelled == true)
        #expect(PiToolApprovalAnswer.reply(for: "   ").cancelled == true)
        #expect(PiToolApprovalAnswer.reply(for: nil).cancelled == true)
    }
}


extension Round35AIBackendAndDashboardHeroTests {

    // MARK: - Subagent Control (list / cancel / steer / transcript)


    @Test func subagentControlBuildsOmpPayloadsAndParsesEveryResponse() throws {
        // Payloads mirror omp's own schema; an unusable request is refused before it reaches the wire.
        #expect(PiSubagentControl.snapshotPayload()["type"] as? String == "get_subagents")
        #expect(PiSubagentControl.cancelPayload(subagentID: " sub-1 ")?.mapValues { "\($0)" } == [
            "type": "cancel_subagent", "subagentId": "sub-1",
        ])
        #expect(PiSubagentControl.cancelPayload(subagentID: "   ") == nil)
        #expect(PiSubagentControl.steerPayload(subagentID: "sub-1", message: " 先看日志 ")?["message"] as? String == "先看日志")
        #expect(PiSubagentControl.steerPayload(subagentID: "sub-1", message: "  ") == nil)
        #expect(PiSubagentControl.steerPayload(subagentID: "", message: "go") == nil)
        #expect(PiSubagentControl.transcriptPayload(subagentID: "sub-1", fromByte: 12)?["fromByte"] as? Int == 12)
        #expect(PiSubagentControl.transcriptPayload(subagentID: "sub-1")?["fromByte"] == nil)
        #expect(PiSubagentControl.transcriptPayload(subagentID: "", sessionFile: "/tmp/s.jsonl")?["sessionFile"] as? String == "/tmp/s.jsonl")
        #expect(PiSubagentControl.transcriptPayload(subagentID: "  ") == nil)

        // Snapshots.
        let listResponse: [String: Any] = [
            "success": true,
            "data": ["subagents": [
                ["id": "sub-1", "agent": "task", "status": "running", "task": "整理发布说明", "sessionFile": "/tmp/a.jsonl"],
                ["id": "sub-2", "agent": "review", "status": "completed", "description": "复查"],
                ["agent": "no-id"],
            ]],
        ]
        let snapshots = try #require(PiSubagentControl.snapshots(from: listResponse))
        #expect(snapshots.map(\.id) == ["sub-1", "sub-2"])
        #expect(snapshots[0].detail == "整理发布说明")
        #expect(snapshots[0].sessionFile == "/tmp/a.jsonl")
        #expect(snapshots[1].status == "completed")
        #expect(snapshots[1].sessionFile == nil)

        // Cancel: `false` is a successful answer meaning "it was not running".
        #expect(PiSubagentControl.cancelled(from: ["success": true, "data": ["cancelled": true]]) == true)
        #expect(PiSubagentControl.cancelled(from: ["success": true, "data": ["cancelled": false]]) == false)
        #expect(PiSubagentControl.cancelled(from: ["success": false, "error": "Unknown subagent"]) == nil)

        // Rejections carry the harness's own words.
        #expect(PiSubagentControl.failureText(["success": true]) == nil)
        #expect(PiSubagentControl.failureText(["success": false, "error": "`message` is required for steer_subagent."])
            == "`message` is required for steer_subagent.")
        #expect(PiSubagentControl.failureText(["success": false]) != nil)

        // Transcript.
        let transcriptResponse: [String: Any] = [
            "success": true,
            "data": [
                "sessionFile": "/tmp/a.jsonl",
                "fromByte": 0,
                "nextByte": 128,
                "reset": false,
                "entries": [["any": true]],
                "messages": [
                    ["role": "user", "content": "整理发布说明"],
                    ["role": "assistant", "content": [["type": "text", "text": "已整理"], ["type": "tool_use", "name": "read"]]],
                    ["role": "assistant", "content": []],
                    "not a message",
                ],
            ],
        ]
        let transcript = try #require(PiSubagentControl.transcript(from: transcriptResponse))
        #expect(transcript.sessionFile == "/tmp/a.jsonl")
        #expect(transcript.nextByte == 128)
        #expect(!transcript.reset)
        #expect(transcript.messages.count == 3)
        #expect(transcript.messages[1].text == "已整理\n[tool_use: read]")
        #expect(transcript.messages[2].text.isEmpty == false)
        #expect(PiSubagentControl.transcript(from: ["success": false, "error": "x"]) == nil)

        // Frame-derived snapshots feed the marker file the tools read.
        let fromFrame = try #require(PiSubagentControl.snapshot(fromFramePayload: [
            "id": "sub-9", "agent": "task", "status": "started", "description": "跑一遍", "sessionFile": "/tmp/b.jsonl",
        ]))
        #expect(fromFrame.id == "sub-9")
        #expect(fromFrame.status == "started")
        #expect(fromFrame.detail == "跑一遍")
        #expect(PiSubagentControl.snapshot(fromFramePayload: ["agent": "task"]) == nil)

        // Rendering keeps the newest messages and says what it dropped.
        let many = PiSubagentControl.Transcript(
            sessionFile: "/tmp/a.jsonl",
            fromByte: 0,
            nextByte: 0,
            reset: false,
            messages: (0...(PiSubagentControl.maxRenderedMessages + 3)).map {
                PiSubagentControl.Message(role: "assistant", text: "message \($0)")
            }
        )
        let rendered = PiSubagentControl.render(many, subagentID: "sub-1")
        #expect(rendered.contains("sub-1"))
        #expect(rendered.contains("message \(PiSubagentControl.maxRenderedMessages + 3)"))
        #expect(!rendered.contains("message 0\n"))
        #expect(rendered.contains("\(PiSubagentControl.maxRenderedMessages)"))
    }


    @Test func subagentMarkersStayInsideTheRuntimeDirectory() {
        let promptFile = URL(filePath: "/tmp/agent/runtime/butler-system.md")
        let key = PiDaemonKey.main(.butler)
        #expect(PiSubagentMarkers.listURL(systemPromptFileURL: promptFile, key: key).path(percentEncoded: false)
            == "/tmp/agent/runtime/butler-subagents.json")
        #expect(PiSubagentMarkers.transcriptURL(systemPromptFileURL: promptFile, key: key, subagentID: "sub-1")?
            .path(percentEncoded: false) == "/tmp/agent/runtime/butler-subagent-sub-1.transcript.txt")
        #expect(PiSubagentMarkers.transcriptURL(
            systemPromptFileURL: promptFile,
            key: PiDaemonKey(channel: .butler, slot: 2),
            subagentID: "sub-1"
        )?.lastPathComponent == "butler-s2-subagent-sub-1.transcript.txt")

        // Nothing that could leave the runtime directory or collide with another file becomes a marker name.
        for unsafe in ["../escape", "a/b", "a.b", "", "   ", String(repeating: "a", count: 129)] {
            #expect(PiSubagentMarkers.slug(unsafe) == nil)
            #expect(PiSubagentMarkers.transcriptURL(systemPromptFileURL: promptFile, key: key, subagentID: unsafe) == nil)
        }
        #expect(PiSubagentMarkers.slug("Ok_reply-1") == "Ok_reply-1")

        let json = PiSubagentMarkers.listJSON([
            PiSubagentControl.Snapshot(id: "sub-1", agent: "task", status: "running", detail: "跑一遍", sessionFile: nil),
        ])
        let parsed = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let rows = (parsed?["subagents"] as? [[String: Any]]) ?? []
        #expect(rows.first?["id"] as? String == "sub-1")
        #expect(rows.first?["sessionFile"] as? String == "")
    }


    @Test func generatedExtensionExposesTheFourSubagentTools() {
        let source = PiCotToolsExtension.source
        for name in ["list_subagents", "cancel_subagent", "steer_subagent", "read_subagent_transcript"] {
            #expect(PiCotToolsExtension.toolNames.contains(name))
            #expect(source.contains("name: \"\(name)\""))
        }
        // The tools read the host's markers and queue the three host-side commands.
        #expect(source.contains("-subagents.json"))
        #expect(source.contains("-subagent-"))
        #expect(source.contains("mtimeMs >= startedAt"))
        #expect(source.contains("SUBAGENT_TRANSCRIPT_TIMEOUT_MS = 6000"))
        #expect(source.contains("enqueueEditorAction(\"cancel_subagent\""))
        #expect(source.contains("enqueueEditorAction(\"steer_subagent\""))
        #expect(source.contains("enqueueEditorAction(\"read_subagent_transcript\""))
        // An id that could escape the runtime directory is refused before any file is touched.
        #expect(source.contains("SUBAGENT_ID_PATTERN"))
        // The registered tools and the published names stay the same list.
        let registered = source.components(separatedBy: "pi.registerTool({").count - 1
        #expect(registered == PiCotToolsExtension.toolNames.count)
    }
}


extension Round35AIBackendAndDashboardHeroTests {

    /// Mock `omp --mode rpc` daemon answering the four subagent control commands with omp's own payload shapes.
    private func writeMockOmpSubagentControlScript(in dir: URL) throws -> URL {
        let scriptURL = dir.appending(path: "mock-omp-subagent-rpc.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, threading

        args = sys.argv[1:]
        HERE = os.path.dirname(os.path.abspath(__file__))
        session_dir = ""
        for i, a in enumerate(args):
            if a == "--session-dir" and i + 1 < len(args):
                session_dir = args[i + 1]
        TAG = os.path.basename(session_dir.rstrip("/")) or "main"
        LOG = os.path.join(HERE, "cmds-" + TAG + ".log")
        lock = threading.Lock()

        def emit(obj):
            with lock:
                sys.stdout.write(json.dumps(obj) + "\\n")
                sys.stdout.flush()

        def log_cmd(raw):
            with lock:
                with open(LOG, "a") as fh:
                    fh.write(raw + "\\n")

        def ok(cmd, data=None):
            payload = {"type": "response", "id": cmd.get("id"), "command": cmd.get("type"), "success": True}
            if data is not None:
                payload["data"] = data
            emit(payload)

        def fail(cmd, message):
            emit({"type": "response", "id": cmd.get("id"), "command": cmd.get("type"),
                  "success": False, "error": message})

        def handle_prompt(cmd):
            cid = cmd.get("id")
            emit({"type": "response", "id": cid, "command": "prompt", "success": True})
            emit({"type": "agent_start"})
            emit({"type": "message_update", "assistantMessageEvent": {"type": "text_end", "contentIndex": 0,
                                                                      "content": "SUBAGENT_HOST_OK"}})
            emit({"type": "agent_end", "messages": [], "isTerminal": True, "yielded": True})
            emit({"type": "prompt_result", "id": cid, "agentInvoked": True, "status": "completed",
                  "sessionSettled": True})
            emit({"type": "session_settled"})

        def handle(cmd):
            ctype = cmd.get("type")
            if ctype == "prompt":
                threading.Thread(target=handle_prompt, args=(cmd,), daemon=True).start()
                return
            if ctype == "get_available_models":
                ok(cmd, {"models": [{"id": "mock-model", "provider": "mock-provider"}]})
                return
            if ctype == "get_subagents":
                ok(cmd, {"subagents": [
                    {"id": "sub-1", "index": 0, "agent": "task", "agentSource": "builtin", "status": "running",
                     "task": "整理发布说明", "sessionFile": "/tmp/sub-1.jsonl", "lastUpdate": 1},
                ]})
                return
            if ctype == "cancel_subagent":
                sub = cmd.get("subagentId")
                if not isinstance(sub, str) or not sub:
                    fail(cmd, "`subagentId` must be a non-empty string.")
                    return
                ok(cmd, {"cancelled": sub == "sub-1"})
                return
            if ctype == "steer_subagent":
                sub = cmd.get("subagentId")
                message = cmd.get("message")
                if not isinstance(sub, str) or not sub:
                    fail(cmd, "`subagentId` must be a non-empty string.")
                    return
                if not isinstance(message, str) or not message.strip():
                    fail(cmd, "`message` is required for steer_subagent.")
                    return
                if sub != "sub-1":
                    fail(cmd, "Unknown subagent or session file unavailable: " + sub)
                    return
                ok(cmd)
                return
            if ctype == "get_subagent_messages":
                sub = cmd.get("subagentId")
                if sub != "sub-1":
                    fail(cmd, "Unknown subagent or session file unavailable: " + str(sub))
                    return
                ok(cmd, {
                    "sessionFile": "/tmp/sub-1.jsonl",
                    "fromByte": int(cmd.get("fromByte") or 0),
                    "nextByte": 256,
                    "reset": False,
                    "entries": [{"kind": "message"}],
                    "messages": [
                        {"role": "user", "content": "整理发布说明"},
                        {"role": "assistant", "content": [{"type": "text", "text": "已整理"}]},
                    ],
                })
                return
            ok(cmd)

        emit({"type": "ready", "protocolVersion": 1, "supportedProtocolVersions": [1, 2],
              "maxFrameBytes": 1048576, "maxReassembledFrameBytes": 67108864})
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            log_cmd(raw)
            try:
                cmd = json.loads(raw)
            except Exception:
                continue
            handle(cmd)
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }


    @Test func ompSubagentControlListsCancelsSteersAndReadsTranscripts() async throws {
        let tempDir = self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockOmp = try self.writeMockOmpSubagentControlScript(in: tempDir)
        let agentDir = try self.makeOmpNeedsYouDirectory(in: tempDir)
        let runtime = self.makeOmpRuntime()
        defer { Task { await runtime.shutdownAll() } }

        let result = try await runtime.runTurn(
            self.makeOmpNeedsYouRequest(mockOmp: mockOmp, agentDir: agentDir, tempDir: tempDir, userPrompt: "SUBAGENTS")
        ) { _ in }
        #expect(result.text == "SUBAGENT_HOST_OK")

        // The host's own snapshot of the daemon's subagents, published for the tools.
        let listed = await runtime.listSubagents()
        guard case .snapshots(let snapshots) = listed else {
            Issue.record("expected snapshots, got \(listed)")
            return
        }
        #expect(snapshots.map(\.id) == ["sub-1"])
        #expect(snapshots.first?.status == "running")
        #expect(snapshots.first?.detail == "整理发布说明")
        let listMarker = agentDir.appending(path: "runtime/butler-subagents.json")
        let markerText = try String(contentsOf: listMarker, encoding: .utf8)
        #expect(markerText.contains("sub-1"))
        #expect(markerText.contains("整理发布说明"))

        // Cancel: a running subagent is killed; anything else is a successful answer meaning "not running".
        #expect(await runtime.cancelSubagent(id: "sub-1") == .cancelled(true))
        #expect(await runtime.cancelSubagent(id: "nope") == .cancelled(false))
        // An empty id never reaches the wire.
        guard case .rejected = await runtime.cancelSubagent(id: "   ") else {
            Issue.record("an empty id must be rejected locally")
            return
        }

        // Steer: a message is delivered, an empty one is refused before the wire.
        #expect(await runtime.steerSubagent(id: "sub-1", message: "先看日志") == .steered)
        guard case .rejected = await runtime.steerSubagent(id: "sub-1", message: "   ") else {
            Issue.record("an empty message must be rejected locally")
            return
        }
        let unknownSteer = await runtime.steerSubagent(id: "nope", message: "go")
        guard case .rejected = unknownSteer else {
            Issue.record("expected rejection, got \(unknownSteer)")
            return
        }

        // Transcript: parsed, and published as the marker file the tool polls for.
        let read = await runtime.subagentTranscript(id: "sub-1")
        guard case .transcript(let transcript) = read else {
            Issue.record("expected a transcript, got \(read)")
            return
        }
        #expect(transcript.messages.map(\.role) == ["user", "assistant"])
        #expect(transcript.messages.last?.text == "已整理")
        #expect(transcript.nextByte == 256)
        let transcriptMarker = agentDir.appending(path: "runtime/butler-subagent-sub-1.transcript.txt")
        let transcriptText = try String(contentsOf: transcriptMarker, encoding: .utf8)
        #expect(transcriptText.contains("已整理"))
        #expect(transcriptText.contains("sub-1"))

        // The commands reached the daemon with the ids and messages the host was asked for.
        let log = self.commandLog(in: tempDir, daemonTag: "rpc-butler")
        #expect(log.contains("\"type\":\"get_subagents\""))
        #expect(log.contains("\"type\":\"cancel_subagent\""))
        #expect(log.contains("\"type\":\"steer_subagent\""))
        #expect(log.contains("\"message\":\"先看日志\""))
        #expect(log.contains("\"type\":\"get_subagent_messages\""))
    }
}
