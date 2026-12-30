//
//  WorkspaceOrganizeProgressController.swift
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

import AppKit
import Observation
import SwiftUI

/// Live progress model for "一键整合并规整全部文档".
@MainActor @Observable final class WorkspaceOrganizeProgressState {
    
    enum StepStatus: Equatable {
        case pending
        case active
        case completed
        case failed
    }
    
    struct StepItem: Identifiable, Equatable {
        let id: Int
        let title: String
        var detail: String
        var status: StepStatus
    }
    
    var endpointDescription: String
    var totalDocumentCount: Int
    var progress: Double = 0.08
    var streamedCharacters: Int = 0
    var elapsedSeconds: Int = 0
    var statusHeadline: String = "正在准备整理工作区文档…"
    var summaryMessage: String?
    var errorMessage: String?
    var isFinished: Bool = false
    var canRetry: Bool = false
    
    var steps: [StepItem] = [
        StepItem(id: 0, title: "1. 备份当前文档快照", detail: "等待开始", status: .pending),
        StepItem(id: 1, title: "2. AI 归类分析与内容提炼", detail: "等待开始", status: .pending),
        StepItem(id: 2, title: "3. 原位重命名并规整正文（保留分屏 Pane）", detail: "等待开始", status: .pending),
        StepItem(id: 3, title: "4. 生成《整理合并 Map》总览", detail: "等待开始", status: .pending),
    ]
    
    init(totalDocumentCount: Int, endpointDescription: String) {
        self.totalDocumentCount = totalDocumentCount
        self.endpointDescription = endpointDescription
    }
    
    
    func markStepActive(_ index: Int, detail: String, progress: Double, headline: String) {
        // A late streamed chunk must never revive the spinner once the run has finished.
        guard !self.isFinished else { return }
        
        for idx in self.steps.indices {
            if idx < index, self.steps[idx].status != .failed {
                self.steps[idx].status = .completed
            } else if idx == index {
                self.steps[idx].status = .active
                self.steps[idx].detail = detail
            }
        }
        self.progress = max(self.progress, min(1.0, progress))
        self.statusHeadline = headline
    }
    
    
    func markStepCompleted(_ index: Int, detail: String) {
        guard !self.isFinished, self.steps.indices.contains(index) else { return }
        self.steps[index].status = .completed
        self.steps[index].detail = detail
    }
    
    
    func markCompleted(summary: String) {
        guard !self.isFinished else { return }
        
        for idx in self.steps.indices {
            self.steps[idx].status = .completed
        }
        self.progress = 1.0
        self.statusHeadline = "全部文档已规整完毕"
        self.summaryMessage = summary
        self.isFinished = true
    }
    
    
    func markFailed(message: String) {
        guard !self.isFinished else { return }
        
        if let activeIndex = self.steps.firstIndex(where: { $0.status == .active }) {
            self.steps[activeIndex].status = .failed
            self.steps[activeIndex].detail = "执行失败"
        }
        self.statusHeadline = "整理过程中遇到错误"
        self.errorMessage = message
        self.isFinished = true
    }
}


/// Window/sheet controller displaying transparent step-by-step progress while organizing all documents.
@MainActor final class WorkspaceOrganizeProgressController: NSWindowController, NSWindowDelegate {
    
    let state: WorkspaceOrganizeProgressState
    var onCancel: (() -> Void)?
    var onRetry: (() -> Void)? {
        didSet {
            self.state.canRetry = (self.onRetry != nil)
        }
    }
    var onDismiss: (() -> Void)?
    
    private var timerTask: Task<Void, Never>?
    private var hasNotifiedDismiss = false
    
    init(totalDocumentCount: Int, endpointDescription: String) {
        let state = WorkspaceOrganizeProgressState(
            totalDocumentCount: totalDocumentCount,
            endpointDescription: endpointDescription
        )
        self.state = state
        
        let rootView = WorkspaceOrganizeProgressView(
            state: state,
            onCancelOrClose: { },
            onRetry: { },
            onOpenLog: {
                (NSApp.delegate as? AppDelegate)?.openTodayErrorLog(nil)
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        let panel = NSPanel(contentViewController: hostingController)
        panel.styleMask = [.titled, .closable]
        panel.title = "一键整合并规整全部文档"
        panel.setContentSize(NSSize(width: 500, height: 356))
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.preventsApplicationTerminationWhenModal = false
        
        super.init(window: panel)
        panel.delegate = self
        
        hostingController.rootView = WorkspaceOrganizeProgressView(
            state: state,
            onCancelOrClose: { [weak self, weak panel] in
                if let self {
                    self.handleCancelOrClose()
                } else {
                    Self.closeWindowDirectly(panel)
                }
            },
            onRetry: { [weak self, weak panel] in
                if let self {
                    self.handleRetry()
                } else {
                    Self.closeWindowDirectly(panel)
                }
            },
            onOpenLog: {
                (NSApp.delegate as? AppDelegate)?.openTodayErrorLog(nil)
            }
        )
    }
    
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    func present(on parent: NSWindow?) {
        guard let window else { return }
        self.hasNotifiedDismiss = false
        self.startElapsedTimer()
        if let parent {
            parent.beginSheet(window)
        } else {
            self.showWindow(nil)
        }
    }
    
    
    func dismissSheet() {
        self.timerTask?.cancel()
        self.timerTask = nil
        Self.closeWindowDirectly(self.window)
        self.notifyDismissIfNeeded()
    }
    
    
    override func cancelOperation(_ sender: Any?) {
        self.handleCancelOrClose()
    }
    
    
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender.sheetParent != nil {
            self.handleCancelOrClose()
            return false
        }
        if !self.state.isFinished {
            self.onCancel?()
        }
        self.timerTask?.cancel()
        self.timerTask = nil
        return true
    }
    
    
    func windowWillClose(_ notification: Notification) {
        self.timerTask?.cancel()
        self.timerTask = nil
        self.notifyDismissIfNeeded()
    }
    
    
    private static func closeWindowDirectly(_ window: NSWindow?) {
        guard let window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
        }
    }
    
    
    private func notifyDismissIfNeeded() {
        guard !self.hasNotifiedDismiss else { return }
        self.hasNotifiedDismiss = true
        let callback = self.onDismiss
        self.onDismiss = nil
        callback?()
    }
    
    
    private func startElapsedTimer() {
        self.timerTask?.cancel()
        self.timerTask = Task { @MainActor [weak self] in
            let start = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !self.state.isFinished else { break }
                self.state.elapsedSeconds = max(1, Int(Date().timeIntervalSince(start)))
            }
        }
    }
    
    
    private func handleCancelOrClose() {
        if !self.state.isFinished {
            self.onCancel?()
        }
        self.dismissSheet()
    }
    
    
    private func handleRetry() {
        let retry = self.onRetry
        self.dismissSheet()
        retry?()
    }
}


