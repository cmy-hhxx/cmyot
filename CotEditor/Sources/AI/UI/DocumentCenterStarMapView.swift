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

/// Minimalist Apple-native master-detail Document Center built around Working Set (Evergreen Core Docs),
/// Triage Inbox, Cold Archive, Provenance lineage, and Plan-Before-Apply Compaction.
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
    @State private var isInboxExpanded = true
    @State private var searchDraft = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool
    
    @State private var isRenaming = false
    @State private var renameDraft = ""
    @FocusState private var isRenameFieldFocused: Bool
    
    @State private var maxCanonicalBudget: Int = CotLocalDatabase.shared.maxCanonicalDocuments
    @State private var compactionTask: Task<Void, Never>?
    @State private var isShowingPlanSheet = false
    @State private var inspectedProvenanceSource: DocumentCenterState.ManagedDocumentItem?
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var keyMonitor: Any?
    
    
    var body: some View {
        let tokens = DashPalette.editorialTokens(isDark: self.colorScheme == .dark)
        let activeItem = self.resolvedSelectedItem()
        let provenanceSources = activeItem.map { self.state.provenanceSources(for: $0) } ?? []
        let highlightTerms = StarMapSearchEngine.parseTerms(self.state.searchText)
        
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                self.topBar(tokens: tokens)
                Rectangle().fill(tokens.hairline).frame(height: 1)
                
                if let banner = self.state.lastCompactionBanner {
                    self.undoBannerBar(text: banner, tokens: tokens)
                    Rectangle().fill(tokens.hairline).frame(height: 1)
                }
                
                HStack(spacing: 0) {
                    DocumentCenterListPane(
                        state: self.state,
                        maxCanonicalBudget: self.maxCanonicalBudget,
                        isInboxExpanded: self.$isInboxExpanded,
                        tokens: tokens,
                        onSelect: { item in
                            self.isRenaming = false
                            self.state.selectedID = item.id
                        },
                        onOpen: { self.open(item: $0) },
                        onPromote: { self.promoteToCanonical($0) },
                        onDemoteToInbox: { self.demoteToInbox($0) },
                        onArchive: { self.archive($0) },
                        onRestoreArchived: { self.restoreArchived($0, toStage: $1) },
                        onRename: { self.beginRename($0) },
                        onTrash: { self.trash($0) },
                        onRestoreTrash: { self.restoreTrash($0) },
                        onPermanentlyDelete: { self.permanentlyDelete($0) },
                        onEmptyTrash: { self.confirmEmptyTrash() },
                        onStartCompaction: { self.buildCompactionPlan(presentSheet: true) }
                    )
                    .frame(width: 344)
                    
                    Rectangle().fill(tokens.hairline).frame(width: 1)
                    
                    DocumentCenterDetailPane(
                        item: activeItem,
                        provenanceSources: provenanceSources,
                        highlightTerms: highlightTerms,
                        tokens: tokens,
                        isRenaming: self.$isRenaming,
                        renameDraft: self.$renameDraft,
                        isRenameFieldFocused: self.$isRenameFieldFocused,
                        onCommitRename: { self.commitRename(for: $0) },
                        onOpen: { self.open(item: $0) },
                        onPromote: { self.promoteToCanonical($0) },
                        onDemoteToInbox: { self.demoteToInbox($0) },
                        onArchive: { self.archive($0) },
                        onRestoreArchived: { self.restoreArchived($0, toStage: $1) },
                        onTrash: { self.trash($0) },
                        onRestoreTrash: { self.restoreTrash($0) },
                        onPermanentlyDelete: { self.permanentlyDelete($0) },
                        onCopyContent: { self.copyContent($0) },
                        onInspectProvenanceSource: { self.inspectedProvenanceSource = $0 }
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
        .sheet(isPresented: self.$isShowingPlanSheet) {
            if let planBinding = Binding(self.$state.pendingCompactionPlan) {
                DocumentCompactionPlanSheet(
                    plan: planBinding,
                    maxCanonicalBudget: self.$maxCanonicalBudget,
                    isRecomputing: self.state.isBuildingCompactionPlan,
                    tokens: tokens,
                    onBudgetChanged: { newBudget in
                        self.db.maxCanonicalDocuments = newBudget
                        self.buildCompactionPlan(presentSheet: true)
                    },
                    onCancel: {
                        self.compactionTask?.cancel()
                        self.isShowingPlanSheet = false
                        self.state.pendingCompactionPlan = nil
                    },
                    onApply: { self.applyPendingCompactionPlan() }
                )
            }
        }
        .sheet(item: self.$inspectedProvenanceSource) { source in
            DocumentProvenanceSheet(
                source: source,
                tokens: tokens,
                onRestoreToInbox: { self.restoreArchived(source, toStage: .inbox) },
                onClose: { self.inspectedProvenanceSource = nil }
            )
        }
        .onAppear {
            self.maxCanonicalBudget = self.db.maxCanonicalDocuments
            self.state.refresh()
            self.searchDraft = self.state.searchText
            self.installKeyboardMonitor()
            self.registerEscPop? { self.handleEscapePop() }
            if self.state.autoTriggerCompactionToken > 0 {
                self.state.autoTriggerCompactionToken = 0
                self.buildCompactionPlan(presentSheet: true)
            }
        }
        .onDisappear {
            self.removeKeyboardMonitor()
            self.searchDebounceTask?.cancel()
            self.compactionTask?.cancel()
            self.registerEscPop?(nil)
        }
        .onChange(of: self.db.documentsRevision) { _, _ in
            self.state.refresh()
        }
        .onChange(of: self.state.autoTriggerCompactionToken) { _, newValue in
            guard newValue > 0 else { return }
            self.state.autoTriggerCompactionToken = 0
            self.buildCompactionPlan(presentSheet: true)
        }
        .onReceive(
            NotificationCenter.default.publisher(for: ScheduledAIDocumentOrganizer.didCompleteOrganizeNotification)
                .receive(on: RunLoop.main)
        ) { _ in
            self.state.refresh()
        }
        .onChange(of: self.searchDraft) { _, newValue in
            self.scheduleSearchUpdate(newValue)
        }
        .onChange(of: self.state.searchText) { _, newValue in
            if self.searchDraft != newValue { self.searchDraft = newValue }
        }
    }
    
    
    // MARK: Minimal Top Bar (Progressive Disclosure)
    
    private func topBar(tokens: StudioColorTokens) -> some View {
        let inboxCount = self.state.inboxItems.count
        
        return HStack(spacing: 10) {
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
            
            self.scopeSegmentedBar(tokens: tokens)
            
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
            
            self.compactionControl(inboxCount: inboxCount, tokens: tokens)
            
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
    
    
    private func scopeSegmentedBar(tokens: StudioColorTokens) -> some View {
        let isFocus = (self.state.sidebarFilter != .archived && self.state.sidebarFilter != .trash)
        return HStack(spacing: 2) {
            self.scopeChip(
                title: "专注 \(self.state.canonicalItems.count)",
                isActive: isFocus,
                tokens: tokens
            ) {
                self.state.sidebarFilter = .all
            }
            self.scopeChip(
                title: "归档 \(self.state.archivedItems.count)",
                isActive: self.state.sidebarFilter == .archived,
                tokens: tokens
            ) {
                self.state.sidebarFilter = .archived
            }
            if !self.state.trashedItems.isEmpty || self.state.sidebarFilter == .trash {
                self.scopeChip(
                    title: "废纸篓 \(self.state.trashedItems.count)",
                    isActive: self.state.sidebarFilter == .trash,
                    tokens: tokens
                ) {
                    self.state.sidebarFilter = .trash
                }
            }
        }
        .padding(2.5)
        .background(tokens.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    
    
    private func scopeChip(title: String, isActive: Bool, tokens: StudioColorTokens, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(isActive ? tokens.primaryInk : tokens.primaryInk.opacity(0.60))
                .padding(.horizontal, 9)
                .frame(height: 23)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(isActive ? tokens.card : Color.clear))
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
    
    
    @ViewBuilder
    private func compactionControl(inboxCount: Int, tokens: StudioColorTokens) -> some View {
        if self.state.isBuildingCompactionPlan {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(self.state.compactionProgressText.isEmpty ? "计算收敛方案" : self.state.compactionProgressText)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(tokens.accentText)
                Button("取消") {
                    self.compactionTask?.cancel()
                    self.state.isBuildingCompactionPlan = false
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tokens.primaryInk.opacity(0.62))
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(tokens.positivePillBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Button {
                self.buildCompactionPlan(presentSheet: true)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(inboxCount > 0 ? "整理收敛 · \(inboxCount)" : "已收敛")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(inboxCount > 0 ? tokens.accentText : tokens.primaryInk.opacity(0.55))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    inboxCount > 0 ? tokens.positivePillBg : tokens.inset,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(inboxCount > 0 ? tokens.hairlineStrong : tokens.hairline, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
    }
    
    
    private func undoBannerBar(text: String, tokens: StudioColorTokens) -> some View {
        HStack(spacing: 10) {
            Circle().fill(tokens.accent).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(tokens.primaryInk.opacity(0.84))
            Spacer()
            if self.state.lastCompactionUndo != nil {
                Button("撤销") { self.undoLastCompaction() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tokens.accentText)
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
            }
            Button {
                self.state.lastCompactionBanner = nil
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
    
    
    // MARK: Plan-Before-Apply Compaction Flow
    
    private func buildCompactionPlan(presentSheet: Bool) {
        self.state.refresh()
        let (canonicalDocs, inboxDocs) = self.state.compactionDocs()
        guard !inboxDocs.isEmpty else {
            self.showToast("当前已是精简状态")
            return
        }
        
        self.compactionTask?.cancel()
        self.state.isBuildingCompactionPlan = true
        self.state.compactionProgressText = "分析 \(inboxDocs.count) 篇待整理文档"
        
        let budget = self.maxCanonicalBudget
        self.compactionTask = Task {
            let plan = await DocumentCompactionEngine.buildPlan(
                canonicalDocs: canonicalDocs,
                inboxDocs: inboxDocs,
                maxCanonicalBudget: budget,
                allowRemoteAI: true,
                onProgress: { progress in
                    self.state.compactionProgressText = progress.label
                }
            )
            guard !Task.isCancelled else {
                self.state.isBuildingCompactionPlan = false
                return
            }
            self.state.isBuildingCompactionPlan = false
            self.state.compactionProgressText = ""
            if plan.isNoOp {
                self.showToast("当前已是精简状态")
                return
            }
            self.state.pendingCompactionPlan = plan
            if presentSheet {
                self.isShowingPlanSheet = true
            }
        }
    }
    
    
    private func applyPendingCompactionPlan() {
        guard let plan = self.state.pendingCompactionPlan else { return }
        let (canonicalDocs, inboxDocs) = self.state.compactionDocs()
        let outcome = DocumentCompactionEngine.applyPlan(
            plan,
            database: self.db,
            canonicalDocs: canonicalDocs,
            inboxDocs: inboxDocs,
            liveDocLookup: { self.state.liveDocument(for: $0) },
            closeMergedUntitledTab: { self.closeUntitledLiveTab(canonicalID: $0) }
        )
        self.isShowingPlanSheet = false
        self.state.pendingCompactionPlan = nil
        self.state.lastCompactionUndo = outcome.undoSnapshot
        self.state.lastCompactionBanner = outcome.stats.summaryText
        self.state.sidebarFilter = .all
        self.state.refresh()
        self.state.selectedID = self.state.canonicalItems.first?.id ?? self.state.displayedItems.first?.id
    }
    
    
    private func undoLastCompaction() {
        guard let snapshot = self.state.lastCompactionUndo else { return }
        DocumentCompactionEngine.undoCompaction(
            snapshot,
            database: self.db,
            liveDocLookup: { self.state.liveDocument(for: $0) }
        )
        self.state.lastCompactionUndo = nil
        self.state.lastCompactionBanner = nil
        self.state.refresh()
        self.showToast("已撤销收敛")
    }
    
    
    // MARK: Document Lifecycle & Actions
    
    private func promoteToCanonical(_ item: DocumentCenterState.ManagedDocumentItem) {
        let digest = item.digestSummary.isEmpty
            ? DocumentCompactionEngine.extractDigestSummary(from: item.content)
            : item.digestSummary
        self.db.promoteDocumentToCanonical(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            digestSummary: digest,
            fallbackTitle: item.title,
            fallbackSyntax: item.syntax,
            fallbackContent: item.content
        )
        self.state.refresh()
        self.state.selectedID = item.id
        self.showToast("已设为核心文档")
    }
    
    
    private func demoteToInbox(_ item: DocumentCenterState.ManagedDocumentItem) {
        self.db.setDocumentLifecycle(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            stage: .inbox,
            compactedIntoID: .some(nil),
            fallbackTitle: item.title,
            fallbackSyntax: item.syntax,
            fallbackContent: item.content
        )
        self.state.refresh()
        self.showToast("已移回待整理")
    }
    
    
    private func archive(_ item: DocumentCenterState.ManagedDocumentItem) {
        self.db.archiveDocument(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            compactedIntoID: nil,
            fallbackTitle: item.title,
            fallbackSyntax: item.syntax,
            fallbackContent: item.content
        )
        self.state.refresh()
        self.showToast("已归档")
    }
    
    
    private func restoreArchived(_ item: DocumentCenterState.ManagedDocumentItem, toStage stage: DocumentLifecycleStage) {
        self.db.unarchiveDocument(
            id: item.dbRecordID ?? item.id,
            filePath: item.filePath,
            toStage: stage
        )
        self.state.refresh()
        self.showToast(stage == .canonical ? "已恢复为核心文档" : "已恢复到待整理")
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
        alert.messageText = "彻底删除「\(item.title)」？"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "彻底删除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        self.db.permanentlyDeleteDocument(id: item.dbRecordID ?? item.id, filePath: item.filePath)
        self.state.refresh()
        self.showToast("已彻底删除")
    }
    
    
    private func confirmEmptyTrash() {
        let alert = NSAlert()
        alert.messageText = "清空废纸篓（\(self.state.trashedItems.count) 篇）？"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "彻底删除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        self.db.emptyDocumentTrash()
        self.state.refresh()
        self.showToast("已清空废纸篓")
    }
    
    
    private func beginRename(_ item: DocumentCenterState.ManagedDocumentItem) {
        self.state.selectedID = item.id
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
        self.state.selectedID = targetID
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
    
    
    private func copyContent(_ item: DocumentCenterState.ManagedDocumentItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.content, forType: .string)
        self.showToast("已复制")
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
    
    
    // MARK: Selection, Search & Keyboard Navigation
    
    private func resolvedSelectedItem() -> DocumentCenterState.ManagedDocumentItem? {
        let visible = self.visibleNavigationItems()
        if let id = self.state.selectedID, let hit = visible.first(where: { $0.id == id }) {
            return hit
        }
        return visible.first
    }
    
    
    private func visibleNavigationItems() -> [DocumentCenterState.ManagedDocumentItem] {
        let hasQuery = !self.state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasQuery {
            let pool = Dictionary(
                uniqueKeysWithValues: (self.state.items + self.state.archivedItems + self.state.trashedItems).map { ($0.id, $0) }
            )
            return self.state.searchHits.compactMap { pool[$0.id] }
        }
        switch self.state.sidebarFilter {
            case .archived:
                return self.state.archivedItems
            case .trash:
                return self.state.trashedItems
            default:
                return self.isInboxExpanded
                    ? (self.state.canonicalItems + self.state.inboxItems)
                    : (self.state.canonicalItems.isEmpty ? self.state.inboxItems : self.state.canonicalItems)
        }
    }
    
    
    private func scheduleSearchUpdate(_ newValue: String) {
        self.searchDebounceTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if !self.state.searchText.isEmpty { self.state.searchText = "" }
            return
        }
        self.searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(110))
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
        if self.isShowingPlanSheet {
            self.isShowingPlanSheet = false
            return true
        }
        if self.inspectedProvenanceSource != nil {
            self.inspectedProvenanceSource = nil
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
            let navList = self.visibleNavigationItems()
            guard !navList.isEmpty else { return event }
            switch event.keyCode {
                case 126:
                    self.stepSelection(by: -1, in: navList)
                    return nil
                case 125:
                    self.stepSelection(by: 1, in: navList)
                    return nil
                case 36:
                    if let active = self.resolvedSelectedItem(), !active.isTrashed {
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
        let currentIdx = list.firstIndex(where: { $0.id == self.state.selectedID }) ?? 0
        let nextIdx = (currentIdx + delta + list.count) % list.count
        self.state.selectedID = list[nextIdx].id
    }
    
    
    private func showToast(_ message: String) {
        self.toastTask?.cancel()
        withAnimation(CotMotion.resolve(CotMotion.micro)) {
            self.toastMessage = message
        }
        self.toastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(CotMotion.resolve(CotMotion.micro)) {
                self.toastMessage = nil
            }
        }
    }
}
