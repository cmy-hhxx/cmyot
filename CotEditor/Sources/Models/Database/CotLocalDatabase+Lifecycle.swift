//
//  CotLocalDatabase+Lifecycle.swift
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
import SQLite3

/// Three-tier document lifecycle separating active focus from transient capture and cold history:
/// - `canonical`: Evergreen master documents kept on the front screen (Working Set).
/// - `inbox`: Unsorted scratch drafts awaiting triage or compaction (Triage Inbox).
/// - `archived`: Cold-archived records and compacted source drafts (searchable, non-destructive).
nonisolated enum DocumentLifecycleStage: String, Codable, Sendable, CaseIterable {
    case canonical
    case inbox
    case archived
}


/// Provenance link (`wasDerivedFrom`) tying a compacted canonical document back to an archived source draft.
nonisolated struct DocumentProvenanceRef: Identifiable, Codable, Sendable, Equatable {
    
    var sourceID: String
    var sourceTitle: String
    var compactedAt: Date
    var reason: String
    
    var id: String { self.sourceID }
}


extension StoredDocumentRecord {
    
    /// Decoded provenance sources that were compacted into this document.
    nonisolated var provenanceRefs: [DocumentProvenanceRef] {
        guard !self.derivedFromJSON.isEmpty,
              self.derivedFromJSON != "[]",
              let data = self.derivedFromJSON.data(using: .utf8),
              let refs = try? JSONDecoder().decode([DocumentProvenanceRef].self, from: data)
        else { return [] }
        return refs
    }
    
    
    /// Encodes deduplicated provenance references in newest-first order.
    nonisolated static func encodeProvenance(_ refs: [DocumentProvenanceRef]) -> String {
        var seen = Set<String>()
        let unique = refs.filter { seen.insert($0.sourceID).inserted }
        guard !unique.isEmpty,
              let data = try? JSONEncoder().encode(unique),
              let json = String(data: data, encoding: .utf8)
        else { return "[]" }
        return json
    }
    
    
    /// Fast deterministic FNV-1a fingerprint of normalized title + content for strict idempotence checks.
    nonisolated static func computeContentFingerprint(title: String, content: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        for byte in normalizedTitle.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        hash ^= 0x1F
        hash &*= 1_099_511_628_211
        for byte in normalizedContent.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return "\(normalizedTitle.count):\(normalizedContent.count):\(String(hash, radix: 16))"
    }
}


extension CotLocalDatabase {
    
