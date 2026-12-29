//
//  WorkspaceOrganizer.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2026-11-17.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 1024jp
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
import Foundation
import StringUtils

/// Coordinates safe document renaming and routes workspace-wide organization into the unified
/// Document Center Compaction Preview (Plan-Before-Apply, idempotent, zero zombie tabs).
@MainActor
enum WorkspaceOrganizer {
    
    // MARK: Types
    
    struct SourceEntry {
        let id: String
        let windowIndex: Int
        let paneIndex: Int
        let originalTitle: String
        let fileURL: URL?
        let syntaxName: String
        let content: String
        weak var windowVC: DocumentViewController?
        weak var pane: EditorViewController?
        weak var tab: PaneTab?
        weak var document: Document?
        
        var locationLabel: String {
            "窗口 \(self.windowIndex) · 分栏 \(self.paneIndex)"
        }
    }
    
    struct MergePlan: Decodable {
        struct Group: Decodable {
            let newTitle: String
            let syntax: String?
            let summary: String?
            let sourceIDs: [String]
            let mergedContent: String
        }
        
        struct MappingRow: Decodable {
            let sourceID: String?
            let sourceTitle: String
            let action: String
            let targetTitle: String
            let note: String?
        }
        
        let overview: String?
        let groups: [Group]
        let mapping: [MappingRow]?
    }
    
    
    // MARK: Public Actions
    
    /// Resolves a user-supplied filename while keeping the source extension intact when the new name omits one
    /// or contains dots such as version numbers / dates (`2026.11 周报`).
    static func resolvedRenamedFilename(for trimmed: String, preservingExtensionOf currentURL: URL) -> String {
        
        let existingExt = currentURL.pathExtension
        guard !existingExt.isEmpty else { return trimmed }
        if trimmed.lowercased().hasSuffix(".\(existingExt.lowercased())") {
            return trimmed
        }
        
        let candidateExt = (trimmed as NSString).pathExtension
        let isPlausibleExtension = !candidateExt.isEmpty
            && candidateExt.count <= 8
            && !candidateExt.contains(where: \.isWhitespace)
            && candidateExt.contains(where: \.isLetter)
            && candidateExt.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return isPlausibleExtension ? trimmed : "\(trimmed).\(existingExt)"
    }
    
    
    /// Moves a file safely using `NSFileCoordinator` and returns the destination URL with collision avoidance.
    static func coordinatedMoveFile(
        from sourceURL: URL,
        toDesiredFilename desiredName: String,
        filePresenter: (any NSFilePresenter)? = nil
    ) throws -> URL {
        
        let parentDir = sourceURL.deletingLastPathComponent()
        var targetURL = parentDir.appending(path: desiredName)
        if targetURL.standardizedFileURL == sourceURL.standardizedFileURL {
            return sourceURL
        }
        
        if FileManager.default.fileExists(atPath: targetURL.path(percentEncoded: false)) {
            let stem = (desiredName as NSString).deletingPathExtension
            let ext = (desiredName as NSString).pathExtension
            var suffix = 2
            while FileManager.default.fileExists(atPath: targetURL.path(percentEncoded: false)) {
                let candidate = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
                targetURL = parentDir.appending(path: candidate)
                suffix += 1
            }
        }
        
        var coordinatorError: NSError?
        var moveError: (any Error)?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: sourceURL,
            options: .forMoving,
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordinatorError
        ) { newSource, newDest in
            do {
                try FileManager.default.moveItem(at: newSource, to: newDest)
                coordinator.item(at: newSource, didMoveTo: newDest)
            } catch {
                moveError = error
            }
        }
        
        if let coordinatorError {
            CotLogger.shared.error(category: .document, "Coordinated file rename failed", error: coordinatorError)
            throw coordinatorError
        }
        if let moveError {
            CotLogger.shared.error(category: .document, "File rename move failed", error: moveError)
            throw moveError
        }
        
