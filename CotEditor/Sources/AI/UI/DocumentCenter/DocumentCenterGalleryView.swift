//
//  DocumentCenterGalleryView.swift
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

/// Iconic macOS Finder / Apple Notes Gallery / Pages Document Browser Stage:
/// - Tactile `GlassFolderCardView` topic folders with fanned miniature sheets at the root stage.
/// - Physical A-series `DocumentPaperThumbnailCard` miniature sheets distinguishing Disk Files (folded dog-ear + extension badge),
///   Scratchpad Memos (clean stationery rule), and Transclusion Hubs (multi-sheet stacked paper piles).
/// - Zero-delay (`0ms`) AppKit single-click selection, instant double-click open, and origin-anchored Spacebar Quick Look frames.
struct DocumentCenterGalleryView: View {
    
    @Bindable var state: DocumentCenterState
    let tokens: StudioColorTokens
    let isDark: Bool
    let rootCoordinateSpaceName: String
    let onSelectedCardAnchorChange: (CGRect?) -> Void
    let onColumnCountEstimateChange: (Int) -> Void
    let onSelectID: (String) -> Void
    let onQuickLookID: (String, CGRect?) -> Void
    let onOpenID: (String) -> Void
    let onOpenAllInFolder: (String) -> Void
    let onCreateInFolder: (String) -> Void
    let onTogglePinID: (String) -> Void
    let onAssignTopicID: (String, String) -> Void
    let onArchiveOrRestoreID: (String) -> Void
    let onRenameID: (String) -> Void
    let onTrashID: (String) -> Void
    let onRestoreTrashID: (String) -> Void
    let onPermanentlyDeleteID: (String) -> Void
    let onEmptyTrash: () -> Void
    
    @State private var previewStore = DocumentThumbnailPreviewStore.shared
    @State private var isFoldersSectionCollapsed = false
    
    private static let folderColumns = [
        GridItem(.adaptive(minimum: 158, maximum: 184), spacing: 18),
    ]
    
