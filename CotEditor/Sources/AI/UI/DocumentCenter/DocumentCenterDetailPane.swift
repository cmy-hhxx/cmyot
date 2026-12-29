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

/// Right-hand reading & inspection stage:
/// - Renders lazily loaded single-document text with structured Markdown & clickable Transclusion blocks.
/// - Surfaces external disk `mtime` sync / missing-file status badges.
/// - Provides persistent SQLite revision history inspection & rollback.
struct DocumentCenterDetailPane: View {
    
    let item: DocumentCenterState.ManagedDocumentItem?
    let resolvedBody: ResolvedDocumentBody?
    let revisions: [DocumentRevisionRecord]
    let provenanceSources: [DocumentCenterState.ManagedDocumentItem]
    let highlightTerms: [String]
    let tokens: StudioColorTokens
    @Binding var isRenaming: Bool
    @Binding var renameDraft: String
    var isRenameFieldFocused: FocusState<Bool>.Binding
    let onCommitRename: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onOpen: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onTogglePin: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onArchive: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onRestoreArchived: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onTrash: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onRestoreTrash: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onPermanentlyDelete: (DocumentCenterState.ManagedDocumentItem) -> Void
    let onCopyContent: (DocumentCenterState.ManagedDocumentItem, String) -> Void
    let onCopyFilePath: (String) -> Void
    let onNavigateToDocumentID: (String) -> Void
    let onInspectRevisions: () -> Void
    
    
    var body: some View {
        Group {
            if let item = self.item {
                let bodyText = self.resolvedBody?.content ?? ""
                VStack(spacing: 0) {
                    self.headerBar(for: item, bodyText: bodyText)
                    Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    
                    if let syncBadge = self.resolvedBody?.syncState.statusBadge {
                        self.diskSyncBanner(text: syncBadge, isWarning: self.resolvedBody?.syncState == .missingOnDisk)
                        Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    }
                    
                    if !self.provenanceSources.isEmpty {
                        self.provenanceStrip
                        Rectangle().fill(self.tokens.hairline).frame(height: 1)
                    }
                    
                    StructuredDocumentPreviewView(
                        text: bodyText,
                        syntax: item.syntax,
                        highlightTerms: self.highlightTerms,
                        onActivateTransclusionDocID: self.onNavigateToDocumentID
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
    
    
    // MARK: Header Bar with High Information Scent
    
    private func headerBar(for item: DocumentCenterState.ManagedDocumentItem, bodyText: String) -> some View {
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
                self.titleAndMetadataBlock(for: item)
            }
            
            Spacer(minLength: 8)
            
            if !self.isRenaming {
                self.headerActions(for: item, bodyText: bodyText)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 56)
        .background(self.tokens.canvasTop)
    }
    
    
    private func titleAndMetadataBlock(for item: DocumentCenterState.ManagedDocumentItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Text(item.effectiveTitle)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk)
                    .lineLimit(1)
                
                Text(item.isDiskFile ? "磁盘文件" : "随手草稿")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background(self.tokens.inset, in: Capsule())
                
                if !item.effectiveTopic.isEmpty {
                    Text(item.effectiveTopic)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(self.tokens.accentText)
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(self.tokens.positivePillBg, in: Capsule())
                }
            }
            
            HStack(spacing: 6) {
                Text("\(item.compactCharCount) · \(item.relativeTimeText)")
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.48))
                
                if let path = item.filePath, !path.isEmpty {
                    Text("· \((path as NSString).abbreviatingWithTildeInPath)")
                        .font(.system(size: 11))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.44))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if let rawPlaceholder = item.promotedFromPlaceholderTitle {
                    Text("· 标签名「\(rawPlaceholder)」")
                        .font(.system(size: 11))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.44))
                        .lineLimit(1)
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func headerActions(for item: DocumentCenterState.ManagedDocumentItem, bodyText: String) -> some View {
        if item.isTrashed {
            Button("恢复") { self.onRestoreTrash(item) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            
            Button("彻底删除") { self.onPermanentlyDelete(item) }
                .foregroundStyle(.red)
                .controlSize(.small)
        } else if item.isArchived {
            if !self.revisions.isEmpty {
                self.revisionsButton
            }
            Button("移出归档") { self.onRestoreArchived(item) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            
            Button("打开") { self.onOpen(item) }
                .controlSize(.small)
            
            self.moreMenu(for: item, bodyText: bodyText)
        } else {
            if !self.revisions.isEmpty {
                self.revisionsButton
            }
            
            Button(item.isPinned ? "取消置顶" : "置顶") {
                self.onTogglePin(item)
            }
            .controlSize(.small)
            
            Button("打开") { self.onOpen(item) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            
            self.moreMenu(for: item, bodyText: bodyText)
        }
    }
    
    
    private var revisionsButton: some View {
        Button(action: self.onInspectRevisions) {
            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .medium))
                Text("历史 \(self.revisions.count)")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            }
        }
        .controlSize(.small)
    }
    
    
    private func moreMenu(for item: DocumentCenterState.ManagedDocumentItem, bodyText: String) -> some View {
        Menu {
            Button("复制全文") { self.onCopyContent(item, bodyText) }
            if let path = item.filePath, !path.isEmpty {
                Button("复制文件路径") { self.onCopyFilePath(path) }
            }
            if !item.isArchived {
                Button("重命名") {
                    self.renameDraft = item.title
                    self.isRenaming = true
                    DispatchQueue.main.async { self.isRenameFieldFocused.wrappedValue = true }
                }
            }
            Divider()
            if item.isArchived {
                Button("移出归档") { self.onRestoreArchived(item) }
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
    
    
    // MARK: Disk Sync & Transclusion Provenance Strips
    
    private func diskSyncBanner(text: String, isWarning: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: isWarning ? "exclamationmark.triangle" : "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isWarning ? .orange : self.tokens.accentText)
            
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.82))
            
            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(height: 30)
        .background(self.tokens.canvasTop.opacity(0.65))
    }
    
    
    private var provenanceStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("引用原稿 \(self.provenanceSources.count)")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.58))
                
                ForEach(self.provenanceSources) { src in
                    Button {
                        self.onNavigateToDocumentID(src.id)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: src.isDiskFile ? "doc.text" : "note.text")
                                .font(.system(size: 10))
                            Text(src.effectiveTitle)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.82))
                        .padding(.horizontal, 9)
                        .frame(height: 23)
                        .background(self.tokens.inset, in: Capsule())
                        .overlay(Capsule().strokeBorder(self.tokens.hairline, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 7)
        }
        .background(self.tokens.canvasTop.opacity(0.45))
    }
}


