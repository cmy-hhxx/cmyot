//
//  DocumentCenterListPane.swift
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

import SwiftUI

/// Left master list of the Document Center following Progressive Disclosure:
/// - Default Focus scope separates Evergreen Core Docs (Working Set) from collapsible Triage Inbox.
/// - Archive and Trash scopes present flat chronological lists.
/// - Active search surfaces ranked matches across both Working Set and Cold Archive.
struct DocumentCenterListPane: View {
    
    @Bindable var state: DocumentCenterState
    let maxCanonicalBudget: Int
    @Binding var isInboxExpanded: Bool
    let tokens: StudioColorTokens
    let onSelect: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onOpen: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onPromote: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onDemoteToInbox: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onArchive: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onRestoreArchived: (DocumentCenterState.ManagedDocumentItem, DocumentLifecycleStage) -> Void
    let onRename: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onTrash: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onRestoreTrash: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onPermanentlyDelete: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onEmptyTrash: () -> Void
    let onStartCompaction: () -> Void
    
    
    var body: some View {
        let hasQuery = !self.state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        
        VStack(spacing: 0) {
            if hasQuery {
                self.searchResultsList
            } else {
                switch self.state.sidebarFilter {
                    case .archived:
                        self.archivedList
                    case .trash:
                        self.trashList
                    default:
                        self.focusWorkspaceList
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(self.tokens.canvasTop)
    }
    
    
    // MARK: Working Set (Core Docs + Triage Inbox)
    
    private var focusWorkspaceList: some View {
        let canonical = self.state.canonicalItems
        let inbox = self.state.inboxItems
        
        return ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 14) {
                self.coreSection(items: canonical, hasInbox: !inbox.isEmpty)
                
                if !inbox.isEmpty {
                    self.inboxSection(items: inbox)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
    }
    
    
    private func coreSection(
        items: [DocumentCenterState.ManagedDocumentItem],
        hasInbox: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("核心文档")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                
                Text("\(items.count)/\(self.maxCanonicalBudget)")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.46))
                
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 6)
            
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(hasInbox ? "尚未提炼核心文档" : "暂无文档")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.55))
                    
