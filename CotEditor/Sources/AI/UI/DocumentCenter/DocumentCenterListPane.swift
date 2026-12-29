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

/// Left master pane of the Information Triage Workbench:
/// - Orthogonal **Faceted Classification** controls (Status × Origin × Topic Cluster with live query-preview counts).
/// - AppKit `NSTableView` **List Virtualization** with **`0ms` single-click selection** and high **Information Scent** rows.
struct DocumentCenterListPane: View {
    
    @Bindable var state: DocumentCenterState
    let tokens: StudioColorTokens
    let isDark: Bool
    let onSelectID: (String) -> Void
    let onOpenID: (String) -> Void
    let onTogglePinID: (String) -> Void
    let onAssignTopicID: (String, String) -> Void
    let onArchiveOrRestoreID: (String) -> Void
    let onRenameID: (String) -> Void
    let onTrashID: (String) -> Void
    let onRestoreTrashID: (String) -> Void
    let onPermanentlyDeleteID: (String) -> Void
    let onEmptyTrash: () -> Void
    
    
    var body: some View {
        let rows = self.state.virtualizedRows
        let topicNames = self.state.topicFacetOptions.map(\.name)
        
        VStack(spacing: 0) {
            self.facetFilterBar
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            
            if self.state.statusFacet == .trash && !self.state.trashedItems.isEmpty {
                self.trashHeaderBar
                Rectangle().fill(self.tokens.hairline).frame(height: 1)
            }
            
            if rows.isEmpty {
                self.emptyStateView
            } else {
                VirtualizedDocumentTableView(
                    rows: rows,
                    selectedID: self.state.selectedID,
                    availableTopics: topicNames,
                    isDark: self.isDark,
                    onSelect: self.onSelectID,
                    onOpen: self.onOpenID,
                    onTogglePin: self.onTogglePinID,
                    onAssignTopic: self.onAssignTopicID,
                    onArchiveOrRestore: self.onArchiveOrRestoreID,
                    onRename: self.onRenameID,
                    onTrash: self.onTrashID,
                    onRestoreTrash: self.onRestoreTrashID,
                    onPermanentlyDelete: self.onPermanentlyDeleteID
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
        .background(self.tokens.canvasTop)
    }
    
    
    // MARK: Orthogonal Faceted Classification Strip
    
    private var facetFilterBar: some View {
        VStack(alignment: .leading, spacing: 7) {
            self.statusFacetRow
            
            if self.state.statusFacet != .trash {
                self.originAndTopicFacetRow
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
    
    
    private var statusFacetRow: some View {
        HStack(spacing: 3) {
            self.statusChip(.active, count: self.state.items.count)
            self.statusChip(.openNow, count: self.state.openCount)
            self.statusChip(.pinned, count: self.state.pinnedCount)
            self.statusChip(.archived, count: self.state.archivedItems.count)
            
            if !self.state.trashedItems.isEmpty || self.state.statusFacet == .trash {
                self.statusChip(.trash, count: self.state.trashedItems.count)
            }
            
            Spacer(minLength: 0)
        }
    }
    
    
    private func statusChip(_ facet: DocumentStatusFacet, count: Int) -> some View {
        let isActive = (self.state.statusFacet == facet)
        return Button {
            self.state.selectStatusFacet(facet)
        } label: {
            HStack(spacing: 3.5) {
                Text(facet.rawValue)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 10.5, weight: isActive ? .semibold : .regular, design: .rounded).monospacedDigit())
                    .opacity(isActive ? 0.86 : 0.58)
            }
            .foregroundStyle(isActive ? self.tokens.primaryInk : self.tokens.primaryInk.opacity(0.62))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? self.tokens.card : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isActive ? self.tokens.hairlineStrong : Color.clear, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
    
    
    private var originAndTopicFacetRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(DocumentOriginFacet.allCases) { origin in
                    let isSelected = (self.state.originFacet == origin)
                    Button {
                        self.state.originFacet = origin
                    } label: {
                        Text(origin.shortLabel)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? self.tokens.primaryInk : self.tokens.primaryInk.opacity(0.58))
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isSelected ? self.tokens.card : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
            }
            .padding(2)
            .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            
            Spacer(minLength: 4)
            
            self.topicFacetMenu
        }
    }
    
    
    private var topicFacetMenu: some View {
        let activeTopic = self.state.selectedTopicFacet
        let labelText: String = if let activeTopic {
            activeTopic == DocumentCenterState.unclusteredTopicKey ? "未归簇" : activeTopic
        } else {
            "全部主题"
        }
        
        return Menu {
            Button {
                self.state.selectTopicFacet(nil)
            } label: {
                if activeTopic == nil {
                    Label("全部主题", systemImage: "checkmark")
                } else {
                    Text("全部主题")
                }
            }
            
            if !self.state.topicFacetOptions.isEmpty {
                Divider()
                ForEach(self.state.topicFacetOptions) { opt in
                    Button {
                        self.state.selectTopicFacet(opt.name)
                    } label: {
                        if activeTopic == opt.name {
                            Label("\(opt.name)（\(opt.count)）", systemImage: "checkmark")
                                .monospacedDigit()
                        } else {
                            Text("\(opt.name)（\(opt.count)）")
                                .monospacedDigit()
                        }
                    }
                }
            }
            
            if self.state.unclusteredCount > 0 {
                Divider()
                Button {
                    self.state.selectTopicFacet(DocumentCenterState.unclusteredTopicKey)
                } label: {
                    if activeTopic == DocumentCenterState.unclusteredTopicKey {
                        Label("未归簇（\(self.state.unclusteredCount)）", systemImage: "checkmark")
                            .monospacedDigit()
                    } else {
                        Text("未归簇（\(self.state.unclusteredCount)）")
                            .monospacedDigit()
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(labelText)
                    .font(.system(size: 11, weight: activeTopic != nil ? .semibold : .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .opacity(0.55)
            }
            .foregroundStyle(activeTopic != nil ? self.tokens.accentText : self.tokens.primaryInk.opacity(0.72))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                activeTopic != nil ? self.tokens.positivePillBg : self.tokens.inset,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .pointerStyle(.link)
    }
    
    
    private var trashHeaderBar: some View {
        HStack {
            Text("废纸篓 \(self.state.trashedItems.count)")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
            Spacer()
            Button("清空", action: self.onEmptyTrash)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.red)
                .buttonStyle(.plain)
                .pointerStyle(.link)
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
    }
    
    
    private var emptyStateView: some View {
        let hasFilter = !self.state.searchText.isEmpty
            || self.state.originFacet != .all
            || self.state.selectedTopicFacet != nil
        let message: String = switch self.state.statusFacet {
            case .trash: "废纸篓为空"
            case .archived: hasFilter ? "无匹配归档" : "暂无归档文档"
            case .openNow: "当前无打开标签页"
            case .pinned: "暂无置顶文档"
            case .active: hasFilter ? "无匹配文档" : "暂无文档"
        }
        
        return VStack(spacing: 8) {
            Spacer()
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.46))
            
            if hasFilter {
                Button("重置筛选") {
                    self.state.resetFacets()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(self.tokens.accentText)
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
