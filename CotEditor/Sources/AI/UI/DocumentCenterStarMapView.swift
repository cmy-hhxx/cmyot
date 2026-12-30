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

/// Iconic macOS Document Browser & Local-First Information Triage Workbench (`文档中心`):
/// - Native `NSVisualEffectView(.sidebar)` two-level Source List Sidebar (Locations + Topic Folders).
/// - Tactile Gallery Mode (`GlassFolderCardView` folders + A-series miniature paper sheets with live micro-typeset previews),
///   Finder Multi-Column Table Mode (`NSTableView` cell virtualization), and Split-Reader Mode (bounded `760pt` Paper Sheet).
/// - Origin-anchored Spacebar Quick Look (`StarMapQuickLookOverlay`), single unified semantic accent (`StudioPaletteManager`),
///   and `<16ms` Mixed-Initiative Triage with persistent SQLite Revision Undo.
struct DocumentCenterView: View {
    
    private static let rootCoordinateSpaceName = "DocumentCenterRootSpace"
    
    @Bindable var state: DocumentCenterState
    var onOpenDocument: ((Document?, StoredDocumentRecord?) -> Void)?
    var onOpenAllDocuments: (([DocumentCenterState.ManagedDocumentItem]) -> Void)?
    var onDeleteDocument: ((DocumentCenterState.ManagedDocumentItem) -> Void)?
    var onCreateNewDocument: (() -> Void)?
    var onDismiss: (() -> Void)?
    
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.registerWorkspaceCenterEscPop) private var registerEscPop
    @State private var db = CotLocalDatabase.shared
    @State private var palette = StudioPaletteManager.shared
    @State private var quickLook = StarMapQuickLookController()
    @State private var selectedCardAnchorRect: CGRect?
    @State private var galleryColumnsEstimate: Int = 4
    
    @State private var searchDraft = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool
    
    @State private var isRenaming = false
    @State private var isShowingModalRename = false
    @State private var renameTargetID: String?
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
        let _ = self.palette.revision
        let tokens = self.palette.tokens(isDark: isDark)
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
                    if !self.state.isSidebarCollapsed {
                        DocumentCenterSidebarView(
                            state: self.state,
                            tokens: tokens,
                            isDark: isDark
                        )
                        Rectangle().fill(tokens.hairline).frame(width: 1)
                    }
                    
                    self.mainStageContent(
                        tokens: tokens,
                        isDark: isDark,
                        highlightTerms: highlightTerms
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(tokens.canvasTop)
            
            if let mountedQuickLookID = self.quickLook.mountedID,
               let quickLookItem = self.state.item(forID: mountedQuickLookID) ?? self.state.resolvedSelectedItem()
            {
                self.quickLookOverlay(
                    for: quickLookItem,
                    tokens: tokens,
                    highlightTerms: highlightTerms
                )
                .zIndex(15)
            }
            
            if let toastMessage = self.toastMessage {
                self.toastPill(message: toastMessage, tokens: tokens)
                    .zIndex(25)
            }
        }
        .coordinateSpace(name: Self.rootCoordinateSpaceName)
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
            if let activeItem = self.state.resolvedSelectedItem() {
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
        .sheet(isPresented: self.$isShowingModalRename) {
            self.modalRenameSheet(tokens: tokens)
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
            self.quickLook.cancelPendingDismiss()
            self.removeKeyboardMonitor()
            self.searchDebounceTask?.cancel()
            self.searchDebounceTask = nil
            self.triagePolishTask?.cancel()
            self.triagePolishTask = nil
            self.toastTask?.cancel()
            self.toastTask = nil
            self.state.teardownOnClose()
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
    
    
    // MARK: Main Stage Switcher (Gallery · Multi-Column Finder Table · Split Reader)
    
    @ViewBuilder
    private func mainStageContent(
        tokens: StudioColorTokens,
        isDark: Bool,
        highlightTerms: [String]
    ) -> some View {
        switch self.state.viewMode {
            case .gallery:
                DocumentCenterGalleryView(
                    state: self.state,
                    tokens: tokens,
                    isDark: isDark,
                    rootCoordinateSpaceName: Self.rootCoordinateSpaceName,
                    onSelectedCardAnchorChange: { rect in
                        self.selectedCardAnchorRect = rect
                    },
                    onColumnCountEstimateChange: { cols in
                        self.galleryColumnsEstimate = max(1, cols)
                    },
                    onSelectID: { id in
                        self.isRenaming = false
                        self.state.selectDocument(id: id)
                    },
                    onQuickLookID: { id, rect in
                        self.state.selectDocument(id: id)
                        self.quickLook.toggle(id, anchorRect: rect)
                    },
                    onOpenID: { id in
                        if let item = self.state.item(forID: id) {
                            self.open(item: item)
                        }
                    },
                    onOpenAllInFolder: { folderName in
                        let docs = self.state.items.filter { $0.effectiveTopic == folderName }
                        if let onOpenAll = self.onOpenAllDocuments, !docs.isEmpty {
                            onOpenAll(docs)
                        } else if let first = docs.first {
                            self.open(item: first)
                        }
                    },
                    onCreateInFolder: { _ in
                        self.onCreateNewDocument?()
                    },
                    onTogglePinID: { id in
                        if let item = self.state.item(forID: id) { self.togglePin(item) }
                    },
                    onAssignTopicID: { id, topic in
                        if let item = self.state.item(forID: id) { self.assignTopic(item, topic: topic) }
                    },
                    onArchiveOrRestoreID: { id in
                        self.toggleArchive(forID: id)
                    },
                    onRenameID: { id in
                        if let item = self.state.item(forID: id) { self.beginRename(item) }
                    },
                    onTrashID: { id in
                        if let item = self.state.item(forID: id) { self.trash(item) }
                    },
                    onRestoreTrashID: { id in
                        if let item = self.state.item(forID: id) { self.restoreTrash(item) }
                    },
                    onPermanentlyDeleteID: { id in
                        if let item = self.state.item(forID: id) { self.permanentlyDelete(item) }
                    },
                    onEmptyTrash: { self.confirmEmptyTrash() }
                )
                
            case .table:
                DocumentCenterListPane(
                    state: self.state,
                    layoutStyle: .finderColumns,
                    tokens: tokens,
                    isDark: isDark,
                    onSelectID: { id in
                        self.isRenaming = false
                        self.state.selectDocument(id: id)
                    },
                    onOpenID: { id in
                        if let item = self.state.item(forID: id) { self.open(item: item) }
                    },
                    onQuickLookID: { id in
                        self.state.selectDocument(id: id)
                        self.quickLook.toggle(id, anchorRect: nil)
                    },
                    onTogglePinID: { id in
                        if let item = self.state.item(forID: id) { self.togglePin(item) }
                    },
                    onAssignTopicID: { id, topic in
                        if let item = self.state.item(forID: id) { self.assignTopic(item, topic: topic) }
                    },
                    onArchiveOrRestoreID: { self.toggleArchive(forID: $0) },
                    onRenameID: { id in
                        if let item = self.state.item(forID: id) { self.beginRename(item) }
                    },
                    onTrashID: { id in
                        if let item = self.state.item(forID: id) { self.trash(item) }
                    },
                    onRestoreTrashID: { id in
                        if let item = self.state.item(forID: id) { self.restoreTrash(item) }
                    },
                    onPermanentlyDeleteID: { id in
                        if let item = self.state.item(forID: id) { self.permanentlyDelete(item) }
                    },
                    onEmptyTrash: { self.confirmEmptyTrash() }
                )
                
            case .splitReader:
                let activeItem = self.state.resolvedSelectedItem()
                let provenanceSources = activeItem.map { self.state.provenanceSources(for: $0) } ?? []
                HStack(spacing: 0) {
                    DocumentCenterListPane(
                        state: self.state,
                        layoutStyle: .compactMaster,
                        tokens: tokens,
                        isDark: isDark,
                        onSelectID: { id in
                            self.isRenaming = false
                            self.state.selectDocument(id: id)
                        },
                        onOpenID: { id in
                            if let item = self.state.item(forID: id) { self.open(item: item) }
                        },
                        onQuickLookID: { id in
                            self.state.selectDocument(id: id)
                            self.quickLook.toggle(id, anchorRect: nil)
                        },
                        onTogglePinID: { id in
                            if let item = self.state.item(forID: id) { self.togglePin(item) }
                        },
                        onAssignTopicID: { id, topic in
                            if let item = self.state.item(forID: id) { self.assignTopic(item, topic: topic) }
                        },
                        onArchiveOrRestoreID: { self.toggleArchive(forID: $0) },
                        onRenameID: { id in
                            if let item = self.state.item(forID: id) { self.beginRename(item) }
                        },
                        onTrashID: { id in
                            if let item = self.state.item(forID: id) { self.trash(item) }
                        },
                        onRestoreTrashID: { id in
                            if let item = self.state.item(forID: id) { self.restoreTrash(item) }
                        },
                        onPermanentlyDeleteID: { id in
                            if let item = self.state.item(forID: id) { self.permanentlyDelete(item) }
                        },
                        onEmptyTrash: { self.confirmEmptyTrash() }
                    )
                    .frame(width: 304)
                    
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
    }
    
    
    // MARK: Unified Single-Row Top Toolbar
    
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
            
            Button {
                withAnimation(CotMotion.resolve(CotMotion.snappy)) {
                    self.state.isSidebarCollapsed.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(self.state.isSidebarCollapsed ? tokens.primaryInk.opacity(0.55) : tokens.accent)
                    .frame(width: 28, height: 28)
                    .background(tokens.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(self.state.isSidebarCollapsed ? "展开侧边栏" : "收起侧边栏")
            
            Text(self.state.activeSidebarLocation.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tokens.primaryInk)
                .lineLimit(1)
            
            Text("\(self.state.displayedItems.count)")
                .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(tokens.primaryInk.opacity(0.46))
            
            Spacer(minLength: 8)
            
            self.viewModeSwitcher(tokens: tokens)
            
            self.quickLookToolbarButton(tokens: tokens)
            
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
                DocumentCenterPrimaryButton(
                    title: "新建",
                    symbolName: "plus",
                    tokens: tokens,
                    action: onCreateNewDocument
                )
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(tokens.canvasTop)
    }
    
    
    private func viewModeSwitcher(tokens: StudioColorTokens) -> some View {
        HStack(spacing: 2) {
            ForEach(DocumentBrowserViewMode.allCases) { mode in
                let isActive = (self.state.viewMode == mode)
                Button {
                    if mode == .splitReader && self.quickLook.isOpen {
                        self.quickLook.close(animated: false)
                    }
                    self.state.viewMode = mode
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode.symbolName)
                            .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                        Text(mode.label)
                            .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                    }
                    .foregroundStyle(isActive ? tokens.primaryInk : tokens.primaryInk.opacity(0.56))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isActive ? tokens.card : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(isActive ? tokens.hairlineStrong : Color.clear, lineWidth: 0.7)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
        .padding(2)
        .background(tokens.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    
    
    private func quickLookToolbarButton(tokens: StudioColorTokens) -> some View {
        let hasTarget = (self.state.resolvedSelectedItem() != nil)
        return Button {
            self.toggleQuickLookForSelection()
        } label: {
            Image(systemName: "eye")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(self.quickLook.isOpen ? tokens.accent : tokens.primaryInk.opacity(hasTarget ? 0.72 : 0.30))
                .frame(width: 28, height: 28)
                .background(
                    self.quickLook.isOpen ? tokens.positivePillBg : tokens.inset,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(self.quickLook.isOpen ? tokens.hairlineStrong : tokens.hairline, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!hasTarget)
        .pointerStyle(hasTarget ? .link : .default)
        .help("快速预览")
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
            .foregroundStyle(candidateCount > 0 ? tokens.accentText : tokens.primaryInk.opacity(0.72))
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
    
    
    // MARK: Spacebar Quick Look Overlay (Origin-Anchored Paper Sheet Preview)
    
    private func quickLookOverlay(
        for item: DocumentCenterState.ManagedDocumentItem,
        tokens: StudioColorTokens,
        highlightTerms: [String]
    ) -> some View {
        let list = self.state.displayedItems
        let idx = list.firstIndex(where: { $0.id == item.id }) ?? 0
        let canPrev = idx > 0
        let canNext = (idx + 1) < list.count
        let indexText = list.isEmpty ? nil : "\(idx + 1)/\(list.count)"
        let originPart = item.isDiskFile ? item.abbreviatedParentPath : "随手草稿"
        let subtitle = [originPart, item.disambiguationTag, item.compactCharCount, item.relativeTimeText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        let bodyText: String = {
            if self.state.activeResolvedBody?.docID == item.id,
               let resolved = self.state.activeResolvedBody?.content
            {
                return resolved
            }
            return self.db.fetchDocumentBodyOnly(id: item.dbRecordID ?? item.id, filePath: item.filePath) ?? ""
        }()
        let provenanceSources = self.state.provenanceSources(for: item)
        
        return StarMapQuickLookOverlay(
            isPresented: self.quickLook.isVisible,
            title: item.effectiveTitle,
            subtitle: subtitle,
            indexText: indexText,
            anchorRect: self.state.viewMode == .gallery ? (self.quickLook.anchorRect ?? self.selectedCardAnchorRect) : nil,
            isExpanded: self.quickLook.isExpanded,
            canStepPrevious: canPrev,
            canStepNext: canNext,
            onToggleExpand: { self.quickLook.isExpanded.toggle() },
            onPrevious: {
                guard canPrev else { return }
                let target = list[idx - 1]
                self.state.selectDocument(id: target.id)
                self.quickLook.step(to: target.id, anchorRect: nil)
            },
            onNext: {
                guard canNext else { return }
                let target = list[idx + 1]
                self.state.selectDocument(id: target.id)
                self.quickLook.step(to: target.id, anchorRect: nil)
            },
            onClose: {
                self.quickLook.close(animated: true)
            },
            headerActions: {
                HStack(spacing: 6) {
                    if !item.isTrashed && !item.isArchived {
                        DocumentCenterSecondaryButton(
                            title: item.isPinned ? "取消置顶" : "置顶",
                            symbolName: item.isPinned ? "pin.slash" : "pin",
                            tokens: tokens
                        ) {
                            self.togglePin(item)
                        }
                    }
                    if !item.isTrashed {
                        DocumentCenterPrimaryButton(title: "打开", tokens: tokens) {
                            self.quickLook.close(animated: false)
                            self.open(item: item)
                        }
                    }
                }
            },
            bodyContent: {
                VStack(spacing: 0) {
                    if !provenanceSources.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                Text("引用原稿 \(provenanceSources.count)")
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(tokens.primaryInk.opacity(0.56))
                                ForEach(provenanceSources) { src in
                                    Button {
                                        self.navigateToDocument(rawID: src.id)
                                        if let nextID = self.state.selectedID {
                                            self.quickLook.step(to: nextID, anchorRect: nil)
                                        }
                                    } label: {
                                        Text(src.disambiguatedDisplayTitle)
                                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                            .foregroundStyle(tokens.primaryInk.opacity(0.82))
                                            .padding(.horizontal, 9)
                                            .frame(height: 22)
                                            .background(tokens.inset, in: Capsule())
                                            .overlay(Capsule().strokeBorder(tokens.hairline, lineWidth: 0.7))
                                    }
                                    .buttonStyle(.plain)
                                    .pointerStyle(.link)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 7)
                        }
                        .background(tokens.canvasTop)
                        Rectangle().fill(tokens.hairline).frame(height: 1)
                    }
                    
                    DocumentPaperSheetStageView(
                        text: bodyText,
                        syntax: item.syntax,
                        highlightTerms: highlightTerms,
                        tokens: tokens,
                        onActivateTransclusionDocID: { rawID in
                            self.navigateToDocument(rawID: rawID)
                            if let nextID = self.state.selectedID {
                                self.quickLook.step(to: nextID, anchorRect: nil)
                            }
                        }
                    )
                }
            }
        )
    }
    
    
    private func modalRenameSheet(tokens: StudioColorTokens) -> some View {
        let targetItem = self.renameTargetID.flatMap { self.state.item(forID: $0) }
            ?? self.state.resolvedSelectedItem()
        return VStack(alignment: .leading, spacing: 14) {
            Text("重命名文档")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(tokens.primaryInk)
            
            TextField("标题", text: self.$renameDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .medium))
                .focused(self.$isRenameFieldFocused)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(tokens.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(tokens.hairlineStrong, lineWidth: 0.75)
                )
                .onSubmit {
                    if let targetItem { self.commitRename(for: targetItem) }
                    self.isShowingModalRename = false
                }
            
            HStack {
                Spacer()
                DocumentCenterSecondaryButton(title: "取消", tokens: tokens) {
                    self.isShowingModalRename = false
                }
                DocumentCenterPrimaryButton(title: "保存", tokens: tokens) {
                    if let targetItem { self.commitRename(for: targetItem) }
                    self.isShowingModalRename = false
                }
            }
        }
        .padding(18)
        .frame(width: 360)
        .background(tokens.canvasTop)
        .onAppear {
            DispatchQueue.main.async { self.isRenameFieldFocused = true }
        }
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
            self.showToast("当前文档标题与文件夹已整齐")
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
    
    private func toggleQuickLookForSelection() {
        guard let active = self.state.resolvedSelectedItem() else { return }
        self.state.selectDocument(id: active.id)
        let anchor = (self.state.viewMode == .gallery) ? self.selectedCardAnchorRect : nil
        self.quickLook.toggle(active.id, anchorRect: anchor)
    }
    
    
    private func toggleArchive(forID id: String) {
        guard let item = self.state.item(forID: id) else { return }
        if item.isArchived {
            self.restoreArchived(item)
        } else {
            self.archive(item)
        }
    }
    
    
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
        self.showToast(topic.isEmpty ? "已移出文件夹" : "已移入「\(topic)」")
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
        if self.quickLook.activeID == item.id {
            self.quickLook.close(animated: false)
        }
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
        self.renameTargetID = item.id
        self.renameDraft = item.title
        if self.state.viewMode == .splitReader {
            self.isRenaming = true
            DispatchQueue.main.async { self.isRenameFieldFocused = true }
        } else {
            self.isShowingModalRename = true
        }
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
        if self.quickLook.isOpen {
            self.quickLook.close(animated: false)
        }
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
    
    
    // MARK: Search, Escape, Spacebar Quick Look & Arrow Navigation
    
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
        if self.quickLook.isOpen {
            self.quickLook.close(animated: true)
            return true
        }
        if self.isShowingModalRename {
            self.isShowingModalRename = false
            return true
        }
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
        if case .topicFolder = self.state.activeSidebarLocation {
            self.state.selectSidebarLocation(.all)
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
            if self.isShowingTriageSheet || self.isShowingRevisionHistory || self.isShowingModalRename {
                return event
            }
            if let tv = (event.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView, tv.isEditable {
                return event
            }
            
            if event.keyCode == 53, self.quickLook.isOpen {
                self.quickLook.close(animated: true)
                return nil
            }
            
            let navList = self.state.displayedItems
            guard !navList.isEmpty else { return event }
            
            switch event.keyCode {
                case 49: // Spacebar -> Origin-anchored Quick Look
                    self.toggleQuickLookForSelection()
                    return nil
                case 123: // Left arrow
                    if self.state.viewMode == .gallery || self.quickLook.isOpen {
                        self.stepSelection(by: -1, in: navList)
                        return nil
                    }
                case 124: // Right arrow
                    if self.state.viewMode == .gallery || self.quickLook.isOpen {
                        self.stepSelection(by: 1, in: navList)
                        return nil
                    }
                case 126: // Up arrow
                    let step = (self.state.viewMode == .gallery && !self.quickLook.isOpen)
                        ? -self.galleryColumnsEstimate
                        : -1
                    self.stepSelection(by: step, in: navList)
                    return nil
                case 125: // Down arrow
                    let step = (self.state.viewMode == .gallery && !self.quickLook.isOpen)
                        ? self.galleryColumnsEstimate
                        : 1
                    self.stepSelection(by: step, in: navList)
                    return nil
                case 36, 76: // Return / Enter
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
        let nextID: String
        if let currentID = self.state.selectedID,
           let idx = list.firstIndex(where: { $0.id == currentID })
        {
            let next = min(list.count - 1, max(0, idx + delta))
            nextID = list[next].id
        } else {
            nextID = list[0].id
        }
        self.state.selectDocument(id: nextID)
        if self.quickLook.isOpen {
            self.quickLook.step(to: nextID, anchorRect: nil)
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