    /// Target upper bound on active Canonical Core Documents in the Working Set (default 6, clamped 3...10).
    var maxCanonicalDocuments: Int {
        get {
            PolicyKnob.int(
                raw: self.string(forKey: ConfigKey.documentCenterMaxCanonicalDocs),
                fallback: 6,
                range: 3...10
            )
        }
        set {
            let clamped = min(10, max(3, newValue))
            self.set(String(clamped), forKey: ConfigKey.documentCenterMaxCanonicalDocs)
        }
    }
    
    
    /// Updates a document's lifecycle stage, digest summary, provenance chain, and content fingerprint.
    func setDocumentLifecycle(
        id: String,
        filePath: String? = nil,
        stage: DocumentLifecycleStage,
        compactedIntoID: String?? = nil,
        digestSummary: String? = nil,
        derivedFromJSON: String? = nil,
        contentFingerprint: String? = nil,
        fallbackTitle: String? = nil,
        fallbackSyntax: String = "Plain Text",
        fallbackContent: String? = nil,
        reloadAfter: Bool = true
    ) {
        let cleanID = id.hasPrefix("doc:") ? String(id.dropFirst(4)) : id
        let prefixedID = "doc:\(cleanID)"
        
        var setClauses: [String] = [
            "lifecycle_stage = ?",
            "is_pinned = CASE WHEN ? = 'canonical' THEN 1 WHEN ? = 'archived' THEN 0 ELSE is_pinned END",
        ]
        if compactedIntoID != nil {
            setClauses.append("compacted_into_id = ?")
        }
        if digestSummary != nil {
            setClauses.append("digest_summary = ?")
        }
        if derivedFromJSON != nil {
            setClauses.append("derived_from_json = ?")
        }
        if contentFingerprint != nil {
            setClauses.append("content_fingerprint = ?")
        }
        
        let whereClause: String = if let filePath, !filePath.isEmpty {
            "id = ? OR id = ? OR id = ? OR file_path = ? OR id = ?"
        } else {
            "id = ? OR id = ? OR id = ?"
        }
        let sql = "UPDATE documents SET \(setClauses.joined(separator: ", ")) WHERE \(whereClause);"
        
        var changed = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            var bindIndex: Int32 = 1
            sqlite3_bind_text(stmt, bindIndex, stage.rawValue, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, bindIndex + 1, stage.rawValue, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, bindIndex + 2, stage.rawValue, -1, self.transientDestructor)
            bindIndex += 3
            
            if let compactedIntoID {
                if let value = compactedIntoID, !value.isEmpty {
                    sqlite3_bind_text(stmt, bindIndex, value, -1, self.transientDestructor)
                } else {
                    sqlite3_bind_null(stmt, bindIndex)
                }
                bindIndex += 1
            }
            if let digestSummary {
                sqlite3_bind_text(stmt, bindIndex, digestSummary, -1, self.transientDestructor)
                bindIndex += 1
            }
            if let derivedFromJSON {
                sqlite3_bind_text(stmt, bindIndex, derivedFromJSON, -1, self.transientDestructor)
                bindIndex += 1
            }
            if let contentFingerprint {
                sqlite3_bind_text(stmt, bindIndex, contentFingerprint, -1, self.transientDestructor)
                bindIndex += 1
            }
            
            sqlite3_bind_text(stmt, bindIndex, id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, bindIndex + 1, cleanID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, bindIndex + 2, prefixedID, -1, self.transientDestructor)
            if let filePath, !filePath.isEmpty {
                sqlite3_bind_text(stmt, bindIndex + 3, filePath, -1, self.transientDestructor)
                sqlite3_bind_text(stmt, bindIndex + 4, filePath, -1, self.transientDestructor)
            }
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE {
                self.logSQLiteError(#function, code: rc)
            }
            changed = Int(sqlite3_changes(self.db))
        }
        sqlite3_finalize(stmt)
        
        if changed == 0, let fallbackTitle, let fallbackContent {
            self.saveDocument(
                id: id,
                title: fallbackTitle,
                filePath: filePath,
                syntax: fallbackSyntax,
                content: fallbackContent
            )
            self.setDocumentLifecycle(
                id: id,
                filePath: filePath,
                stage: stage,
                compactedIntoID: compactedIntoID,
                digestSummary: digestSummary,
                derivedFromJSON: derivedFromJSON,
                contentFingerprint: contentFingerprint,
                reloadAfter: reloadAfter
            )
            return
        }
        
        if reloadAfter {
            self.reloadDocuments()
        }
    }
    
    
    /// Promotes a document into the active Working Set (`canonical`), optionally updating its digest & provenance.
    func promoteDocumentToCanonical(
        id: String,
        filePath: String? = nil,
        digestSummary: String? = nil,
        derivedFromJSON: String? = nil,
        fallbackTitle: String? = nil,
        fallbackSyntax: String = "Plain Text",
        fallbackContent: String? = nil,
        reloadAfter: Bool = true
    ) {
        self.setDocumentLifecycle(
            id: id,
            filePath: filePath,
            stage: .canonical,
            compactedIntoID: .some(nil),
            digestSummary: digestSummary,
            derivedFromJSON: derivedFromJSON,
            fallbackTitle: fallbackTitle,
            fallbackSyntax: fallbackSyntax,
            fallbackContent: fallbackContent,
            reloadAfter: reloadAfter
        )
    }
    
    
    /// Moves a document cleanly into the searchable Cold Archive without deleting disk files or data.
    func archiveDocument(
        id: String,
        filePath: String? = nil,
        compactedIntoID: String? = nil,
        fallbackTitle: String? = nil,
        fallbackSyntax: String = "Plain Text",
        fallbackContent: String? = nil,
        reloadAfter: Bool = true
    ) {
        self.setDocumentLifecycle(
            id: id,
            filePath: filePath,
            stage: .archived,
            compactedIntoID: .some(compactedIntoID),
            fallbackTitle: fallbackTitle,
            fallbackSyntax: fallbackSyntax,
            fallbackContent: fallbackContent,
            reloadAfter: reloadAfter
        )
    }
    
    
    /// Restores an archived document back to `canonical` or `inbox` and clears its `compactedIntoID` pointer.
    func unarchiveDocument(
        id: String,
        filePath: String? = nil,
        toStage stage: DocumentLifecycleStage = .inbox,
        reloadAfter: Bool = true
    ) {
        let targetStage: DocumentLifecycleStage = (stage == .archived) ? .inbox : stage
        self.setDocumentLifecycle(
            id: id,
            filePath: filePath,
            stage: targetStage,
            compactedIntoID: .some(nil),
            reloadAfter: reloadAfter
        )
    }
    
    
    /// Fetches archived source documents that were compacted into `canonicalID` directly via SQLite (never truncated by a memory cap).
    func provenanceSourceRecords(forCanonicalID canonicalID: String, derivedRefs: [DocumentProvenanceRef] = []) -> [StoredDocumentRecord] {
        var lookupIDs = Set<String>([canonicalID])
        let clean = canonicalID.hasPrefix("doc:") ? String(canonicalID.dropFirst(4)) : canonicalID
        lookupIDs.insert(clean)
        lookupIDs.insert("doc:\(clean)")
        let refSourceIDs = Set(derivedRefs.map(\.sourceID))
        
        let sql = """
        SELECT \(Self.documentSelectColumns)
        FROM documents
        WHERE deleted_at IS NULL AND lifecycle_stage = 'archived'
        ORDER BY updated_at DESC;
        """
        var matched: [StoredDocumentRecord] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let rec = Self.decodeStoredDocumentRow(stmt) else { continue }
                if let into = rec.compactedIntoID, lookupIDs.contains(into) {
                    matched.append(rec)
                    continue
                }
                if refSourceIDs.contains(rec.id) {
                    matched.append(rec)
                    continue
                }
                let recClean = rec.id.hasPrefix("doc:") ? String(rec.id.dropFirst(4)) : rec.id
                if refSourceIDs.contains(recClean) || refSourceIDs.contains("doc:\(recClean)") {
                    matched.append(rec)
                }
            }
        }
        sqlite3_finalize(stmt)
        return matched
    }
}
