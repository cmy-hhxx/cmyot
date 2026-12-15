//
//  AIService.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2026-11-05.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 1024jp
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
import Observation

/// The entry point the rest of the app uses to talk to AI.
///
/// The module is layered bottom-up, and each layer only knows the one below it:
///
/// - `Core` holds the value types that never touch the network: the wire protocol
///   (``AIEndpoint``), the service presets (``AIProvider``), the stored configuration
///   (``AIConfiguration``), the conversation model (``AIMessage``) and ``AIError``.
/// - `Wire` speaks HTTP: ``AIClient`` turns messages into one chat request, ``AIModelCatalog``
///   reads the model list a service offers, and ``AIKeychain`` keeps the secret.
/// - `Features` decides what to ask: an ``AIAction`` case owns its prompts, and this service
///   is the one facade the rest of the app calls.
/// - `UI` shows an answer: ``AIResultPanelController`` is a single presentation of a result.
///
/// A new feature therefore adds an ``AIAction`` case (or a feature type in `Features`) and
/// calls this service. It never edits the protocol code, and it shares the one configuration
/// the user set up in Settings › AI.
@MainActor @Observable final class AIService {
    
    // MARK: Public Properties
    
    /// The shared service.
    static let shared = AIService()
    
    /// Whether one or more requests are currently running.
    private(set) var isRunning = false
    @ObservationIgnored private var activeRequestCount = 0
    
    /// Whether any stored gateway configuration is complete enough to make a request.
    var isConfigured: Bool {
        if AIConfiguration.current.isUsable {
            return true
        }
        return AIEndpointStore.profiles.contains { profile in
            profile.configuration(apiKey: AIEndpointStore.apiKey(for: profile)).isUsable
        }
    }
    
    
    /// Whether the resolved gateway & model for `botID` is usable.
    func isConfigured(for botID: AIBotID) -> Bool {
        AIBotStore.shared.resolvedConfiguration(for: botID).isUsable
    }
    
    
    private func beginRequest() {
        self.activeRequestCount += 1
        if !self.isRunning {
            self.isRunning = true
        }
    }
    
    
    private func endRequest() {
        self.activeRequestCount = max(0, self.activeRequestCount - 1)
        if self.activeRequestCount == 0, self.isRunning {
            self.isRunning = false
        }
    }
    
    
    // MARK: Public Methods
    
