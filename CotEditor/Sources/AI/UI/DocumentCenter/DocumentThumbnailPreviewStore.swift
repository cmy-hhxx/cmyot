//
//  DocumentThumbnailPreviewStore.swift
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

import Foundation
import Observation

// MARK: - Structured Miniature Page Preview Model (Zero Body I/O in `var body:`)

nonisolated struct DocumentThumbnailLine: Identifiable, Equatable, Sendable {
    
    enum Kind: Equatable, Sendable {
        case heading
        case subheading
        case codeOrTree
        case bullet
        case quote
        case rule
        case prose
    }
    
    let id: Int
    let kind: Kind
    let text: String
}


nonisolated struct DocumentThumbnailSnapshot: Equatable, Sendable {
    let lines: [DocumentThumbnailLine]
    let isMonospaceDominant: Bool
}


nonisolated enum DocumentThumbnailLineExtractor {
    
    /// Extracts up to `maxLines` structured micro-preview lines for a paper thumbnail card,
    /// preserving directory-tree / aligned-column structure and skipping redundant title echoes.
    static func extract(
        from rawPrefix: String,
        syntax: String,
        skipTitle: String,
        maxLines: Int = 8
    ) -> DocumentThumbnailSnapshot {
        guard !rawPrefix.isEmpty, maxLines > 0 else {
            return DocumentThumbnailSnapshot(lines: [], isMonospaceDominant: false)
        }
        
        let isCodeFile = DocumentMarkdownPreviewRenderer.isCodeSyntax(syntax)
        let normalized = rawPrefix
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")
        
        var output: [DocumentThumbnailLine] = []
        output.reserveCapacity(maxLines)
        var inCodeFence = false
        var checkedFirstLine = false
        var monoLineCount = 0
        
        for rawLine in rawLines {
            guard output.count < maxLines else { break }
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence.toggle()
                continue
            }
            
            if !checkedFirstLine {
                checkedFirstLine = true
                if !isCodeFile {
                    let stripped = DocumentCenterState.stripRedundantLeadingTitle(from: trimmed, title: skipTitle)
                    if stripped.isEmpty {
                        continue
                    }
                }
            }
            
            if isCodeFile || inCodeFence || DocumentMarkdownPreviewRenderer.isPreformattedAlignedLine(rawLine) {
                let expanded = rawLine.replacingOccurrences(of: "\t", with: "  ")
                let clipped = String(expanded.prefix(42))
                output.append(DocumentThumbnailLine(id: output.count, kind: .codeOrTree, text: clipped))
                monoLineCount += 1
                continue
            }
            
            let ruleChars = CharacterSet(charactersIn: "-*_=")
            if trimmed.count >= 3, trimmed.unicodeScalars.allSatisfy({ ruleChars.contains($0) || $0 == " " }) {
                output.append(DocumentThumbnailLine(id: output.count, kind: .rule, text: ""))
                continue
            }
            
            if let trans = DocumentMarkdownPreviewRenderer.parseTransclusionLine(trimmed) {
                output.append(DocumentThumbnailLine(
                    id: output.count,
                    kind: .quote,
                    text: "↗ \(String(trans.title.prefix(28)))"
                ))
                continue
            }
            
            if trimmed.hasPrefix("# ") {
                let clean = Self.cleanInline(String(trimmed.dropFirst(2)))
                if !clean.isEmpty {
                    output.append(DocumentThumbnailLine(id: output.count, kind: .heading, text: String(clean.prefix(28))))
                }
                continue
            }
            if trimmed.hasPrefix("## ") || trimmed.hasPrefix("### ") || trimmed.hasPrefix("#### ") {
                let strippedHashes = trimmed.drop(while: { $0 == "#" || $0 == " " })
                let clean = Self.cleanInline(String(strippedHashes))
                if !clean.isEmpty {
                    output.append(DocumentThumbnailLine(id: output.count, kind: .subheading, text: String(clean.prefix(30))))
                }
                continue
            }
            
            if trimmed.hasPrefix(">") {
                let body = Self.cleanInline(String(trimmed.drop(while: { $0 == ">" || $0 == " " })))
                if !body.isEmpty {
                    output.append(DocumentThumbnailLine(id: output.count, kind: .quote, text: String(body.prefix(34))))
                }
                continue
            }
            
            if let bulletBody = Self.extractBulletBody(from: trimmed) {
                output.append(DocumentThumbnailLine(
                    id: output.count,
                    kind: .bullet,
                    text: String(Self.cleanInline(bulletBody).prefix(34))
                ))
                continue
            }
            
            let prose = Self.cleanInline(trimmed)
            if !prose.isEmpty {
                output.append(DocumentThumbnailLine(id: output.count, kind: .prose, text: String(prose.prefix(36))))
            }
        }
        
        let monoDominant = isCodeFile || (output.count >= 2 && monoLineCount * 2 >= output.count)
        return DocumentThumbnailSnapshot(lines: output, isMonospaceDominant: monoDominant)
    }
    
    
    private static func extractBulletBody(from trimmed: String) -> String? {
        for prefix in ["- [x] ", "- [X] ", "- [ ] ", "* [x] ", "* [ ] ", "- ", "* ", "+ "] {
            if trimmed.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count))
            }
        }
        if let nonDigit = trimmed.firstIndex(where: { !$0.isNumber }),
           nonDigit > trimmed.startIndex,
           trimmed.distance(from: trimmed.startIndex, to: nonDigit) <= 2,
           trimmed[nonDigit] == "." || trimmed[nonDigit] == ")"
        {
            let next = trimmed.index(after: nonDigit)
            if next < trimmed.endIndex, trimmed[next] == " " {
                return String(trimmed[trimmed.index(after: next)...])
            }
        }
        return nil
    }
    
    
    private static func cleanInline(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}