private struct WorkspaceOrganizeProgressView: View {
    
    var state: WorkspaceOrganizeProgressState
    var onCancelOrClose: () -> Void
    var onRetry: () -> Void
    var onOpenLog: () -> Void
    
    @Environment(\.colorScheme) private var colorScheme
    
    var body: some View {
        let tokens = BeautifulUITokens.resolve(isDark: self.colorScheme == .dark)
        
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if self.state.isFinished {
                    DissolveThinkingOrbView(
                        state: self.state.errorMessage != nil ? .error : .done,
                        size: 30,
                        dots: 96,
                        interactive: false,
                        color: self.state.errorMessage != nil ? tokens.red : tokens.green
                    )
                } else {
                    ThinkingOrbsParticleView(
                        mode: .working,
                        size: 30,
                        color: tokens.accent
                    )
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.state.statusHeadline)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tokens.ink)
                    Text("共 \(self.state.totalDocumentCount) 份非空文档 · \(self.state.endpointDescription)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(tokens.ink2)
                        .lineLimit(1)
                }
                
                Spacer()
            }
            
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: self.state.progress)
                    .progressViewStyle(.linear)
                    .tint(self.state.errorMessage != nil ? tokens.orange : (self.state.isFinished ? tokens.green : tokens.accent))
                
                HStack {
                    if !self.state.isFinished {
                        BeautifulUIPixelLoader(
                            label: "\(Int((self.state.progress * 100).rounded()))%",
                            variant: .drive,
                            showTimer: false
                        )
                    } else {
                        Text("\(Int((self.state.progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(tokens.ink2)
                    }
                    
                    if self.state.streamedCharacters > 0 {
                        Text("· 已接收模型方案 \(self.state.streamedCharacters) 字")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(tokens.ink2)
                    }
                    
                    Spacer()
                    
                    Text("已用时 \(self.state.elapsedSeconds)s")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(tokens.ink3)
                }
            }
            
            VStack(alignment: .leading, spacing: 8) {
                ForEach(self.state.steps) { step in
                    HStack(alignment: .center, spacing: 10) {
                        self.stepDot(for: step.status, tokens: tokens)
                            .frame(width: 12, height: 12)
                        
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.title)
                                .font(.callout.weight(step.status == .active ? .semibold : .regular))
                                .foregroundStyle(step.status == .pending ? tokens.ink3 : tokens.ink)
                            Text(step.detail)
                                .font(.caption)
                                .foregroundStyle(tokens.ink2)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }
            }
            .padding(12)
            .background(tokens.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tokens.line, lineWidth: 0.75))
            
            if let summary = self.state.summaryMessage {
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(tokens.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let errorMessage = self.state.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(tokens.red)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            HStack(spacing: 8) {
                if self.state.errorMessage != nil {
                    Button("查看今日错误日志") {
                        self.onOpenLog()
                    }
                    
                    Spacer()
                    
                    if self.state.canRetry {
                        Button("重试") {
                            self.onRetry()
                        }
                    }
                    
                    Button("关闭") {
                        self.onCancelOrClose()
                    }
                    .keyboardShortcut(.cancelAction)
                } else {
                    Spacer()
                    
                    Button(self.state.isFinished ? "完成" : "取消") {
                        self.onCancelOrClose()
                    }
                    .keyboardShortcut(self.state.isFinished ? .defaultAction : .cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(tokens.page)
    }
    
    
    @ViewBuilder
    private func stepDot(for status: WorkspaceOrganizeProgressState.StepStatus, tokens: BeautifulUITokens) -> some View {
        switch status {
            case .pending:
                Circle()
                    .strokeBorder(tokens.lineStrong, lineWidth: 1.2)
                    .frame(width: 8, height: 8)
            case .active:
                Circle()
                    .fill(tokens.accent)
                    .frame(width: 8, height: 8)
            case .completed:
                Circle()
                    .fill(tokens.green)
                    .frame(width: 8, height: 8)
            case .failed:
                Circle()
                    .fill(tokens.orange)
                    .frame(width: 8, height: 8)
        }
    }
}