    /// Runs one action on the given text, streaming partial updates when `onPartial` is provided.
    ///
    /// - Parameters:
    ///   - action: What to do.
    ///   - text: The text to work on.
    ///   - context: Extra context, when the feature has some.
    ///   - images: Pictures to add, for the features that look at the screen or at a file.
    ///   - tableMetrics: Optional editor Tab-stop metrics used when formatting structured plain-text tables.
    ///   - onPartial: Optional callback receiving progressive text on the MainActor.
    /// - Returns: The answer text.
    /// - Throws: ``AIError`` when the request fails.
    func run(
        _ action: AIAction,
        on text: String,
        context: String? = nil,
        images: [AIImage] = [],
        tableMetrics: AIDocumentTextCleaner.TableLayoutMetrics = .defaultMonospace,
        onPartial: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> String {
        
        try Task.checkCancellation()
        let db = CotLocalDatabase.shared
        let botID = AIBotID(action: action)
        let botStore = AIBotStore.shared
        let botConfig = botStore.config(for: botID)
        guard botConfig.isEnabled else {
            throw AIError.http(
                status: 403,
                message: "\(botID.displayName)（\(botID.handle)）已在设置中停用，请在「设置 → Bots」重新开启。"
            )
        }
        
        let customBotPersona = botConfig.customPersona.trimmingCharacters(in: .whitespacesAndNewlines)
        let isQuick = action.isQuickAction
        let legacyPersona: String = if isQuick {
            customBotPersona
        } else {
            customBotPersona.isEmpty
                ? db.aiPersona.trimmingCharacters(in: .whitespacesAndNewlines)
                : customBotPersona
        }
        // The bot's own `SOUL.md` is the persona; the DB persona only stands in when it has no folder yet.
        let persona = CotMemoryStore.shared.soul(botID) ?? legacyPersona
        let stagePrompt = db.customStagePrompt(forKey: action.databaseConfigKey) ?? action.defaultSystemPrompt
        let kycContext = isQuick ? "" : CotMemoryStore.shared.compiledKYCContext(botID: botID)
        let fullSystemPrompt = [persona, kycContext, stagePrompt]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        
        var effectiveContext = context
        if action == .weeklyReport {
            var contextBlocks: [String] = []
            if let context, !context.isEmpty {
                contextBlocks.append(context)
            }
            
            let author = db.weeklyReportAuthor
            let periodHint = Self.currentWeekPeriodLabel()
            contextBlocks.append("周报署名与周期：# \(author)-周报-\(periodHint)")
            
            let references = db.styleReferenceWeeklyReports(limit: 2)
            if !references.isEmpty {
                let refText = references.map { ref in
                    "--- 历史周报参考（\(ref.title)） ---\n\(String(ref.content.prefix(1500)))"
                }.joined(separator: "\n\n")
                contextBlocks.append("""
                以下是用户真实的历史周报范例，请严格参考它的标题格式、分段方式（本周主要干了以下几件事 + ## 模块 + 进展：/ 卡点：）以及直白说人话的口吻（禁止直接照搬历史内容）：
                \(refText)
                """)
            }
            
            let savedFragments = db.string(forKey: CotLocalDatabase.ConfigKey.weeklyReportFragments)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !savedFragments.isEmpty {
                contextBlocks.append("已积累的周报片段（请一并整合进周报）：\n\(savedFragments)")
            }
            
            effectiveContext = contextBlocks.joined(separator: "\n\n")
        }
        
        let userPrompt = action.prompt(for: text, context: effectiveContext)
        let messages: [AIMessage] = [
            .system(fullSystemPrompt),
            .user(userPrompt, images: images),
        ]
        
        var resolvedConfig = botStore.resolvedConfiguration(for: botID)
        let disablesThinking: Bool
        if isQuick {
            // Fast Lane for quick editor actions: disable extended thinking (or use lowest effort on pure reasoning models)
            resolvedConfig.reasoningEffort = "low"
            disablesThinking = !AINextTokenPredictor.isPureReasoningModel(resolvedConfig.model)
        } else {
            disablesThinking = false
        }
        let maxOutputTokens = action.fastLaneMaxOutputTokens(forInputLength: text.count)
        let timeoutInterval: TimeInterval = isQuick ? 45 : 120
        
        let rawResult = try await self.executeBot(
            botID,
            systemPrompt: fullSystemPrompt,
            userPrompt: userPrompt,
            messages: messages,
            hasImages: !images.isEmpty,
            configuration: resolvedConfig,
            disablesThinking: disablesThinking,
            maxOutputTokens: maxOutputTokens,
            timeoutInterval: timeoutInterval,
            analyticsFeature: action.analyticsKey,
            onPartial: onPartial
        )
        let result: String = if action.outputsStructuredPlainText {
            AIDocumentTextCleaner.cleanStructuredPlainText(rawResult, tableMetrics: tableMetrics)
        } else if action.outputsPlainDocumentText {
            AIDocumentTextCleaner.clean(rawResult)
        } else {
            rawResult
        }
        
        if action == .weeklyReportItem {
            db.appendWeeklyReportFragment(result)
        }
        
        return result
    }
    
    
    /// Runs an inline test turn for any bot using its current persona, prompt, and model override via `PiKernelManager` (with direct HTTP fallback).
    func testBot(_ botID: AIBotID, sampleInput: String) async throws -> String {
        
        try Task.checkCancellation()
        let trimmedInput = sampleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveInput = trimmedInput.isEmpty ? botID.defaultSampleInput : trimmedInput
        
        if let action = botID.linkedAction {
            return try await self.run(action, on: effectiveInput)
        }
        
        let botStore = AIBotStore.shared
        let botConfig = botStore.config(for: botID)
        let customBotPersona = botConfig.customPersona.trimmingCharacters(in: .whitespacesAndNewlines)
        let legacyPersona = customBotPersona.isEmpty
            ? CotLocalDatabase.shared.aiPersona.trimmingCharacters(in: .whitespacesAndNewlines)
            : customBotPersona
        let persona = CotMemoryStore.shared.soul(botID) ?? legacyPersona
        let stagePrompt = botStore.systemPrompt(for: botID)
        let memoryContext = CotMemoryStore.shared.compiledKYCContext(botID: botID)
        let fullSystem = [persona, memoryContext, stagePrompt]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        let resolvedConfig = botStore.resolvedConfiguration(for: botID)
        
        return try await self.executeBot(
            botID,
            systemPrompt: fullSystem,
            userPrompt: effectiveInput,
            messages: [.system(fullSystem), .user(effectiveInput)],
            hasImages: false,
            configuration: resolvedConfig,
            analyticsFeature: botID.analyticsFeatureKey,
            onPartial: nil
        )
    }
    
    
    /// Routes a Bot request through `PiKernelManager` when enabled and ready, falling back cleanly to `AIClient` direct HTTP.
    private func executeBot(
        _ botID: AIBotID,
        systemPrompt: String,
        userPrompt: String,
        messages: [AIMessage],
        hasImages: Bool,
        configuration: AIConfiguration,
        disablesThinking: Bool = false,
        maxOutputTokens: Int? = nil,
        timeoutInterval: TimeInterval = 120,
        analyticsFeature: String,
        onPartial: (@MainActor @Sendable (String) -> Void)?
    ) async throws -> String {
        
        guard configuration.isUsable else { throw AIError.notConfigured }
        
        let piKernel = PiKernelManager.shared
        if piKernel.shouldRouteThroughKernel(for: botID, hasImages: hasImages),
           let endpointProfile = AIBotStore.shared.resolvedEndpointProfile(for: botID)
        {
            self.beginRequest()
            let clock = ContinuousClock()
            let start = clock.now
            let workingDir = (NSDocumentController.shared.currentDocument as? NSDocument)?
                .fileURL?
                .deletingLastPathComponent()
            do {
                let output = try await piKernel.runBot(
                    botID,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    endpointProfile: endpointProfile,
                    configuration: configuration,
                    workingDirectory: workingDir,
                    onPartial: onPartial
                )
                self.endRequest()
                let elapsed = start.duration(to: clock.now)
                let latencyMs = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
                let effective = configuration.wireConfiguration
                AnalyticsManager.shared.recordAIUsage(
                    feature: analyticsFeature,
                    model: effective.model,
                    provider: "Pi · \(effective.endpoint.label)",
                    inputTokens: AINextTokenPredictor.estimateTokens(in: systemPrompt + "\n" + userPrompt),
                    outputTokens: AINextTokenPredictor.estimateTokens(in: output),
                    latencyMs: latencyMs,
                    success: true
                )
                return output
            } catch {
                self.endRequest()
                if error is CancellationError {
                    throw error
                }
                // Fall back to direct wire client if Pi CLI fails locally
            }
        }
        
        try Task.checkCancellation()
        return try await self.send(
            messages,
            configuration: configuration,
            disablesThinking: disablesThinking,
            maxOutputTokens: maxOutputTokens,
            timeoutInterval: timeoutInterval,
            analyticsFeature: analyticsFeature,
            onPartial: onPartial
        )
    }
    
    
    /// Computes the current Monday–Friday date range formatted as `YYYYMMDD-MMDD` (matching historical reports).
    static func currentWeekPeriodLabel(referenceDate: Date = .now) -> String {
        
        let calendar = Calendar(identifier: .gregorian)
        let weekday = calendar.component(.weekday, from: referenceDate)  // 1 = Sun, 2 = Mon
        let daysFromMonday = (weekday == 1) ? 6 : (weekday - 2)
        let monday = calendar.date(byAdding: .day, value: -daysFromMonday, to: referenceDate) ?? referenceDate
        let friday = calendar.date(byAdding: .day, value: 4, to: monday) ?? referenceDate
        
        let startFormatter = DateFormatter()
        startFormatter.dateFormat = "yyyyMMdd"
        let endFormatter = DateFormatter()
        endFormatter.dateFormat = "MMdd"
        return "\(startFormatter.string(from: monday))-\(endFormatter.string(from: friday))"
    }
    
    
    /// Runs a multi-turn chat conversation with streaming partial updates (used by NEWS AI chat & fast background classifiers).
    func chat(
        _ messages: [AIMessage],
        configuration: AIConfiguration? = nil,
        disablesThinking: Bool = false,
        maxOutputTokens: Int? = nil,
        timeoutInterval: TimeInterval = 120,
        analyticsFeature: String = "newsChat",
        onPartial: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> String {
        
        var resolvedConfig = configuration ?? AIBotStore.shared.resolvedConfiguration(for: .summarize, baseConfig: .current)
        if disablesThinking {
            resolvedConfig.reasoningEffort = "low"
        }
        return try await self.send(
            messages,
            configuration: resolvedConfig,
            disablesThinking: disablesThinking,
            maxOutputTokens: maxOutputTokens,
            timeoutInterval: timeoutInterval,
            analyticsFeature: analyticsFeature,
            onPartial: onPartial
        )
    }
    
    
    /// Checks that the configuration actually reaches the service.
    ///
    /// - Returns: The short reply from the model.
    /// - Throws: ``AIError`` when the request fails.
    func testConnection() async throws -> String {
        
        try await self.testConnection(configuration: .current)
    }
    
    
    /// Checks one configuration, without it having to be the one in use.
    ///
    /// The settings pane tests the values on screen before saving them, so a new endpoint can
    /// prove itself while the endpoint actually in use keeps working.
    ///
    /// - Parameter configuration: The configuration to try.
    /// - Returns: The short reply from the model.
    /// - Throws: ``AIError`` when the request fails.
    func testConnection(configuration: AIConfiguration) async throws -> String {
        
        var fastConfig = configuration
        fastConfig.reasoningEffort = "low"
        return try await self.send(
            [
                .system("You are a connectivity test. Whatever you receive, reply with exactly one word: OK."),
                .user("Ping"),
            ],
            configuration: fastConfig,
            disablesThinking: true,
            maxOutputTokens: 32,
            timeoutInterval: 15
        )
    }
    
    
    /// Fetches the models the configured service offers.
    ///
    /// This reads the same stored configuration as ``run(_:on:context:images:)``, so the
    /// settings pane only has to save its fields before asking.
    ///
    /// - Returns: The models, in the order the service returned them.
    /// - Throws: ``AIError`` when the list cannot be fetched or is empty.
    func fetchModels() async throws -> [AIModel] {
        
        try await self.fetchModels(configuration: .current)
    }
    
    
    /// Fetches the models one configuration offers, without it having to be the one in use.
    ///
    /// - Parameter configuration: The configuration to ask.
    /// - Returns: The models, in the order the service returned them.
    /// - Throws: ``AIError`` when the list cannot be fetched or is empty.
    func fetchModels(configuration: AIConfiguration) async throws -> [AIModel] {
        
        try await AIModelCatalog.fetch(configuration: configuration)
    }
    
    
    // MARK: Private Methods
    
    /// Sends messages, keeping the running flag in sync.
    ///
    /// - Parameters:
    ///   - messages: The conversation to send.
    ///   - configuration: The service to talk to; the one in use when `nil`.
    ///   - onPartial: Optional progressive streaming callback.
    /// - Returns: The answer text.
    /// - Throws: ``AIError`` when the request fails.
    private func send(
        _ messages: [AIMessage],
        configuration: AIConfiguration? = nil,
        disablesThinking: Bool = false,
        maxOutputTokens: Int? = nil,
        timeoutInterval: TimeInterval = 120,
        analyticsFeature: String? = nil,
        onPartial: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> String {
        
        let configuration = configuration ?? .current
        guard configuration.isUsable else { throw AIError.notConfigured }
        
        self.beginRequest()
        defer { self.endRequest() }
        
        // Deliver every chunk before the request returns. A detached task here used to let a
        // late chunk land after the final result, which flipped finished UI back to "running".
        // Coalesce rapid SSE updates (>= 24ms) to balance snappy streaming and minimal MainActor hops.
        final class PartialThrottleState: @unchecked Sendable {
            private let lock = NSLock()
            private var lastEmitTime: CFAbsoluteTime = 0
            private var latestPending: String?
            
            func submit(_ text: String) -> String? {
                self.lock.lock()
                defer { self.lock.unlock() }
                let now = CFAbsoluteTimeGetCurrent()
                if now - self.lastEmitTime >= 0.024 {
                    self.lastEmitTime = now
                    self.latestPending = nil
                    return text
                }
                self.latestPending = text
                return nil
            }
            
            func drainPending() -> String? {
                self.lock.lock()
                defer { self.lock.unlock() }
                let pending = self.latestPending
                self.latestPending = nil
                return pending
            }
        }
        
        let throttleState = onPartial != nil ? PartialThrottleState() : nil
        let nonisolatedPartial: (@Sendable (String) async -> Void)? = onPartial.map { callback in
            { @Sendable partial in
                guard let emit = throttleState?.submit(partial) else { return }
                await MainActor.run {
                    callback(emit)
                }
            }
        }
        
        let clock = ContinuousClock()
        let start = clock.now
        let effective = configuration.wireConfiguration
        do {
            let client = AIClient(
                configuration: configuration,
                maxOutputTokens: maxOutputTokens,
                timeoutInterval: timeoutInterval,
                disablesThinking: disablesThinking
            )
            let response = try await client.sendWithUsage(
                messages,
                onPartial: nonisolatedPartial
            )
            if let pending = throttleState?.drainPending(), let onPartial {
                onPartial(pending)
            }
            if let analyticsFeature {
                let elapsed = start.duration(to: clock.now)
                let latencyMs = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
                let inputTokens = response.inputTokens ?? AINextTokenPredictor.estimateTokens(in: messages.map(\.text).joined(separator: "\n"))
                let outputTokens = response.outputTokens ?? AINextTokenPredictor.estimateTokens(in: response.text)
                AnalyticsManager.shared.recordAIUsage(
                    feature: analyticsFeature,
                    model: effective.model,
                    provider: effective.endpoint.label,
                    inputTokens: inputTokens,
                    outputTokens: outputTokens,
                    latencyMs: latencyMs,
                    success: true
                )
            }
            return response.text
        } catch {
            if !(error is CancellationError) {
                CotLogger.shared.error(
                    category: .ai,
                    "AI request failed",
                    error: error,
                    context: [
                        "endpoint": effective.endpoint.rawValue,
                        "url": effective.requestURL?.absoluteString ?? effective.resolvedBaseURL,
                        "model": effective.model,
                    ]
                )
                if let analyticsFeature {
                    let elapsed = start.duration(to: clock.now)
                    let latencyMs = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
                    AnalyticsManager.shared.recordAIUsage(
                        feature: analyticsFeature,
                        model: effective.model,
                        provider: effective.endpoint.label,
                        inputTokens: 0,
                        outputTokens: 0,
                        latencyMs: latencyMs,
                        success: false
                    )
                }
            }
            throw error
        }
    }
}