    private static let documentColumns = [
        GridItem(.adaptive(minimum: 164, maximum: 202), spacing: 20),
    ]
    
    
    var body: some View {
        let deskBackdrop = self.isDark
            ? Color(red: 0.082, green: 0.088, blue: 0.098)
            : Color(red: 0.945, green: 0.949, blue: 0.957)
        let activeLocation = self.state.activeSidebarLocation
        let showRootFolders = (activeLocation == .all)
            && self.state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !self.state.sidebarTopicFolders.isEmpty
        
        GeometryReader { geo in
            ZStack {
                deskBackdrop
                
                VStack(spacing: 0) {
                    if case .topicFolder(let folder) = activeLocation {
                        self.folderBreadcrumbBar(folderKey: folder)
                        Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    } else if activeLocation == .trash && !self.state.trashedItems.isEmpty {
                        self.trashBannerBar
                        Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    }
                    
                    if self.state.displayedItems.isEmpty && !showRootFolders {
                        self.emptyGalleryView
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 26) {
                                if showRootFolders {
                                    self.foldersSection
                                }
                                
                                self.documentsSection(showHeader: showRootFolders)
                            }
                            .padding(.horizontal, 26)
                            .padding(.vertical, 22)
                        }
                    }
                }
            }
            .onAppear {
                self.reportEstimatedColumns(width: geo.size.width)
            }
            .onChange(of: geo.size.width) { _, nextWidth in
                self.reportEstimatedColumns(width: nextWidth)
            }
        }
    }
    
    
    private func reportEstimatedColumns(width: CGFloat) {
        let available = max(164, width - 52)
        let cols = max(1, Int((available + 20) / (164 + 20)))
        self.onColumnCountEstimateChange(cols)
    }
    
    
    // MARK: Folder Breadcrumb & Trash Banners
    
    private func folderBreadcrumbBar(folderKey: String) -> some View {
        let folderTitle = (folderKey == DocumentCenterState.unclusteredTopicKey) ? "未归簇" : folderKey
        return HStack(spacing: 8) {
            Button {
                self.state.selectSidebarLocation(.all)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text("全部文档")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(self.tokens.primaryInk.opacity(0.72))
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(self.tokens.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(self.tokens.hairline, lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            Image(systemName: "chevron.right")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.32))
            
            Image(systemName: "folder.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(self.tokens.accent)
            
            Text(folderTitle)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(self.tokens.primaryInk)
            
            Text("\(self.state.displayedItems.count) 篇")
                .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                .foregroundStyle(self.tokens.primaryInk.opacity(0.48))
            
            Spacer()
        }
        .padding(.horizontal, 22)
        .frame(height: 38)
        .background(self.tokens.canvasTop.opacity(0.85))
    }
    
    
    private var trashBannerBar: some View {
        HStack {
            Text("废纸篓 · \(self.state.trashedItems.count) 篇本地快照")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(self.tokens.primaryInk.opacity(0.66))
            
            Spacer()
            
            DocumentCenterSecondaryButton(
                title: "清空废纸篓",
                symbolName: "trash",
                tokens: self.tokens,
                isDestructive: true,
                action: self.onEmptyTrash
            )
        }
        .padding(.horizontal, 22)
        .frame(height: 40)
        .background(self.tokens.canvasTop.opacity(0.85))
    }
    
    
    // MARK: Tactile Glass Folders Section
    
    private var foldersSection: some View {
        let accentHex = StudioPaletteManager.shared.triad().accentHex
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("文件夹")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.76))
                
                Text("\(self.state.sidebarTopicFolders.count)")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.44))
                
                Spacer()
                
                Button(self.isFoldersSectionCollapsed ? "展开" : "收起") {
                    withAnimation(CotMotion.resolve(CotMotion.snappy)) {
                        self.isFoldersSectionCollapsed.toggle()
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.55))
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            
            if !self.isFoldersSectionCollapsed {
                LazyVGrid(columns: Self.folderColumns, alignment: .leading, spacing: 18) {
                    ForEach(Array(self.state.sidebarTopicFolders.enumerated()), id: \.element.id) { idx, folder in
                        let topItems = self.state.items
                            .filter { $0.effectiveTopic == folder.name }
                            .sorted { $0.updatedAt > $1.updatedAt }
                            .prefix(4)
                        let sheets: [GlassFolderSheetItem] = topItems.map { doc in
                            GlassFolderSheetItem(
                                id: doc.id,
                                title: doc.effectiveTitle,
                                meta: doc.compactCharCount,
                                accentHex: accentHex
                            )
                        }
                        
                        GlassFolderCardView(
                            title: folder.name,
                            count: folder.count,
                            theme: GlassFolderTheme.rotatingTheme(forIndex: idx),
                            sheets: sheets,
                            isSelected: false,
                            onSelect: {
                                self.state.selectSidebarLocation(.topicFolder(folder.name))
                            },
                            onAdd: {
                                self.onCreateInFolder(folder.name)
                            },
                            onOpenAll: {
                                self.onOpenAllInFolder(folder.name)
                            }
                        )
                    }
                }
            }
        }
    }
    
    
    // MARK: Paper Sheet Thumbnail Grid Section
    
    private func documentsSection(showHeader: Bool) -> some View {
        let topicNames = self.state.sidebarTopicFolders.map(\.name)
        return VStack(alignment: .leading, spacing: 14) {
            if showHeader {
                HStack(spacing: 8) {
                    Text("全部纸张")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.76))
                    
                    Text("\(self.state.displayedItems.count)")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.44))
                    
                    Spacer()
                }
            }
            
            LazyVGrid(columns: Self.documentColumns, alignment: .leading, spacing: 24) {
                ForEach(self.state.displayedItems) { item in
                    let isSelected = (self.state.selectedID == item.id)
                    let hit = self.state.ftsHitsByID[item.id]
                    let snapshot = self.previewStore.snapshot(for: item)
                    let cacheKey = DocumentThumbnailPreviewStore.cacheKey(for: item)
                    
                    DocumentPaperThumbnailCard(
                        item: item,
                        snapshot: snapshot,
                        searchHit: self.state.searchText.isEmpty ? nil : hit,
                        isSelected: isSelected,
                        availableTopics: topicNames,
                        tokens: self.tokens,
                        isDark: self.isDark,
                        rootCoordinateSpaceName: self.rootCoordinateSpaceName,
                        onAnchorFrameChange: { rect in
                            if isSelected {
                                self.onSelectedCardAnchorChange(rect)
                            }
                        },
                        onSelect: { self.onSelectID(item.id) },
                        onQuickLook: { rect in self.onQuickLookID(item.id, rect) },
                        onOpen: {
                            if item.isTrashed {
                                self.onRestoreTrashID(item.id)
                            } else {
                                self.onOpenID(item.id)
                            }
                        },
                        onTogglePin: { self.onTogglePinID(item.id) },
                        onAssignTopic: { topic in self.onAssignTopicID(item.id, topic) },
                        onArchiveOrRestore: { self.onArchiveOrRestoreID(item.id) },
                        onRename: { self.onRenameID(item.id) },
                        onTrash: { self.onTrashID(item.id) },
                        onRestoreTrash: { self.onRestoreTrashID(item.id) },
                        onPermanentlyDelete: { self.onPermanentlyDeleteID(item.id) }
                    )
                    .task(id: cacheKey) {
                        let liveText = self.state.liveDocument(for: item.id)?.textStorage.string
                        self.previewStore.ensureLoaded(for: item, liveText: liveText)
                    }
                }
            }
        }
    }
    
    
    private var emptyGalleryView: some View {
        let hasFilter = !self.state.searchText.isEmpty
            || self.state.activeSidebarLocation != .all
        let title: String = switch self.state.activeSidebarLocation {
            case .trash: "废纸篓为空"
            case .archived: "暂无归档文档"
            case .openNow: "当前没有打开中的文档"
            case .pinned: "暂无置顶文档"
            default: self.state.searchText.isEmpty ? "暂无文档" : "无匹配文档"
        }
        
        return VStack(spacing: 10) {
            Spacer()
            Text(title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.46))
            
            if hasFilter && self.state.activeSidebarLocation != .trash {
                DocumentCenterSecondaryButton(title: "查看全部文档", tokens: self.tokens) {
                    self.state.selectSidebarLocation(.all)
                    self.state.resetFacets()
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


// MARK: - Physical A-Series Paper Thumbnail Card

private struct DocumentPaperThumbnailCard: View {
    
    let item: DocumentCenterState.ManagedDocumentItem
    let snapshot: DocumentThumbnailSnapshot
    let searchHit: DocumentFTSSearchHit?
    let isSelected: Bool
    let availableTopics: [String]
    let tokens: StudioColorTokens
    let isDark: Bool
    let rootCoordinateSpaceName: String
    let onAnchorFrameChange: (CGRect) -> Void
    let onSelect: () -> Void
    let onQuickLook: (CGRect?) -> Void
    let onOpen: () -> Void
    let onTogglePin: () -> Void
    let onAssignTopic: (String) -> Void
    let onArchiveOrRestore: () -> Void
    let onRename: () -> Void
    let onTrash: () -> Void
    let onRestoreTrash: () -> Void
    let onPermanentlyDelete: () -> Void
    
    @State private var isHovered = false
    @State private var cardAnchorRect: CGRect?
    
    private static let sheetWidth: CGFloat = 138
    private static let sheetHeight: CGFloat = 184
    private static let dogEarFold: CGFloat = 16
    
    
    var body: some View {
        let isBundle = self.item.provenanceRefs.count >= 2
        
        VStack(spacing: 9) {
            ZStack {
                if isBundle {
                    self.backingBundleSheets
                }
                
                self.primaryPaperSheet
                    .background(
                        GeometryReader { proxy in
                            let rect = proxy.frame(in: .named(self.rootCoordinateSpaceName))
                            Color.clear
                                .onAppear {
                                    self.cardAnchorRect = rect
                                    if self.isSelected {
                                        self.onAnchorFrameChange(rect)
                                    }
                                }
                                .onChange(of: rect) { _, nextRect in
                                    self.cardAnchorRect = nextRect
                                    if self.isSelected {
                                        self.onAnchorFrameChange(nextRect)
                                    }
                                }
                                .onChange(of: self.isSelected) { _, selected in
                                    if selected {
                                        self.onAnchorFrameChange(rect)
                                    }
                                }
                        }
                    )
            }
            .frame(width: Self.sheetWidth + 12, height: Self.sheetHeight + 8)
            
            self.finderCaptionBlock
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .overlay(
            InstantCardClickOverlay(
                item: self.item,
                availableTopics: self.availableTopics,
                onSingleClick: self.onSelect,
                onDoubleClick: self.onOpen,
                onQuickLook: { self.onQuickLook(self.cardAnchorRect) },
                onTogglePin: self.onTogglePin,
                onAssignTopic: self.onAssignTopic,
                onArchiveOrRestore: self.onArchiveOrRestore,
                onRename: self.onRename,
                onTrash: self.onTrash,
                onRestoreTrash: self.onRestoreTrash,
                onPermanentlyDelete: self.onPermanentlyDelete
            )
        )
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
    
    
    // MARK: Multi-Sheet Stack Silhouette for Transclusion Bundles
    
    private var backingBundleSheets: some View {
        let paperBack = self.isDark
            ? Color(red: 0.145, green: 0.153, blue: 0.170)
            : Color(red: 0.985, green: 0.986, blue: 0.990)
        let border = self.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
        
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(paperBack)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(border, lineWidth: 0.6)
                )
                .frame(width: Self.sheetWidth - 4, height: Self.sheetHeight - 4)
                .rotationEffect(.degrees(-2.6))
                .offset(x: -3.5, y: -2)
            
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(paperBack)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(border, lineWidth: 0.6)
                )
                .frame(width: Self.sheetWidth - 2, height: Self.sheetHeight - 2)
                .rotationEffect(.degrees(2.1))
                .offset(x: 3.5, y: -1)
        }
    }
    
    
    // MARK: Primary Paper Sheet Surface & Micro-Typeset Content
    
    private var primaryPaperSheet: some View {
        let paperFill = self.isDark
            ? Color(red: 0.153, green: 0.161, blue: 0.180)
            : Color.white
        let neutralStroke: Color = self.isHovered
            ? self.tokens.hairlineStrong
            : (self.isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.10))
        let fold: CGFloat = self.item.isDiskFile ? Self.dogEarFold : 0
        let sheetShape = DocumentPaperSheetShape(cornerRadius: 8, dogEarFold: fold)
        
        return ZStack(alignment: .topTrailing) {
            ZStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    self.sheetTopStatusRule
                    self.microTypesetLines(paperFill: paperFill)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.top, 9)
                .padding(.bottom, 8)
                .frame(width: Self.sheetWidth, height: Self.sheetHeight, alignment: .topLeading)
                
                LinearGradient(
                    colors: [paperFill.opacity(0), paperFill.opacity(0.92), paperFill],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 22)
                .allowsHitTesting(false)
            }
            .background(sheetShape.fill(paperFill))
            .clipShape(sheetShape)
            .overlay(
                sheetShape.stroke(neutralStroke, lineWidth: self.isHovered ? 0.95 : 0.65)
            )
            .shadow(
                color: Color.black.opacity(self.isDark ? 0.42 : 0.085),
                radius: 7,
                y: 3.5
            )
            .shadow(
                color: Color.black.opacity(self.isDark ? 0.24 : 0.045),
                radius: 1.5,
                y: 1
            )
            
            if self.item.isDiskFile {
                DocumentDogEarFlap(foldSize: Self.dogEarFold, isDark: self.isDark)
            }
            
            if self.isSelected {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(self.tokens.accent, lineWidth: 2.0)
                    .frame(width: Self.sheetWidth + 8, height: Self.sheetHeight + 8)
                    .offset(x: 4, y: -4)
                    .allowsHitTesting(false)
            }
        }
    }
    
    
    private var sheetTopStatusRule: some View {
        HStack(spacing: 4) {
            if let badge = self.item.fileExtensionBadge {
                Text(badge)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.50))
            } else {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(self.tokens.primaryInk.opacity(0.16))
                    .frame(width: 24, height: 2)
            }
            
            Spacer(minLength: 4)
            
            if self.item.isDirty {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 5.5, height: 5.5)
            } else if self.item.isOpenNow {
                Circle()
                    .fill(self.tokens.accent)
                    .frame(width: 5.5, height: 5.5)
            }
            
            if self.item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(self.tokens.accent)
                    .padding(.trailing, self.item.isDiskFile ? 12 : 0)
            }
        }
        .frame(height: 12)
    }
    
    
    @ViewBuilder
    private func microTypesetLines(paperFill: Color) -> some View {
        if let hitSnippet = self.searchHit?.snippet, !hitSnippet.isEmpty {
            Text(hitSnippet)
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.76))
                .lineSpacing(2.5)
                .lineLimit(8)
                .multilineTextAlignment(.leading)
        } else if self.snapshot.lines.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<4, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(self.tokens.primaryInk.opacity(0.08))
                        .frame(width: idx == 3 ? 64 : 108, height: 4)
                }
            }
            .padding(.top, 4)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(self.snapshot.lines) { line in
                    self.microLineView(line)
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func microLineView(_ line: DocumentThumbnailLine) -> some View {
        switch line.kind {
            case .heading:
                Text(line.text)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.88))
                    .lineLimit(1)
            case .subheading:
                Text(line.text)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.80))
                    .lineLimit(1)
            case .codeOrTree:
                Text(line.text)
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.72))
                    .lineLimit(1)
            case .bullet:
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("•")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.42))
                    Text(line.text)
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.72))
                        .lineLimit(1)
                }
            case .quote:
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(self.tokens.primaryInk.opacity(0.24))
                        .frame(width: 2, height: 10)
                    Text(line.text)
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.60))
                        .lineLimit(1)
                }
            case .rule:
                Rectangle()
                    .fill(self.tokens.primaryInk.opacity(0.10))
                    .frame(height: 0.6)
                    .padding(.vertical, 2)
            case .prose:
                Text(line.text)
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.70))
                    .lineSpacing(1.5)
                    .lineLimit(2)
        }
    }
    
    
    // MARK: Finder-Style Label & Disambiguated Metadata Below Paper Sheet
    
    private var finderCaptionBlock: some View {
        let subtitleText: String = {
            if let searchHit = self.searchHit {
                return "命中 \(searchHit.totalHits) 处 · \(self.item.relativeTimeText)"
            }
            if let disambig = self.item.disambiguationTag, !disambig.isEmpty {
                return "\(disambig) · \(self.item.compactCharCount)"
            }
            if self.item.isDiskFile {
                return "\(self.item.parentFolderName) · \(self.item.relativeTimeText)"
            }
            return "\(self.item.relativeTimeText) · \(self.item.compactCharCount)"
        }()
        
        return VStack(spacing: 2.5) {
            Text(self.item.effectiveTitle)
                .font(.system(size: 12.5, weight: self.isSelected ? .semibold : .medium))
                .foregroundStyle(self.isSelected ? self.tokens.onAccentInk : self.tokens.primaryInk.opacity(0.92))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(self.isSelected ? self.tokens.accent : Color.clear)
                )
            
            Text(subtitleText)
                .font(.system(size: 10.5, weight: .regular, design: .rounded).monospacedDigit())
                .foregroundStyle(self.searchHit != nil ? self.tokens.accentText : self.tokens.primaryInk.opacity(0.46))
                .lineLimit(1)
        }
        .frame(maxWidth: 164)
    }
}