// MARK: - Persistent SQLite Revision History & Diff Restore Sheet

struct DocumentRevisionHistorySheet: View {
    
    let currentTitle: String
    let currentContent: String
    let revisions: [DocumentRevisionRecord]
    let tokens: StudioColorTokens
    let onRestore: (DocumentRevisionRecord) -> Void
    let onClose: () -> Void
    
    @State private var selectedRevisionID: String?
    
    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
    
    
    var body: some View {
        let activeRev = self.revisions.first {
            $0.revisionID == (self.selectedRevisionID ?? self.revisions.first?.revisionID)
        }
        
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("版本历史 · \(self.currentTitle)")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk)
                    Text("共 \(self.revisions.count) 条持久化快照")
                        .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.55))
                }
                Spacer()
                if let rev = activeRev {
                    Button("恢复到此快照") {
                        self.onRestore(rev)
                        self.onClose()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                Button("关闭", action: self.onClose)
                    .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            .background(self.tokens.canvasTop)
            
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            
            HStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(self.revisions) { rev in
                            let isSelected = (rev.revisionID == activeRev?.revisionID)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rev.batchLabel.isEmpty ? "历史快照" : rev.batchLabel)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(self.tokens.primaryInk)
                                    .lineLimit(1)
                                Text(Self.stampFormatter.string(from: rev.createdAt))
                                    .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(self.tokens.primaryInk.opacity(0.48))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? self.tokens.insetHover : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .onTapGesture {
                                self.selectedRevisionID = rev.revisionID
                            }
                            .pointerStyle(.link)
                        }
                    }
                    .padding(10)
                }
                .frame(width: 240)
                .background(self.tokens.canvasTop)
                
                Rectangle().fill(self.tokens.hairline).frame(width: 1)
                
                if let rev = activeRev {
                    let diffRows = LineDiffEngine.diff(
                        before: "标题: \(rev.previousTitle)\n\n\(rev.previousContent)",
                        after: "标题: \(self.currentTitle)\n\n\(self.currentContent)",
                        maxLines: 240
                    )
                    DocumentLineDiffView(rows: diffRows, tokens: self.tokens)
                } else {
                    Spacer()
                }
            }
        }
        .frame(width: 740, height: 480)
        .background(self.tokens.canvasBottom)
    }
}