                    if hasInbox {
                        Button {
                            self.onStartCompaction()
                        } label: {
                            Text("收敛待整理草稿")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(self.tokens.accentText)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(self.tokens.positivePillBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ForEach(items) { item in
                    DocumentCoreCardRow(
                        item: item,
                        isSelected: self.state.selectedID == item.id,
                        tokens: self.tokens,
                        onSelect: { self.onSelect(item) },
                        onOpen: { self.onOpen(item) }
                    )
                    .contextMenu {
                        self.activeContextMenu(for: item)
                    }
                }
            }
        }
    }
    
    
    private func inboxSection(items: [DocumentCenterState.ManagedDocumentItem]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(CotMotion.resolve(CotMotion.micro)) {
                        self.isInboxExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: self.isInboxExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
                            .frame(width: 12)
                        
                        Text("待整理")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                        
                        Text("\(items.count)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(self.tokens.accentText)
                            .padding(.horizontal, 6)
                            .frame(height: 17)
                            .background(self.tokens.positivePillBg, in: Capsule())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                
                Spacer(minLength: 4)
                
                Button {
                    self.onStartCompaction()
                } label: {
                    Text("整理收敛")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(self.tokens.accentText)
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)
            
            if self.isInboxExpanded {
                ForEach(items) { item in
                    DocumentCompactRow(
                        item: item,
                        subtitle: nil,
                        isSelected: self.state.selectedID == item.id,
                        tokens: self.tokens,
                        onSelect: { self.onSelect(item) },
                        onOpen: { self.onOpen(item) }
                    )
                    .contextMenu {
                        self.activeContextMenu(for: item)
                    }
                }
            }
        }
    }
    
    
    // MARK: Archive, Trash & Search Lists
    
    private var archivedList: some View {
        let items = self.state.archivedItems
        return Group {
            if items.isEmpty {
                self.emptyLabel("暂无归档文档")
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            let absorbedTitle = self.state.canonicalTitle(forCompactedIntoID: item.compactedIntoID)
                            let tag = absorbedTitle.map { "已并入 · \($0)" }
                            DocumentCompactRow(
                                item: item,
                                subtitle: tag,
                                isSelected: self.state.selectedID == item.id,
                                tokens: self.tokens,
                                onSelect: { self.onSelect(item) },
                                onOpen: { self.onOpen(item) }
                            )
                            .contextMenu {
                                Button("打开") { self.onOpen(item) }
                                Divider()
                                Button("恢复为核心文档") { self.onRestoreArchived(item, .canonical) }
                                Button("移回待整理") { self.onRestoreArchived(item, .inbox) }
                                Divider()
                                Button("移入废纸篓", role: .destructive) { self.onTrash(item) }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
    }
    
    
    private var trashList: some View {
        let items = self.state.trashedItems
        return VStack(spacing: 0) {
            if !items.isEmpty {
                HStack {
                    Text("废纸篓 \(items.count)")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                    Spacer()
                    Button("清空") { self.onEmptyTrash() }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.red)
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                }
                .padding(.horizontal, 16)
                .frame(height: 36)
                Rectangle().fill(self.tokens.hairline).frame(height: 1)
            }
            
            if items.isEmpty {
                self.emptyLabel("废纸篓为空")
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            DocumentCompactRow(
                                item: item,
                                subtitle: nil,
                                isSelected: self.state.selectedID == item.id,
                                tokens: self.tokens,
                                onSelect: { self.onSelect(item) },
                                onOpen: { self.onRestoreTrash(item) }
                            )
                            .contextMenu {
                                Button("恢复") { self.onRestoreTrash(item) }
                                Divider()
                                Button("彻底删除", role: .destructive) { self.onPermanentlyDelete(item) }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
    }
    
    
    private var searchResultsList: some View {
        let hits = self.state.searchHits
        let poolByID = Dictionary(
            uniqueKeysWithValues: (self.state.items + self.state.archivedItems + self.state.trashedItems).map { ($0.id, $0) }
        )
        return Group {
            if hits.isEmpty {
                self.emptyLabel("无匹配文档")
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 5) {
                        ForEach(hits) { hit in
                            if let item = poolByID[hit.id] {
                                DocumentSearchHitRow(
                                    hit: hit,
                                    isSelected: self.state.selectedID == hit.id,
                                    tokens: self.tokens,
                                    onSelect: { self.onSelect(item) },
                                    onOpen: { self.onOpen(item) }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
    }
    
    
    private func emptyLabel(_ title: String) -> some View {
        VStack {
            Spacer()
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.48))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    
    @ViewBuilder
    private func activeContextMenu(for item: DocumentCenterState.ManagedDocumentItem) -> some View {
        Button("在编辑器打开") { self.onOpen(item) }
        Divider()
        if item.isCanonical {
            Button("移回待整理") { self.onDemoteToInbox(item) }
        } else {
            Button("设为核心文档") { self.onPromote(item) }
        }
        Button("归档") { self.onArchive(item) }
        Button("重命名") { self.onRename(item) }
        Divider()
        Button("移入废纸篓", role: .destructive) { self.onTrash(item) }
    }
}


// MARK: - Quiet Editorial Row Views

private struct DocumentCoreCardRow: View {
    
    let item: DocumentCenterState.ManagedDocumentItem
    let isSelected: Bool
    let tokens: StudioColorTokens
    let onSelect: () -> Void
    let onOpen: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        let fill: Color = if self.isSelected {
            self.tokens.insetHover
        } else if self.isHovered {
            self.tokens.inset
        } else {
            self.tokens.card
        }
        let border: Color = if self.isSelected {
            self.tokens.hairlineStrong
        } else if self.isHovered {
            self.tokens.hairlineStrong
        } else {
            self.tokens.hairline
        }
        
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(self.item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk)
                    .lineLimit(1)
                
                Spacer(minLength: 4)
                
                if self.item.isDirty {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                } else if self.item.isOpenNow {
                    Circle()
                        .fill(self.tokens.accent)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            
            let snippet = self.item.focusSnippet
            if !snippet.isEmpty {
                Text(snippet)
                    .font(.system(size: 12))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.64))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            HStack(spacing: 6) {
                Text("\(self.item.relativeTimeText) · \(self.item.compactCharCount)")
                    .font(.system(size: 10.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.46))
                
                if !self.item.provenanceRefs.isEmpty {
                    Text("整合自 \(self.item.provenanceRefs.count) 篇")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.56))
                        .padding(.horizontal, 6)
                        .frame(height: 17)
                        .background(self.tokens.inset, in: Capsule())
                }
                
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(border, lineWidth: self.isSelected ? 1.0 : 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in
            if hovering != self.isHovered { self.isHovered = hovering }
        }
        .onTapGesture(count: 2) {
            self.onSelect()
            self.onOpen()
        }
        .onTapGesture(count: 1) {
            self.onSelect()
        }
        .pointerStyle(.link)
    }
}


private struct DocumentCompactRow: View {
    
    let item: DocumentCenterState.ManagedDocumentItem
    let subtitle: String?
    let isSelected: Bool
    let tokens: StudioColorTokens
    let onSelect: () -> Void
    let onOpen: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        let bg: Color = if self.isSelected {
            self.tokens.insetHover
        } else if self.isHovered {
            self.tokens.inset
        } else {
            Color.clear
        }
        
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(self.item.title)
                    .font(.system(size: 12.5, weight: self.isSelected ? .semibold : .regular))
                    .foregroundStyle(self.tokens.primaryInk.opacity(self.isSelected ? 1.0 : 0.84))
                    .lineLimit(1)
                
                Spacer(minLength: 6)
                
                Text(self.item.relativeTimeText)
                    .font(.system(size: 10.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.42))
            }
            
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.50))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bg))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(self.isSelected ? self.tokens.hairlineStrong : Color.clear, lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            if hovering != self.isHovered { self.isHovered = hovering }
        }
        .onTapGesture(count: 2) {
            self.onSelect()
            self.onOpen()
        }
        .onTapGesture(count: 1) {
            self.onSelect()
        }
        .pointerStyle(.link)
    }
}


private struct DocumentSearchHitRow: View {
    
    let hit: StarMapSearchHit
    let isSelected: Bool
    let tokens: StudioColorTokens
    let onSelect: () -> Void
    let onOpen: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        let bg: Color = self.isSelected ? self.tokens.insetHover : (self.isHovered ? self.tokens.inset : Color.clear)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(self.hit.title)
                    .font(.system(size: 12.5, weight: self.isSelected ? .semibold : .medium))
                    .foregroundStyle(self.tokens.primaryInk)
                    .lineLimit(1)
                
                Spacer(minLength: 4)
                
                Text(self.hit.categoryLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.58))
                    .padding(.horizontal, 6)
                    .frame(height: 17)
                    .background(self.tokens.inset, in: Capsule())
                
                Text("\(self.hit.totalHits) 处")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.accentText)
            }
            
            if let snippet = self.hit.snippet, !snippet.isEmpty {
                Text(snippet)
                    .font(.system(size: 12))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(bg))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(self.isSelected ? self.tokens.hairlineStrong : Color.clear, lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            if hovering != self.isHovered { self.isHovered = hovering }
        }
        .onTapGesture(count: 2) {
            self.onSelect()
            self.onOpen()
        }
        .onTapGesture(count: 1) {
            self.onSelect()
        }
        .pointerStyle(.link)
    }
}
