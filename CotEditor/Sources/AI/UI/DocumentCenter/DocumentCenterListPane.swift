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

/// Virtualized Document List Stage used in both:
/// - **Finder Multi-Column Table Mode** (`layoutStyle == .finderColumns`)
/// - **Split-Reader Compact Master List Mode** (`layoutStyle == .compactMaster`)
/// Filter navigation lives cleanly in `DocumentCenterSidebarView`, keeping zero filter-chip clutter here.
struct DocumentCenterListPane: View {
    
    @Bindable var state: DocumentCenterState
    var layoutStyle: VirtualizedDocumentTableView.LayoutStyle = .compactMaster
    let tokens: StudioColorTokens
    let isDark: Bool
    let onSelectID: (String) -> Void
    let onOpenID: (String) -> Void
    var onQuickLookID: ((String) -> Void)? = nil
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
        let topicNames = self.state.sidebarTopicFolders.map(\.name)
        
        VStack(spacing: 0) {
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
                    layoutStyle: self.layoutStyle,
                    isDark: self.isDark,
                    onSelect: self.onSelectID,
                    onOpen: self.onOpenID,
                    onQuickLook: self.onQuickLookID,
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
        .background(self.layoutStyle == .finderColumns ? self.tokens.canvasBottom : self.tokens.canvasTop)
    }
    
    
    private var trashHeaderBar: some View {
        HStack {
            Text("废纸篓 · \(self.state.trashedItems.count) 篇")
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
        .frame(height: 34)
        .background(self.tokens.canvasTop)
    }
    
    
    private var emptyStateView: some View {
        let hasFilter = !self.state.searchText.isEmpty
            || self.state.activeSidebarLocation != .all
        let message: String = switch self.state.statusFacet {
            case .trash: "废纸篓为空"
            case .archived: hasFilter ? "无匹配归档" : "暂无归档文档"
            case .openNow: "当前没有打开中的文档"
            case .pinned: "暂无置顶文档"
            case .active: hasFilter ? "无匹配文档" : "暂无文档"
        }
        
        return VStack(spacing: 8) {
            Spacer()
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.46))
            
            if hasFilter && self.state.statusFacet != .trash {
                Button("查看全部文档") {
                    self.state.selectSidebarLocation(.all)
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
