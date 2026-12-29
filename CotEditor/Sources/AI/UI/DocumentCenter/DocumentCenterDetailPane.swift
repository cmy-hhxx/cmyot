//
//  DocumentCenterDetailPane.swift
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

/// Right-hand reading stage with Progressive Summarization focus callout and Provenance lineage strip.
struct DocumentCenterDetailPane: View {
    
    let item: DocumentCenterState.ManagedDocumentItem?
    let provenanceSources: [DocumentCenterState.ManagedDocumentItem]
    let highlightTerms: [String]
    let tokens: StudioColorTokens
    @Binding var isRenaming: Bool
    @Binding var renameDraft: String
    var isRenameFieldFocused: FocusState<Bool>.Binding
    let onCommitRename: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onOpen: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onPromote: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onDemoteToInbox: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onArchive: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onRestoreArchived: (DocumentCenterState.ManagedDocumentItem, DocumentLifecycleStage) -> Void
    let onTrash: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onRestoreTrash: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onPermanentlyDelete: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onCopyContent: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onInspectProvenanceSource: (DocumentCenterState.ManagedDocumentItem) -> Void
    
    @State private var isProvenanceExpanded = false
    
    
    var body: some View {
        Group {
            if let item = self.item {
                VStack(spacing: 0) {
                    self.headerBar(for: item)
                    Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    
                    if item.isCanonical && !item.digestSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.focusCallout(item.digestSummary)
                        Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    }
                    
                    if !self.provenanceSources.isEmpty {
                        self.provenanceStrip
                        Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    }
                    
                    CenterPreviewTextView(
                        text: item.previewText,
                        highlightTerms: self.highlightTerms
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(self.tokens.canvasBottom)
            } else {
                VStack {
                    Spacer()
                    Text("选择文档以预览")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.42))
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(self.tokens.canvasBottom)
            }
        }
    }
    
    
    private func headerBar(for item: DocumentCenterState.ManagedDocumentItem) -> some View {
        HStack(spacing: 10) {
            if self.isRenaming {
                TextField("标题", text: self.$renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .focused(self.isRenameFieldFocused)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 180, maxWidth: 320, minHeight: 28, maxHeight: 28)
                    .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onSubmit { self.onCommitRename(item) }
                    .onExitCommand { self.isRenaming = false }
                
                Button("保存") { self.onCommitRename(item) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                
                Button("取消") { self.isRenaming = false }
                    .controlSize(.small)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(item.title)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(self.tokens.primaryInk)
                            .lineLimit(1)
                        
                        Text(self.stageBadgeText(for: item))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(self.tokens.inset, in: Capsule())
                    }
                    
                    Text("\(item.compactCharCount) · \(item.relativeTimeText)")
                        .font(.system(size: 11, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.48))
                }
            }
            
            Spacer(minLength: 8)
            
            if !self.isRenaming {
                self.headerActions(for: item)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .background(self.tokens.canvasTop)
    }
    
    
    @ViewBuilder
    private func headerActions(for item: DocumentCenterState.ManagedDocumentItem) -> some View {
        if item.isTrashed {
            Button("恢复") { self.onRestoreTrash(item) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            
            Button("彻底删除") { self.onPermanentlyDelete(item) }
                .foregroundStyle(.red)
                .controlSize(.small)
        } else if item.isArchived {
            Button("恢复为核心") { self.onRestoreArchived(item, .canonical) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            
            Button("打开") { self.onOpen(item) }
                .controlSize(.small)
            
            self.moreMenu(for: item)
        } else {
            if item.isInbox {
                Button("设为核心") { self.onPromote(item) }
                    .controlSize(.small)
            } else {
                Button("归档") { self.onArchive(item) }
                    .controlSize(.small)
            }
            
            Button("打开") { self.onOpen(item) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            
            self.moreMenu(for: item)
        }
    }
    
    
    private func moreMenu(for item: DocumentCenterState.ManagedDocumentItem) -> some View {
        Menu {
            Button("复制全文") { self.onCopyContent(item) }
            if !item.isArchived {
                Button("重命名") {
                    self.renameDraft = item.title
                    self.isRenaming = true
                    DispatchQueue.main.async { self.isRenameFieldFocused.wrappedValue = true }
                }
            }
            Divider()
            if item.isCanonical {
                Button("移回待整理") { self.onDemoteToInbox(item) }
            } else if item.isArchived {
                Button("移回待整理") { self.onRestoreArchived(item, .inbox) }
            } else {
                Button("归档") { self.onArchive(item) }
            }
            Divider()
            Button("移入废纸篓", role: .destructive) { self.onTrash(item) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.66))
                .frame(width: 26, height: 26)
                .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointerStyle(.link)
    }
    
    
    private func focusCallout(_ digest: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("重点")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(self.tokens.accentText)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(self.tokens.positivePillBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            
            Text(digest)
                .font(.system(size: 12.5))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.84))
                .fixedSize(horizontal: false, vertical: true)
            
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(self.tokens.canvasTop.opacity(0.6))
    }
    
    
    private var provenanceStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(CotMotion.resolve(CotMotion.micro)) {
                    self.isProvenanceExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: self.isProvenanceExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
                    
                    Text("来源草稿 · \(self.provenanceSources.count) 篇")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.65))
                    
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            if self.isProvenanceExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(self.provenanceSources) { src in
                            Button {
                                self.onInspectProvenanceSource(src)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 10))
                                    Text(src.title)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(self.tokens.primaryInk.opacity(0.80))
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(self.tokens.inset, in: Capsule())
                                .overlay(Capsule().strokeBorder(self.tokens.hairline, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                            .pointerStyle(.link)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(self.tokens.canvasTop.opacity(0.45))
    }
    
    
    private func stageBadgeText(for item: DocumentCenterState.ManagedDocumentItem) -> String {
        if item.isTrashed { return "废纸篓" }
        switch item.lifecycleStage {
            case .canonical: return "核心"
            case .inbox: return "待整理"
            case .archived: return "归档"
        }
    }
}


/// Read-only Provenance inspection sheet for viewing an archived raw source draft.
struct DocumentProvenanceSheet: View {
    
    let source: DocumentCenterState.ManagedDocumentItem
    let tokens: StudioColorTokens
    let onRestoreToInbox: () -> Void
    let onClose: () -> Void
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.source.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk)
                    Text("已归档原稿 · \(self.source.compactCharCount) · \(self.source.relativeTimeText)")
                        .font(.system(size: 11, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.52))
                }
                Spacer()
                Button("恢复到待整理") {
                    self.onRestoreToInbox()
                    self.onClose()
                }
                .controlSize(.small)
                Button("关闭") { self.onClose() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .background(self.tokens.canvasTop)
            
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            
            CenterPreviewTextView(text: self.source.previewText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 640, height: 480)
        .background(self.tokens.canvasBottom)
    }
}