// MARK: - 120Hz In-Memory Thumbnail Snapshot Cache

@MainActor @Observable final class DocumentThumbnailPreviewStore {
    
    static let shared = DocumentThumbnailPreviewStore()
    
    private let maxEntries = 384
    private var cache: [String: DocumentThumbnailSnapshot] = [:]
    @ObservationIgnored private var insertionOrder: [String] = []
    
    
    static func cacheKey(for item: DocumentCenterState.ManagedDocumentItem) -> String {
        "\(item.id)|\(item.characterCount)|\(Int(item.updatedAt.timeIntervalSince1970))"
    }
    
    
    /// Pure O(1) dictionary lookup safe to call inside SwiftUI `var body:` with zero SQLite or file I/O.
    func snapshot(for item: DocumentCenterState.ManagedDocumentItem) -> DocumentThumbnailSnapshot {
        let key = Self.cacheKey(for: item)
        if let hit = self.cache[key] {
            return hit
        }
        let fallback = item.focusSnippet
        if fallback.isEmpty {
            return DocumentThumbnailSnapshot(lines: [], isMonospaceDominant: DocumentMarkdownPreviewRenderer.isCodeSyntax(item.syntax))
        }
        return DocumentThumbnailSnapshot(
            lines: [DocumentThumbnailLine(id: 0, kind: .prose, text: String(fallback.prefix(44)))],
            isMonospaceDominant: DocumentMarkdownPreviewRenderer.isCodeSyntax(item.syntax)
        )
    }
    
    
    /// Hydrates a visible card's miniature page lines from live buffer or a `< 1KB` SQLite prefix slice outside `var body:`.
    func ensureLoaded(
        for item: DocumentCenterState.ManagedDocumentItem,
        liveText: String?,
        database: CotLocalDatabase = .shared
    ) {
        let key = Self.cacheKey(for: item)
        guard self.cache[key] == nil else { return }
        
        let prefixText: String
        if let liveText {
            prefixText = String(liveText.prefix(960))
        } else {
            prefixText = database.fetchDocumentPreviewPrefix(
                id: item.dbRecordID ?? item.id,
                filePath: item.filePath,
                maxChars: 960
            ) ?? item.focusSnippet
        }
        
        let parsed = DocumentThumbnailLineExtractor.extract(
            from: prefixText,
            syntax: item.syntax,
            skipTitle: item.effectiveTitle,
            maxLines: 8
        )
        
        if self.cache.count >= self.maxEntries, !self.insertionOrder.isEmpty {
            let evicted = self.insertionOrder.removeFirst()
            self.cache.removeValue(forKey: evicted)
        }
        self.insertionOrder.append(key)
        self.cache[key] = parsed
    }
}