// MARK: - Folded Dog-Ear Paper Geometry (Disk File Materiality)

private struct DocumentPaperSheetShape: Shape {
    
    let cornerRadius: CGFloat
    let dogEarFold: CGFloat
    
    func path(in rect: CGRect) -> Path {
        guard self.dogEarFold > 0 else {
            return RoundedRectangle(cornerRadius: self.cornerRadius, style: .continuous).path(in: rect)
        }
        let r = min(self.cornerRadius, 10)
        let f = min(self.dogEarFold, rect.width * 0.3)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + f))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}


private struct DocumentDogEarFlap: View {
    
    let foldSize: CGFloat
    let isDark: Bool
    
    var body: some View {
        Canvas { context, size in
            var flap = Path()
            flap.move(to: CGPoint(x: 0, y: 0))
            flap.addLine(to: CGPoint(x: 0, y: size.height - 3))
            flap.addQuadCurve(
                to: CGPoint(x: 3, y: size.height),
                control: CGPoint(x: 0, y: size.height)
            )
            flap.addLine(to: CGPoint(x: size.width, y: size.height))
            flap.closeSubpath()
            
            let fill = self.isDark
                ? Color(red: 0.21, green: 0.22, blue: 0.25)
                : Color(red: 0.925, green: 0.930, blue: 0.940)
            let crease = self.isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.14)
            context.fill(flap, with: .color(fill))
            context.stroke(flap, with: .color(crease), lineWidth: 0.6)
        }
        .frame(width: self.foldSize, height: self.foldSize)
        .shadow(color: Color.black.opacity(self.isDark ? 0.30 : 0.08), radius: 1.5, x: -0.5, y: 1)
        .allowsHitTesting(false)
    }
}