        return targetURL
    }
    
    
    /// Safely renames either an untitled tab/document or a saved file on disk, keeping extension and updating DB.
    ///
    /// - Returns: The resulting display title if renaming succeeded.
    @discardableResult
    static func renameDocument(
        _ document: Document,
        to rawNewName: String,
        syncDatabase: Bool = true,
        reloadAfter: Bool = true
    ) throws -> String {
        
        let trimmed = rawNewName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            throw NSError(
                domain: "CotWorkspaceOrganizer",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "文件名不能为空或包含非法路径字符。"]
            )
        }
        
        let rawDocID = document.databaseDocumentID.hasPrefix("doc:") ? document.databaseDocumentID : "doc:\(document.databaseDocumentID)"
        
        if let currentURL = document.fileURL {
            let oldPath = currentURL.path(percentEncoded: false)
            let baseFilename = Self.resolvedRenamedFilename(for: trimmed, preservingExtensionOf: currentURL)
            let targetURL = try Self.coordinatedMoveFile(
                from: currentURL,
                toDesiredFilename: baseFilename,
                filePresenter: document
            )
            
            document.fileURL = targetURL
            document.displayName = targetURL.lastPathComponent
            document.isExplicitlyNamed = true
            document.invalidateSyntax(filename: targetURL.lastPathComponent)
            
            let newPath = targetURL.path(percentEncoded: false)
            CotLocalDatabase.shared.renameDocument(
                oldID: oldPath,
                oldFilePath: oldPath,
                newID: newPath,
                newTitle: targetURL.lastPathComponent,
                newFilePath: newPath,
                reloadAfter: reloadAfter
            )
            if CotLocalDatabase.shared.documents.contains(where: { $0.id == rawDocID }) {
                CotLocalDatabase.shared.renameDocument(
                    oldID: rawDocID,
                    oldFilePath: nil,
                    newID: newPath,
                    newTitle: targetURL.lastPathComponent,
                    newFilePath: newPath,
                    reloadAfter: reloadAfter
                )
            }
            if syncDatabase {
                document.syncToLocalDatabase(force: true)
            }
            NotificationCenter.default.post(name: NSDocument.DidChangeFileURLMessage.name, object: document)
            return targetURL.lastPathComponent
        } else {
            document.displayName = trimmed
            document.isExplicitlyNamed = true
            CotLocalDatabase.shared.renameDocument(
                oldID: rawDocID,
                oldFilePath: nil,
                newID: rawDocID,
                newTitle: trimmed,
                newFilePath: nil,
                reloadAfter: reloadAfter
            )
            if syncDatabase {
                document.syncToLocalDatabase(force: true)
            }
            NotificationCenter.default.post(name: NSDocument.DidChangeFileURLMessage.name, object: document)
            return trimmed
        }
    }
    
    
    /// Snapshots open documents and routes into the unified Document Center Compaction Preview
    /// (Plan-Before-Apply, idempotent, zero zombie tabs, zero extra Map clutter).
    static func runOrganizeAndMerge(from anchorWindow: NSWindow?) {
        
        let entries = self.collectOpenDocuments()
        if !entries.isEmpty {
            CotLocalDatabase.shared.withTransaction {
                for entry in entries {
                    guard let doc = entry.document else { continue }
                    doc.syncToLocalDatabase(force: true)
                }
            }
            CotLocalDatabase.shared.reloadDocuments()
        }
        
        let targetWindow = anchorWindow ?? NSApp.mainWindow ?? NSApp.orderedWindows.first
        if let wc = targetWindow?.windowController as? DocumentWindowController,
           let contentVC = wc.workspaceContentViewController
        {
            contentVC.openDocumentCenterForCompaction()
            return
        }
        
        for window in NSApp.orderedWindows {
            if let wc = window.windowController as? DocumentWindowController,
               let contentVC = wc.workspaceContentViewController
            {
                window.makeKeyAndOrderFront(nil)
                contentVC.openDocumentCenterForCompaction()
                return
            }
        }
    }
    
    
    // MARK: Internal Helpers (Exposed for Testing)
    
    /// Decodes a `MergePlan` JSON response, stripping surrounding Markdown code fences or leading prose.
    static func decodePlan(from rawResponse: String) throws -> MergePlan {
        
        let trimmed = rawResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateString: String
        
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start <= end {
            candidateString = String(trimmed[start...end])
        } else {
            candidateString = trimmed
        }
        
        guard let data = candidateString.data(using: .utf8) else {
            throw NSError(
                domain: "CotWorkspaceOrganizer",
                code: 1002,
                userInfo: [NSLocalizedDescriptionKey: "AI 返回的整理方案无法编码为 UTF-8。"]
            )
        }
        
        let plan = try JSONDecoder().decode(MergePlan.self, from: data)
        guard !plan.groups.isEmpty else {
            throw NSError(
                domain: "CotWorkspaceOrganizer",
                code: 1003,
                userInfo: [NSLocalizedDescriptionKey: "AI 返回的分组列表为空，未做任何修改。"]
            )
        }
        return plan
    }
    
    
    private static let mapTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
    
    
    /// Builds a structured Map document from a parsed merge plan.
    static func renderMapMarkdown(
        overview: String?,
        mappingRows: [(originalTitle: String, location: String, action: String, newTitle: String, note: String)],
        groups: [(title: String, syntax: String, summary: String)],
        untouchedEntries: [SourceEntry]
    ) -> String {
        
        let timestamp = Self.mapTimestampFormatter.string(from: Date())
        
        var lines: [String] = [
            "# 文档整理合并 Map",
            "",
            "> 整理时间：\(timestamp)",
        ]
        if let overview, !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("> 总结：\(overview.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        lines.append("")
        lines.append("## 一、合并前后文档映射表")
        lines.append("")
        lines.append("| 原文档 | 来源位置 | 处理方式 | 合并后标题 | 说明 |")
        lines.append("| :--- | :--- | :--- | :--- | :--- |")
        
        func esc(_ text: String) -> String {
            text.replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        for row in mappingRows {
            lines.append("| \(esc(row.originalTitle)) | \(esc(row.location)) | \(esc(row.action)) | \(esc(row.newTitle)) | \(esc(row.note)) |")
        }
        for entry in untouchedEntries {
            lines.append("| \(esc(entry.originalTitle)) | \(esc(entry.locationLabel)) | 保持原样 | \(esc(entry.originalTitle)) | 未被归入合并分组，原内容保留 |")
        }
        
        lines.append("")
        lines.append("## 二、整理后文档目录（共 \(groups.count) 份）")
        lines.append("")
        for (idx, group) in groups.enumerated() {
            let summaryText = group.summary.isEmpty ? "内容已去重并重新排版。" : group.summary
            lines.append("\(idx + 1). \(group.title)（\(group.syntax)）— \(summaryText)")
        }
        
        lines.append("")
        lines.append("## 三、数据安全说明")
        lines.append("")
        lines.append("合并前的所有非空文档快照已备份至本地 SQLite 数据库（设置 → AI → 查看已存文档），涉及的磁盘原文件不会被自动删除。")
        lines.append("")
        
        return AIDocumentTextCleaner.cleanOrganized(lines.joined(separator: "\n")) + "\n"
    }
    
    
    /// Derives a concise, content-representative title when AI returns an empty or generic/random title.
    static func fallbackContentTitle(from content: String, currentTitle: String) -> String {
        
        for rawLine in content.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                line = String(line.drop(while: { $0 == "#" || $0 == " " }))
            }
            line = line
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
                .replacingOccurrences(of: "|", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasSuffix("：") || line.hasSuffix(":") {
                line.removeLast()
            }
            if !line.isEmpty {
                return line.count > 22 ? String(line.prefix(22)).trimmingCharacters(in: .whitespacesAndNewlines) : line
            }
        }
        return currentTitle.isEmpty ? "整理文档" : currentTitle
    }
    
    
    // MARK: Private Implementation
    
    private static func collectOpenDocuments() -> [SourceEntry] {
        
        var result: [SourceEntry] = []
        var seenDocIDs = Set<ObjectIdentifier>()
        var counter = 0
        
        let windowControllers = NSApp.orderedWindows
            .compactMap { $0.windowController as? DocumentWindowController }
        
        for (winIdx, wc) in windowControllers.enumerated() {
            guard let docVC = wc.documentViewController else { continue }
            for (paneIdx, pane) in docVC.editorViewControllers.enumerated() {
                for tab in pane.tabs {
                    let doc = tab.document
                    let objID = ObjectIdentifier(doc)
                    guard seenDocIDs.insert(objID).inserted else { continue }
                    
                    let content = doc.textStorage.string
                    guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    
                    counter += 1
                    result.append(SourceEntry(
                        id: "doc_\(counter)",
                        windowIndex: winIdx + 1,
                        paneIndex: paneIdx + 1,
                        originalTitle: doc.displayName,
                        fileURL: doc.fileURL,
                        syntaxName: doc.syntaxName,
                        content: content,
                        windowVC: docVC,
                        pane: pane,
                        tab: tab,
                        document: doc
                    ))
                }
            }
        }
        
        return result
    }
}
