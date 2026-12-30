//
//  DocumentCenterSidebarView.swift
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

private struct SidebarVibrancyBackdrop: NSViewRepresentable {
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .withinWindow
        view.state = .followsWindowActiveState
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}


/// Native macOS Finder / Apple Notes-inspired two-level Source List Sidebar:
/// - Eliminates SaaS multi-row filter-chip stacking.
/// - Uses authentic `NSVisualEffectView(.sidebar)` material vibrancy and a single unified semantic accent.
struct DocumentCenterSidebarView: View {
    
    @Bindable var state: DocumentCenterState
    let tokens: StudioColorTokens
    let isDark: Bool
    
    
    var body: some View {
        let activeLocation = self.state.activeSidebarLocation
        
        ZStack {
            SidebarVibrancyBackdrop()
            
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    self.locationsSection(activeLocation: activeLocation)
                    
                    if !self.state.sidebarTopicFolders.isEmpty || self.state.sidebarUnclusteredCount > 0 {
                        self.foldersSection(activeLocation: activeLocation)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
        }
        .frame(width: 204)
    }
    
    
    private func locationsSection(activeLocation: DocumentSidebarLocation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            self.sectionTitle("位置")
            
            self.sidebarRow(
                location: .all,
                count: self.state.items.count,
                activeLocation: activeLocation
            )
            self.sidebarRow(
                location: .openNow,
                count: self.state.openCount,
                activeLocation: activeLocation
            )
            self.sidebarRow(
                location: .pinned,
                count: self.state.pinnedCount,
                activeLocation: activeLocation
            )
            self.sidebarRow(
                location: .diskFiles,
                count: self.state.diskFileCount,
                activeLocation: activeLocation
            )
            self.sidebarRow(
                location: .scratchpads,
                count: self.state.scratchpadCount,
                activeLocation: activeLocation
            )
            self.sidebarRow(
                location: .archived,
                count: self.state.archivedItems.count,
                activeLocation: activeLocation
            )
            
            if !self.state.trashedItems.isEmpty || activeLocation == .trash {
                self.sidebarRow(
                    location: .trash,
                    count: self.state.trashedItems.count,
                    activeLocation: activeLocation
                )
            }
        }
    }
    
    
    private func foldersSection(activeLocation: DocumentSidebarLocation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            self.sectionTitle("文件夹")
            
            ForEach(self.state.sidebarTopicFolders) { folder in
                self.sidebarRow(
                    location: .topicFolder(folder.name),
                    count: folder.count,
                    activeLocation: activeLocation
                )
            }
            
            if self.state.sidebarUnclusteredCount > 0 {
                self.sidebarRow(
                    location: .topicFolder(DocumentCenterState.unclusteredTopicKey),
                    count: self.state.sidebarUnclusteredCount,
                    activeLocation: activeLocation
                )
            }
        }
    }
    
    
    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
            .padding(.horizontal, 8)
            .padding(.bottom, 3)
    }
    
    
    private func sidebarRow(
        location: DocumentSidebarLocation,
        count: Int,
        activeLocation: DocumentSidebarLocation
    ) -> some View {
        DocumentCenterSidebarRowButton(
            location: location,
            count: count,
            isSelected: activeLocation == location,
            tokens: self.tokens,
            isDark: self.isDark
        ) {
            self.state.selectSidebarLocation(location)
        }
    }
}


private struct DocumentCenterSidebarRowButton: View {
    
    let location: DocumentSidebarLocation
    let count: Int
    let isSelected: Bool
    let tokens: StudioColorTokens
    let isDark: Bool
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        let rowFill: Color = if self.isSelected {
            self.isDark ? Color.white.opacity(0.115) : Color.black.opacity(0.07)
        } else if self.isHovered {
            self.isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.035)
        } else {
            Color.clear
        }
        
        Button(action: self.action) {
            HStack(spacing: 8) {
                Image(systemName: self.location.symbolName(isSelected: self.isSelected))
                    .font(.system(size: 12.5, weight: self.isSelected ? .semibold : .medium))
                    .foregroundStyle(self.isSelected ? self.tokens.accent : self.tokens.primaryInk.opacity(0.58))
                    .frame(width: 17, alignment: .center)
                
                Text(self.location.title)
                    .font(.system(size: 12.5, weight: self.isSelected ? .semibold : .regular))
                    .foregroundStyle(self.tokens.primaryInk.opacity(self.isSelected ? 0.96 : 0.80))
                    .lineLimit(1)
                
                Spacer(minLength: 4)
                
                if self.count > 0 {
                    Text("\(self.count)")
                        .font(.system(size: 11, weight: self.isSelected ? .semibold : .regular, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(self.isSelected ? 0.72 : 0.42))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
}