// MARK: - Zero-Delay AppKit Single-Click / Double-Click / Context-Menu Overlay

private struct InstantCardClickOverlay: NSViewRepresentable {
    
    let item: DocumentCenterState.ManagedDocumentItem
    let availableTopics: [String]
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onQuickLook: () -> Void
    let onTogglePin: () -> Void
    let onAssignTopic: (String) -> Void
    let onArchiveOrRestore: () -> Void
    let onRename: () -> Void
    let onTrash: () -> Void
    let onRestoreTrash: () -> Void
    let onPermanentlyDelete: () -> Void
    
    func makeNSView(context: Context) -> InstantCardClickNSView {
        let view = InstantCardClickNSView()
        self.applyCallbacks(to: view)
        return view
    }
    
    func updateNSView(_ nsView: InstantCardClickNSView, context: Context) {
        self.applyCallbacks(to: nsView)
    }
    
    private func applyCallbacks(to view: InstantCardClickNSView) {
        view.item = self.item
        view.availableTopics = self.availableTopics
        view.onSingleClick = self.onSingleClick
        view.onDoubleClick = self.onDoubleClick
        view.onQuickLook = self.onQuickLook
        view.onTogglePin = self.onTogglePin
        view.onAssignTopic = self.onAssignTopic
        view.onArchiveOrRestore = self.onArchiveOrRestore
        view.onRename = self.onRename
        view.onTrash = self.onTrash
        view.onRestoreTrash = self.onRestoreTrash
        view.onPermanentlyDelete = self.onPermanentlyDelete
    }
}


