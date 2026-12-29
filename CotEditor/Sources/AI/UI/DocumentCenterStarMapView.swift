//
//  DocumentCenterStarMapView.swift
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
import Combine
import SwiftUI

/// Local-First Information Triage Workbench (`文档中心`):
/// - Covering-Index list loading + FTS5 Inverted-Index search.
/// - AppKit `NSTableView` List Virtualization (`0ms` single-click preview, zero gesture disambiguation lag).
/// - Orthogonal Faceted Classification (Status × Origin × Topic Cluster) with high Information Scent rows.
/// - `<16ms` Mixed-Initiative Triage Sheet with Transclusion hubs, live Before/After Diff, and persistent SQLite Revision Undo.
struct DocumentCenterView: View {
    
    @Bindable var state: DocumentCenterState
    var onOpenDocument: ((Document?, StoredDocumentRecord?) -> Void)?
    var onOpenAllDocuments: (([DocumentCenterState.ManagedDocumentItem]) -> Void)?
    var onDeleteDocument: ((DocumentCenterState.ManagedDocumentItem) -> Void)?
    var onCreateNewDocument: (() -> Void)?
    var onDismiss: (() -> Void)?
    
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.registerWorkspaceCenterEscPop) private var registerEscPop
    @State private var db = CotLocalDatabase.shared
    @State private var searchDraft = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool
    
    @State private var isRenaming = false
    @State private var renameDraft = ""
    @FocusState private var isRenameFieldFocused: Bool
    
    @State private var isShowingTriageSheet = false
    @State private var isShowingRevisionHistory = false
    @State private var triagePolishTask: Task<Void, Never>?
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var keyMonitor: Any?
    
    
    var body: some View {
        let isDark = (self.colorScheme == .dark)
        let tokens = DashPalette.editorialTokens(isDark: isDark)
        let activeItem = self.state.resolvedSelectedItem()
        let provenanceSources = activeItem.map { self.state.provenanceSources(for: $0) } ?? []
        let highlightTerms = StarMapSearchEngine.parseTerms(self.state.searchText)
        
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                self.topBar(tokens: tokens)
                Rectangle().fill(tokens.hairline).frame(height: 1)
                
                if let undoBatch = self.state.latestUndoBatch, self.state.isUndoBannerVisible {
                    self.undoBannerBar(batch: undoBatch, tokens: tokens)
                    Rectangle().fill(tokens.hairline).frame(height: 1)
                }
                
                HStack(spacing: 0) {
                    DocumentCenterListPane(
                        state: self.state,
                        tokens: tokens,
                        isDark: isDark,
                        onSelectID: { id in
                            self.isRenaming = false
                            self.state.selectDocument(id: id)
                        },
                        onOpenID: { id in
                            if let item = self.state.item(forID: id) {
                                self.open(item: item)
                            }
                        },
                        onTogglePinID: { id in
                            if let item = self.state.item(forID: id) {
                                self.togglePin(item)
                            }
                        },
                        onAssignTopicID: { id, topic in
                            if let item = self.state.item(forID: id) {
                                self.assignTopic(item, topic: topic)
                            }
                        },
                        onArchiveOrRestoreID: { id in
                            if let item = self.state.item(forID: id) {
                                if item.isArchived {
                                    self.restoreArchived(item)
                                } else {
                                    self.archive(item)
                                }
                            }
                        },
                        onRenameID: { id in
                            if let item = self.state.item(forID: id) {
                                self.beginRename(item)
                            }
                        },
                        onTrashID: { id in
                            if let item = self.state.item(forID: id) {
                                self.trash(item)
                            }
                        },
                        onRestoreTrashID: { id in
                            if let item = self.state.item(forID: id) {
                                self.restoreTrash(item)
                            }
                        },
                        onPermanentlyDeleteID: { id in
                            if let item = self.state.item(forID: id) {
                                self.permanentlyDelete(item)
                            }
                        },
                        onEmptyTrash: { self.confirmEmptyTrash() }
                    )
                    .frame(width: 376)
                    
                    Rectangle().fill(tokens.hairline).frame(width: 1)
                    
                    DocumentCenterDetailPane(
                        item: activeItem,
                        resolvedBody: self.state.activeResolvedBody,
                        revisions: self.state.activeRevisions,
                        provenanceSources: provenanceSources,
                        highlightTerms: highlightTerms,
                        tokens: tokens,
                        isRenaming: self.$isRenaming,
                        renameDraft: self.$renameDraft,
                        isRenameFieldFocused: self.$isRenameFieldFocused,
                        onCommitRename: { self.commitRename(for: $0) },
                        onOpen: { self.open(item: $0) },
                        onTogglePin: { self.togglePin($0) },
                        onArchive: { self.archive($0) },
                        onRestoreArchived: { self.restoreArchived($0) },
                        onTrash: { self.trash($0) },
                        onRestoreTrash: { self.restoreTrash($0) },
                        onPermanentlyDelete: { self.permanentlyDelete($0) },
                        onCopyContent: { self.copyContent($0, resolvedText: $1) },
                        onCopyFilePath: { self.copyFilePath($0) },
                        onNavigateToDocumentID: { self.navigateToDocument(rawID: $0) },
                        onInspectRevisions: { self.isShowingRevisionHistory = true }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(tokens.canvasTop)
            
            if let toastMessage = self.toastMessage {
                self.toastPill(message: toastMessage, tokens: tokens)
                    .zIndex(20)
            }
        }
        .sheet(isPresented: self.$isShowingTriageSheet) {
            if let planBinding = Binding(self.$state.pendingTriagePlan) {
                DocumentTriageSheet(
                    plan: planBinding,
                    tokens: tokens,
                    onCancel: {
                        self.triagePolishTask?.cancel()
                        self.isShowingTriageSheet = false
                        self.state.pendingTriagePlan = nil
                    },
                    onApply: { self.applyPendingTriagePlan() }
                )
            }
        }
        .sheet(isPresented: self.$isShowingRevisionHistory) {
            if let activeItem {
                DocumentRevisionHistorySheet(
                    currentTitle: activeItem.effectiveTitle,
                    currentContent: self.state.activeResolvedBody?.content ?? "",
                    revisions: self.state.activeRevisions,
                    tokens: tokens,
                    onRestore: { self.restoreRevisionSnapshot($0) },
                    onClose: { self.isShowingRevisionHistory = false }
                )
            }
        }
        .onAppear {
            self.state.refresh()
            self.searchDraft = self.state.searchText
            self.installKeyboardMonitor()
            self.registerEscPop? { self.handleEscapePop() }
            if self.state.autoTriggerCompactionToken > 0 {
                self.state.autoTriggerCompactionToken = 0
                self.openInstantTriageWorkbench()
            }
        }
        .onDisappear {
            self.removeKeyboardMonitor()
            self.searchDebounceTask?.cancel()
            self.triagePolishTask?.cancel()
            self.registerEscPop?(nil)
        }
        .onChange(of: self.db.documentsRevision) { _, _ in
            self.state.refresh()
        }
        .onChange(of: self.state.autoTriggerCompactionToken) { _, newValue in
            guard newValue > 0 else { return }
            self.state.autoTriggerCompactionToken = 0
            self.openInstantTriageWorkbench()
        }
        .onChange(of: self.searchDraft) { _, newValue in
            self.scheduleSearchUpdate(newValue)
        }
        .onChange(of: self.state.searchText) { _, newValue in
            if self.searchDraft != newValue { self.searchDraft = newValue }
        }
    }
    
    
    // MARK: Minimal Top Bar
    
    private func topBar(tokens: StudioColorTokens) -> some View {
        HStack(spacing: 10) {
            if let onDismiss = self.onDismiss {
                Button(action: onDismiss) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(tokens.primaryInk.opacity(0.84))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(tokens.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            
            Text("文档")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tokens.primaryInk)
            
            Text("\(self.state.displayedItems.count)")
                .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(tokens.primaryInk.opacity(0.46))
            
            Spacer(minLength: 8)
            
            StarMapSearchField(
                placeholder: "搜索",
                text: self.$searchDraft,
                hitCount: self.state.searchHits.count,
                showCount: !self.searchDraft.isEmpty,
                isFocused: self.$isSearchFocused,
                tokens: tokens,
                onSubmit: {
                    self.searchDebounceTask?.cancel()
                    let query = self.searchDraft
                    self.unfocusSearchField()
                    self.searchDebounceTask = Task {
                        _ = await self.state.applySearch(query)
                    }
                },
                onClear: {
                    self.searchDebounceTask?.cancel()
                    self.searchDraft = ""
                    self.state.searchText = ""
                }
            )
            
            self.triageButton(tokens: tokens)
            
            if let onCreateNewDocument = self.onCreateNewDocument {
                Button(action: onCreateNewDocument) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("新建")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(tokens.onAccentInk)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(tokens.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(tokens.canvasTop)
    }
    
    
    private func triageButton(tokens: StudioColorTokens) -> some View {
        let candidateCount = self.state.pendingTriageCandidateCount
        return Button {
            self.openInstantTriageWorkbench()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                Text(candidateCount > 0 ? "整理 · \(candidateCount)" : "整理")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(candidateCount > 0 ? tokens.accentText : tokens.primaryInk.opacity(0.70))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                candidateCount > 0 ? tokens.positivePillBg : tokens.inset,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(candidateCount > 0 ? tokens.hairlineStrong : tokens.hairline, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
    
    
    private func undoBannerBar(batch: DocumentRevisionBatchSummary, tokens: StudioColorTokens) -> some View {
        HStack(spacing: 10) {
            Circle().fill(tokens.accent).frame(width: 6, height: 6)
            Text(batch.label.isEmpty ? "已完成整理（\(batch.entryCount) 项变更）" : batch.label)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(tokens.primaryInk.opacity(0.84))
            Spacer()
            Button("撤销该批次") {
                self.undoLatestRevisionBatch()
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tokens.accentText)
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            Button {
                self.state.isUndoBannerVisible = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tokens.primaryInk.opacity(0.45))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(tokens.canvasBottom)
    }
    
    
    private func toastPill(message: String, tokens: StudioColorTokens) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tokens.accent).frame(width: 6, height: 6)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tokens.primaryInk)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(tokens.card, in: Capsule())
        .overlay(Capsule().strokeBorder(tokens.hairlineStrong, lineWidth: 0.8))
        .padding(.bottom, 16)
        .allowsHitTesting(false)
        .transition(.opacity)
    }
    
    
    // MARK: `<16ms` Local-First Mixed-Initiative Triage Flow
    
    private func openInstantTriageWorkbench() {
        self.triagePolishTask?.cancel()
        var plan = self.state.buildInstantTriagePlan()
        guard !plan.isEmpty else {
            self.showToast("当前文档标题与主题簇已整齐")
            return
        }
        
        let shouldPolish = AIService.shared.isConfigured
            && plan.proposals.contains(where: { $0.kind == .formalizeTitle || $0.kind == .transcludeHub })
        plan.isAIPolishing = shouldPolish
        self.state.pendingTriagePlan = plan
        self.isShowingTriageSheet = true
        
        if shouldPolish {
            let snapshotPlan = plan
            self.triagePolishTask = Task {
                await DocumentTriageEngine.streamAIPolish(for: snapshotPlan) { polished in
                    self.state.mergeAIPolishedProposals(polished)
                }
                self.state.pendingTriagePlan?.isAIPolishing = false
            }
        }
    }
    
    
    private func applyPendingTriagePlan() {
        self.triagePolishTask?.cancel()
        guard let outcome = self.state.applyPendingTriagePlan(
            closeTrashedUntitledTab: { self.closeUntitledLiveTab(canonicalID: $0) }
        ) else {
            self.isShowingTriageSheet = false
            return
        }
        self.isShowingTriageSheet = false
        self.showToast(outcome.summaryText)
    }
    
    
    private func undoLatestRevisionBatch() {
        guard self.state.rollbackLatestBatch() else { return }
        self.showToast("已恢复分拣前快照")
    }
    
    
    private func restoreRevisionSnapshot(_ revision: DocumentRevisionRecord) {
        self.state.restoreSingleRevision(revision)
        self.showToast("已恢复历史版本")
    }
    
    
    // MARK: Document Actions
    
    private func togglePin(_ item: DocumentCenterState.ManagedDocumentItem) {
        let nextPinned = !item.isPinned
        let bodyText = self.state.activeResolvedBody?.docID == item.id
            ? self.state.activeResolvedBody?.content
            : self.db.fetchDocumentBodyOnly(id: item.dbRecordID ?? item.id, filePath: item.filePath)
        self.db.setDocumentPinned(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            isPinned: nextPinned,
            fallbackTitle: item.title,
            fallbackSyntax: item.syntax,
            fallbackContent: bodyText ?? ""
        )
        self.state.refresh()
        self.showToast(nextPinned ? "已置顶" : "已取消置顶")
    }
    
    
    private func assignTopic(_ item: DocumentCenterState.ManagedDocumentItem, topic: String) {
        self.db.setDocumentTopicCluster(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            topic: topic
        )
        self.state.refresh()
        self.showToast(topic.isEmpty ? "已清除主题" : "已归入「\(topic)」")
    }
    
    
    private func archive(_ item: DocumentCenterState.ManagedDocumentItem) {
        let bodyText = self.db.fetchDocumentBodyOnly(id: item.dbRecordID ?? item.id, filePath: item.filePath) ?? ""
        self.db.archiveDocument(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            compactedIntoID: nil,
            fallbackTitle: item.title,
            fallbackSyntax: item.syntax,
            fallbackContent: bodyText
        )
        self.state.refresh()
        self.showToast("已归档")
    }
    
    
    private func restoreArchived(_ item: DocumentCenterState.ManagedDocumentItem) {
        self.db.unarchiveDocument(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            toStage: .inbox
        )
        self.state.refresh()
        self.showToast("已移出归档")
    }
    
    
    private func trash(_ item: DocumentCenterState.ManagedDocumentItem) {
        if let onDeleteDocument = self.onDeleteDocument, !item.isArchived {
            onDeleteDocument(item)
        } else {
            self.db.trashDocument(id: item.dbRecordID ?? item.id, filePath: item.filePath)
            self.state.refresh()
        }
        self.showToast("已移入废纸篓")
    }
    
    
    private func restoreTrash(_ item: DocumentCenterState.ManagedDocumentItem) {
        self.db.restoreDocument(id: item.dbRecordID ?? item.id, filePath: item.filePath)
        self.state.refresh()
        self.showToast("已恢复")
    }
    
    
    private func permanentlyDelete(_ item: DocumentCenterState.ManagedDocumentItem) {
        let alert = NSAlert()
        alert.messageText = item.isDiskFile
            ? "从文档中心移除「\(item.effectiveTitle)」的索引快照？（磁盘原文件保留不删）"
            : "彻底删除草稿「\(item.effectiveTitle)」？"
        alert.alertStyle = .warning
        alert.addButton(withTitle: item.isDiskFile ? "移除索引" : "彻底删除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        self.db.permanentlyDeleteDocument(id: item.dbRecordID ?? item.id, filePath: item.filePath)
        self.state.refresh()
        self.showToast(item.isDiskFile ? "已移除索引快照" : "已彻底删除")
    }
    
    
    private func confirmEmptyTrash() {
        let alert = NSAlert()
        alert.messageText = "清空废纸篓（\(self.state.trashedItems.count) 篇本地快照）？"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        self.db.emptyDocumentTrash()
        self.state.refresh()
        self.showToast("已清空废纸篓")
    }
    
    
    private func beginRename(_ item: DocumentCenterState.ManagedDocumentItem) {
        self.state.selectDocument(id: item.id)
        self.renameDraft = item.title
        self.isRenaming = true
        DispatchQueue.main.async { self.isRenameFieldFocused = true }
    }
    
    
    private func commitRename(for item: DocumentCenterState.ManagedDocumentItem) {
        let trimmed = self.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            self.isRenaming = false
            return
        }
        var targetID = item.id
        if let liveDoc = self.state.liveDocument(for: item.id) {
            if let newName = try? WorkspaceOrganizer.renameDocument(liveDoc, to: trimmed) {
                targetID = DocumentCenterState.canonicalKey(
                    filePath: liveDoc.fileURL?.path(percentEncoded: false),
                    rawID: liveDoc.databaseDocumentID
                )
                self.showToast("已重命名为「\(newName)」")
            }
        } else if let recordID = item.dbRecordID, item.filePath == nil {
            self.db.renameDocument(oldID: recordID, oldFilePath: nil, newID: recordID, newTitle: trimmed, newFilePath: nil)
            self.showToast("已重命名为「\(trimmed)」")
        } else if let filePath = item.filePath {
            let oldURL = URL(filePath: filePath)
            let desiredName = WorkspaceOrganizer.resolvedRenamedFilename(for: trimmed, preservingExtensionOf: oldURL)
            if let newURL = try? WorkspaceOrganizer.coordinatedMoveFile(from: oldURL, toDesiredFilename: desiredName) {
                let newPath = newURL.path(percentEncoded: false)
                if let recordID = item.dbRecordID {
                    self.db.renameDocument(oldID: recordID, oldFilePath: filePath, newID: newPath, newTitle: newURL.lastPathComponent, newFilePath: newPath)
                }
                targetID = DocumentCenterState.canonicalKey(filePath: newPath, rawID: newPath)
                self.showToast("已重命名为「\(newURL.lastPathComponent)」")
            }
        }
        self.isRenaming = false
        self.state.refresh()
        self.state.selectDocument(id: targetID)
    }
    
    
    private func open(item: DocumentCenterState.ManagedDocumentItem) {
        let liveDoc = self.state.liveDocument(for: item.id)
        if let onOpenDocument = self.onOpenDocument {
            onOpenDocument(liveDoc, item.storedRecord)
        } else if let liveDoc {
            liveDoc.makeWindowControllers()
            liveDoc.showWindows()
        } else if let path = item.filePath, FileManager.default.fileExists(atPath: path) {
            NSDocumentController.shared.openDocument(withContentsOf: URL(filePath: path), display: true) { _, _, _ in }
        } else if let stored = item.storedRecord {
            AnalyticsDashboardWindowController.shared.openDocument(stored)
        }
    }
    
    
    private func copyContent(_ item: DocumentCenterState.ManagedDocumentItem, resolvedText: String) {
        let payload = resolvedText.isEmpty
            ? (self.db.fetchDocumentBodyOnly(id: item.dbRecordID ?? item.id, filePath: item.filePath) ?? "")
            : resolvedText
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        self.showToast("已复制全文")
    }
    
    
    private func copyFilePath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        self.showToast("已复制路径")
    }
    
    
    private func navigateToDocument(rawID: String) {
        if self.state.focusDocumentAcrossFacets(targetRawOrCanonicalID: rawID) {
            self.showToast("已定位至原稿")
        } else {
            self.showToast("原稿不存在或已被移除")
        }
    }
    
    
    private func closeUntitledLiveTab(canonicalID: String) {
        guard let liveDoc = self.state.liveDocument(for: canonicalID), liveDoc.fileURL == nil else { return }
        for window in NSApp.orderedWindows {
            guard let docVC = (window.windowController as? DocumentWindowController)?.documentViewController else { continue }
            for pane in docVC.editorViewControllers {
                if let tab = pane.tabs.first(where: { $0.document === liveDoc }), pane.tabs.count > 1 {
                    _ = docVC.closeMergedTabSafely(tab, in: pane)
                    return
                }
            }
        }
    }
    
    
    // MARK: Search, Escape & Keyboard Navigation
    
    private func scheduleSearchUpdate(_ newValue: String) {
        self.searchDebounceTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if !self.state.searchText.isEmpty { self.state.searchText = "" }
            return
        }
        self.searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(70))
            _ = await self.state.applySearch(newValue)
        }
    }
    
    
    private func unfocusSearchField() {
        self.isSearchFocused = false
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }
    
    
    private func handleEscapePop() -> Bool {
        if self.isShowingTriageSheet {
            self.isShowingTriageSheet = false
            return true
        }
        if self.isShowingRevisionHistory {
            self.isShowingRevisionHistory = false
            return true
        }
        if self.isRenaming {
            self.isRenaming = false
            return true
        }
        if !self.state.searchText.isEmpty {
            self.searchDraft = ""
            self.state.searchText = ""
            return true
        }
        return false
    }
    
    
    private func installKeyboardMonitor() {
        self.removeKeyboardMonitor()
        self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "f" {
                self.isSearchFocused = true
                return nil
            }
            if let tv = (event.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView, tv.isEditable {
                return event
            }
            let navList = self.state.displayedItems
            guard !navList.isEmpty else { return event }
            switch event.keyCode {
                case 126:
                    self.stepSelection(by: -1, in: navList)
                    return nil
                case 125:
                    self.stepSelection(by: 1, in: navList)
                    return nil
                case 36:
                    if let active = self.state.resolvedSelectedItem(), !active.isTrashed {
                        self.open(item: active)
                        return nil
                    }
                default:
                    break
            }
            return event
        }
    }
    
    
    private func removeKeyboardMonitor() {
        if let monitor = self.keyMonitor {
            NSEvent.removeMonitor(monitor)
            self.keyMonitor = nil
        }
    }
    
    
    private func stepSelection(by delta: Int, in list: [DocumentCenterState.ManagedDocumentItem]) {
        guard !list.isEmpty else { return }
        if let currentID = self.state.selectedID,
           let idx = list.firstIndex(where: { $0.id == currentID })
        {
            let next = min(list.count - 1, max(0, idx + delta))
            self.state.selectDocument(id: list[next].id)
        } else {
            self.state.selectDocument(id: list[0].id)
        }
    }
    
    
    private func showToast(_ text: String) {
        self.toastTask?.cancel()
        withAnimation(CotMotion.resolve(CotMotion.micro)) {
            self.toastMessage = text
        }
        self.toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(CotMotion.resolve(CotMotion.snappy)) {
                self.toastMessage = nil
            }
        }
    }
}