private final class InstantCardClickNSView: NSView {
    
    var item: DocumentCenterState.ManagedDocumentItem?
    var availableTopics: [String] = []
    var onSingleClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onQuickLook: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onAssignTopic: ((String) -> Void)?
    var onArchiveOrRestore: (() -> Void)?
    var onRename: (() -> Void)?
    var onTrash: (() -> Void)?
    var onRestoreTrash: (() -> Void)?
    var onPermanentlyDelete: (() -> Void)?
    
    override func resetCursorRects() {
        self.addCursorRect(self.bounds, cursor: .pointingHand)
    }
    
    override func mouseDown(with event: NSEvent) {
        self.onSingleClick?()
        if event.clickCount >= 2 {
            self.onDoubleClick?()
        }
    }
    
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let item = self.item else { return nil }
        self.onSingleClick?()
        let menu = NSMenu()
        menu.autoenablesItems = false
        
        if item.isTrashed {
            menu.addItem(self.actionItem("恢复", action: #selector(ctxRestoreTrash)))
            menu.addItem(.separator())
            menu.addItem(self.actionItem("彻底删除", action: #selector(ctxPermDelete)))
            return menu
        }
        
        menu.addItem(self.actionItem("在编辑器打开", action: #selector(ctxOpen)))
        menu.addItem(self.actionItem("快速预览", action: #selector(ctxQuickLook)))
        menu.addItem(.separator())
        
        if item.isArchived {
            menu.addItem(self.actionItem("移出归档", action: #selector(ctxArchiveToggle)))
        } else {
            menu.addItem(self.actionItem(item.isPinned ? "取消置顶" : "置顶", action: #selector(ctxTogglePin)))
            menu.addItem(self.buildFolderSubmenu(for: item))
            menu.addItem(self.actionItem("重命名", action: #selector(ctxRename)))
            menu.addItem(self.actionItem("归档", action: #selector(ctxArchiveToggle)))
        }
        
        menu.addItem(.separator())
        menu.addItem(self.actionItem("移入废纸篓", action: #selector(ctxTrash)))
        return menu
    }
    
    private func buildFolderSubmenu(for item: DocumentCenterState.ManagedDocumentItem) -> NSMenuItem {
        let parent = NSMenuItem(title: "移入文件夹", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "移入文件夹")
        sub.autoenablesItems = false
        let defaults = ["项目方案", "代码开发", "技术笔记", "评测分析", "数据分析", "会议纪要", "工作清单"]
        var merged = self.availableTopics
        for d in defaults where !merged.contains(d) {
            merged.append(d)
        }
        for topic in merged.prefix(14) {
            let mi = NSMenuItem(title: topic, action: #selector(ctxAssignTopic(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = topic
            mi.state = (item.effectiveTopic == topic) ? .on : .off
            sub.addItem(mi)
        }
        if !item.effectiveTopic.isEmpty {
            sub.addItem(.separator())
            let clear = NSMenuItem(title: "移出文件夹", action: #selector(ctxAssignTopic(_:)), keyEquivalent: "")
            clear.target = self
            clear.representedObject = ""
            sub.addItem(clear)
        }
        parent.submenu = sub
        return parent
    }
    
    private func actionItem(_ title: String, action: Selector) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
        mi.target = self
        return mi
    }
    
    @objc private func ctxOpen() { self.onDoubleClick?() }
    @objc private func ctxQuickLook() { self.onQuickLook?() }
    @objc private func ctxTogglePin() { self.onTogglePin?() }
    @objc private func ctxRename() { self.onRename?() }
    @objc private func ctxArchiveToggle() { self.onArchiveOrRestore?() }
    @objc private func ctxTrash() { self.onTrash?() }
    @objc private func ctxRestoreTrash() { self.onRestoreTrash?() }
    @objc private func ctxPermDelete() { self.onPermanentlyDelete?() }
    @objc private func ctxAssignTopic(_ sender: NSMenuItem) {
        if let topic = sender.representedObject as? String {
            self.onAssignTopic?(topic)
        }
    }
}
