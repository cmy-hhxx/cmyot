//
//  CotLocalDatabase+TriageIndex.swift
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

// MARK: - CJK + ASCII FTS5 Tokenizer & Query Compiler

nonisolated enum FTS5TokenizerHelper {
    
    /// Pads CJK ideographs with single ASCII spaces while keeping Latin/ASCII identifiers contiguous
    /// so SQLite FTS5 `unicode61` indexes 1-char, 2-char, and multi-char CJK phrases alongside code identifiers.
    static func segmentForFTS(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var out = String()
        out.reserveCapacity(text.count + text.count / 2)
        var prevWasSpace = false
        
        for scalar in text.unicodeScalars {
            if Self.isCJKScalar(scalar) {
                if !out.isEmpty && !prevWasSpace {
                    out.append(" ")
                }
                out.unicodeScalars.append(scalar)
                out.append(" ")
                prevWasSpace = true
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !prevWasSpace && !out.isEmpty {
                    out.append(" ")
                    prevWasSpace = true
                }
            } else {
                out.unicodeScalars.append(scalar)
                prevWasSpace = false
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
    
    
    /// Compiles space-separated user query terms into an FTS5 `MATCH` boolean expression:
    /// - CJK runs become exact adjacent phrase clauses (`"三 栏"`).
    /// - ASCII tokens become prefix phrase clauses (`"R40_APPLE"*`).
    static func compileMatchExpression(from rawQuery: String) -> String? {
        let terms = StarMapSearchEngine.parseTerms(rawQuery)
        guard !terms.isEmpty else { return nil }
        
        var clauses: [String] = []
        for rawTerm in terms {
            let subClauses = Self.compileSingleTermClauses(rawTerm)
            clauses.append(contentsOf: subClauses)
        }
        guard !clauses.isEmpty else { return nil }
        return clauses.joined(separator: " AND ")
    }
    
    
    /// Strips synthetic inter-CJK spaces introduced for FTS5 segmentation while keeping natural word spacing.
    static func despaceSnippet(_ rawSnippet: String) -> String {
        guard !rawSnippet.isEmpty else { return "" }
        let scalars = Array(rawSnippet.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(scalars.count)
        
        var idx = 0
        while idx < scalars.count {
            let current = scalars[idx]
            if current == " ",
               idx > 0,
               idx + 1 < scalars.count,
               Self.isCJKOrMarker(scalars[idx - 1]),
               Self.isCJKOrMarker(scalars[idx + 1])
            {
                idx += 1
                continue
            }
            out.append(current)
            idx += 1
        }
        return String(out)
            .replacingOccurrences(of: "«", with: "")
            .replacingOccurrences(of: "»", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    
    private static func compileSingleTermClauses(_ term: String) -> [String] {
        var clauses: [String] = []
        var cjkRun: [UnicodeScalar] = []
        var asciiRun = ""
        
        func flushCJK() {
            guard !cjkRun.isEmpty else { return }
            let joined = cjkRun.map(String.init).joined(separator: " ")
            clauses.append("\"\(joined)\"")
            cjkRun.removeAll(keepingCapacity: true)
        }
        
        func flushASCII() {
            let cleaned = asciiRun
                .replacingOccurrences(of: "\"", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            asciiRun.removeAll(keepingCapacity: true)
            guard !cleaned.isEmpty else { return }
            // Split punctuation-joined identifiers cleanly so FTS5 unicode61 matches exact token sequences
            let alnumParts = cleaned
                .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted)
                .filter { !$0.isEmpty }
            guard !alnumParts.isEmpty else { return }
            if alnumParts.count == 1, let single = alnumParts.first {
                clauses.append("\"\(single)\"*")
            } else {
                let phrase = alnumParts.joined(separator: " ")
                clauses.append("\"\(phrase)\"*")
            }
        }
        
        for scalar in term.unicodeScalars {
            if Self.isCJKScalar(scalar) {
                flushASCII()
                cjkRun.append(scalar)
            } else {
                flushCJK()
                asciiRun.unicodeScalars.append(scalar)
            }
        }
        flushCJK()
        flushASCII()
        return clauses
    }
    
    
    @inline(__always)
    private static func isCJKScalar(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return (0x3400...0x9FFF).contains(v)
            || (0xF900...0xFAFF).contains(v)
            || (0x3040...0x30FF).contains(v)
            || (0xAC00...0xD7AF).contains(v)
            || (0x20000...0x2FA1F).contains(v)
    }
    
    
    @inline(__always)
    private static func isCJKOrMarker(_ scalar: UnicodeScalar) -> Bool {
        scalar == "«" || scalar == "»" || Self.isCJKScalar(scalar)
    }
}


// MARK: - Covering Index, FTS5 Inverted Index, Disk Mtime Sync & Revision History

extension CotLocalDatabase {
    
    static let coveringProjectionColumns = """
        id, title, display_title, file_path, syntax, char_count, updated_at, deleted_at,
        lifecycle_stage, is_pinned, topic_cluster, group_name, excerpt, digest_summary,
        compacted_into_id, derived_from_json, disk_mtime
        """
    
    
    /// Creates covering-index metadata columns, FTS5 inverted index, and persistent revision log,
    /// then backfills existing rows once so legacy databases upgrade transparently.
    func ensureTriageIndexAndFTSTables() {
        var existing: Set<String> = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, "PRAGMA table_info(documents);", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let nameCStr = sqlite3_column_text(stmt, 1) {
                    existing.insert(String(cString: nameCStr))
                }
            }
        }
        sqlite3_finalize(stmt)
        
        var addedColumns = false
        if !existing.contains("display_title") {
            self.executeSQL("ALTER TABLE documents ADD COLUMN display_title TEXT NOT NULL DEFAULT '';")
            addedColumns = true
        }
        if !existing.contains("excerpt") {
            self.executeSQL("ALTER TABLE documents ADD COLUMN excerpt TEXT NOT NULL DEFAULT '';")
            addedColumns = true
        }
        if !existing.contains("char_count") {
            self.executeSQL("ALTER TABLE documents ADD COLUMN char_count INTEGER NOT NULL DEFAULT 0;")
            addedColumns = true
        }
        if !existing.contains("topic_cluster") {
            self.executeSQL("ALTER TABLE documents ADD COLUMN topic_cluster TEXT NOT NULL DEFAULT '';")
            addedColumns = true
        }
        if !existing.contains("is_pinned") {
            self.executeSQL("ALTER TABLE documents ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0;")
            self.executeSQL("UPDATE documents SET is_pinned = 1 WHERE lifecycle_stage = 'canonical';")
            addedColumns = true
        }
        if !existing.contains("disk_mtime") {
            self.executeSQL("ALTER TABLE documents ADD COLUMN disk_mtime REAL;")
            addedColumns = true
        }
        
        self.executeSQL("""
        CREATE INDEX IF NOT EXISTS idx_documents_triage_covering ON documents(
            deleted_at,
            lifecycle_stage,
            is_pinned DESC,
            updated_at DESC,
            id,
            title,
            display_title,
            file_path,
            syntax,
            char_count,
            topic_cluster,
            group_name,
            excerpt,
            digest_summary,
            compacted_into_id,
            derived_from_json,
            disk_mtime
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS documents_fts USING fts5(
            doc_id UNINDEXED,
            title,
            display_title,
            topic_cluster,
            file_path,
            content,
            tokenize = 'unicode61 remove_diacritics 2',
            prefix = '2 3 4'
        );
        CREATE TABLE IF NOT EXISTS document_revisions (
            revision_id TEXT PRIMARY KEY,
            batch_id TEXT NOT NULL,
            batch_label TEXT NOT NULL DEFAULT '',
            doc_id TEXT NOT NULL,
            file_path TEXT,
            syntax TEXT NOT NULL DEFAULT 'Plain Text',
            previous_title TEXT NOT NULL,
            previous_content TEXT NOT NULL,
            previous_topic TEXT NOT NULL DEFAULT '',
            previous_stage TEXT NOT NULL DEFAULT 'inbox',
            previous_pinned INTEGER NOT NULL DEFAULT 0,
            previous_digest TEXT NOT NULL DEFAULT '',
            previous_derived_json TEXT NOT NULL DEFAULT '[]',
            previous_compacted_into TEXT,
            was_trashed INTEGER NOT NULL DEFAULT 0,
            was_created_new INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_doc_revisions_batch ON document_revisions(batch_id, created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_doc_revisions_doc ON document_revisions(doc_id, created_at DESC);
        """)
        
        self.backfillTriageProjectionsAndFTSIfNeeded(forceProjectionBackfill: addedColumns)
    }
    
    
    /// Backfills missing metadata projections and ensures `documents_fts` matches `documents`.
    func backfillTriageProjectionsAndFTSIfNeeded(forceProjectionBackfill: Bool = false) {
        var needsMetaRows: [(id: String, title: String, path: String?, syntax: String, group: String, content: String)] = []
        let checkSQL = forceProjectionBackfill
            ? "SELECT id, title, file_path, syntax, COALESCE(group_name, ''), content FROM documents;"
            : """
              SELECT id, title, file_path, syntax, COALESCE(group_name, ''), content
              FROM documents
              WHERE (char_count = 0 AND LENGTH(content) > 0)
                 OR (display_title = '' AND LENGTH(title) > 0)
                 OR (LENGTH(display_title) >= 4 AND SUBSTR(excerpt, 1, LENGTH(display_title)) = display_title);
              """
        
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, checkSQL, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idC = sqlite3_column_text(stmt, 0),
                      let titleC = sqlite3_column_text(stmt, 1),
                      let synC = sqlite3_column_text(stmt, 3),
                      let grpC = sqlite3_column_text(stmt, 4),
                      let bodyC = sqlite3_column_text(stmt, 5)
                else { continue }
                let path = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
                needsMetaRows.append((
                    String(cString: idC),
                    String(cString: titleC),
                    path,
                    String(cString: synC),
                    String(cString: grpC),
                    String(cString: bodyC)
                ))
            }
        }
        sqlite3_finalize(stmt)
        
        if !needsMetaRows.isEmpty {
            let existingGroups = self.documentGroups
            self.withTransaction {
                let updSQL = """
                UPDATE documents
                SET display_title = ?, excerpt = ?, char_count = ?, topic_cluster = ?, content_fingerprint = ?
                WHERE id = ?;
                """
                var updStmt: OpaquePointer?
                if sqlite3_prepare_v2(self.db, updSQL, -1, &updStmt, nil) == SQLITE_OK {
                    for row in needsMetaRows {
                        let meta = IncrementalTopicClusterer.computeMeta(
                            title: row.title,
                            filePath: row.path,
                            syntax: row.syntax,
                            explicitGroup: row.group,
                            content: row.content,
                            knownClusters: existingGroups
                        )
                        sqlite3_reset(updStmt)
                        sqlite3_clear_bindings(updStmt)
                        sqlite3_bind_text(updStmt, 1, meta.displayTitle, -1, self.transientDestructor)
                        sqlite3_bind_text(updStmt, 2, meta.excerpt, -1, self.transientDestructor)
                        sqlite3_bind_int(updStmt, 3, Int32(meta.charCount))
                        sqlite3_bind_text(updStmt, 4, meta.topicCluster, -1, self.transientDestructor)
                        sqlite3_bind_text(updStmt, 5, meta.contentFingerprint, -1, self.transientDestructor)
                        sqlite3_bind_text(updStmt, 6, row.id, -1, self.transientDestructor)
                        sqlite3_step(updStmt)
                    }
                }
                sqlite3_finalize(updStmt)
            }
        }
        
        let docCount = self.scalarInt("SELECT COUNT(*) FROM documents WHERE id NOT LIKE 'weekly:%';")
        let ftsCount = self.scalarInt("SELECT COUNT(*) FROM documents_fts;")
        if docCount != ftsCount || !needsMetaRows.isEmpty {
            self.rebuildDocumentsFTSIndex()
        }
    }
    
    
    /// Rebuilds the entire `documents_fts` inverted index cleanly inside one transaction.
    func rebuildDocumentsFTSIndex() {
        var rows: [(id: String, title: String, display: String, topic: String, path: String, content: String)] = []
        let sql = """
        SELECT id, title, display_title, COALESCE(NULLIF(topic_cluster, ''), group_name), COALESCE(file_path, ''), content
        FROM documents
        WHERE id NOT LIKE 'weekly:%';
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idC = sqlite3_column_text(stmt, 0),
                      let titleC = sqlite3_column_text(stmt, 1),
                      let dispC = sqlite3_column_text(stmt, 2),
                      let topC = sqlite3_column_text(stmt, 3),
                      let pathC = sqlite3_column_text(stmt, 4),
                      let bodyC = sqlite3_column_text(stmt, 5)
                else { continue }
                rows.append((
                    String(cString: idC),
                    String(cString: titleC),
                    String(cString: dispC),
                    String(cString: topC),
                    String(cString: pathC),
                    String(cString: bodyC)
                ))
            }
        }
        sqlite3_finalize(stmt)
        
        self.withTransaction {
            self.executeSQL("DELETE FROM documents_fts;")
            let insSQL = "INSERT INTO documents_fts (doc_id, title, display_title, topic_cluster, file_path, content) VALUES (?, ?, ?, ?, ?, ?);"
            var insStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, insSQL, -1, &insStmt, nil) == SQLITE_OK {
                for row in rows {
                    sqlite3_reset(insStmt)
                    sqlite3_clear_bindings(insStmt)
                    sqlite3_bind_text(insStmt, 1, row.id, -1, self.transientDestructor)
                    sqlite3_bind_text(insStmt, 2, FTS5TokenizerHelper.segmentForFTS(row.title), -1, self.transientDestructor)
                    sqlite3_bind_text(insStmt, 3, FTS5TokenizerHelper.segmentForFTS(row.display), -1, self.transientDestructor)
                    sqlite3_bind_text(insStmt, 4, FTS5TokenizerHelper.segmentForFTS(row.topic), -1, self.transientDestructor)
                    sqlite3_bind_text(insStmt, 5, FTS5TokenizerHelper.segmentForFTS(row.path), -1, self.transientDestructor)
                    sqlite3_bind_text(insStmt, 6, FTS5TokenizerHelper.segmentForFTS(row.content), -1, self.transientDestructor)
                    sqlite3_step(insStmt)
                }
            }
            sqlite3_finalize(insStmt)
        }
    }
    
    
    /// Incrementally updates a single document's FTS5 inverted-index row (`< 0.2ms`).
    func upsertDocumentFTSRow(
        docID: String,
        title: String,
        displayTitle: String,
        topicCluster: String,
        filePath: String?,
        content: String
    ) {
        guard !docID.hasPrefix("weekly:") else { return }
        self.removeDocumentFTSRow(docID: docID)
        let insSQL = "INSERT INTO documents_fts (doc_id, title, display_title, topic_cluster, file_path, content) VALUES (?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, insSQL, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, docID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, FTS5TokenizerHelper.segmentForFTS(title), -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, FTS5TokenizerHelper.segmentForFTS(displayTitle), -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, FTS5TokenizerHelper.segmentForFTS(topicCluster), -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, FTS5TokenizerHelper.segmentForFTS(filePath ?? ""), -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, FTS5TokenizerHelper.segmentForFTS(content), -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func removeDocumentFTSRow(docID: String) {
        let delSQL = "DELETE FROM documents_fts WHERE doc_id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, delSQL, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, docID, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    /// Refreshes FTS5 metadata columns for `docID` by reading its current row in SQLite.
    func refreshDocumentFTSFromStoredRow(docID: String) {
        let sql = """
        SELECT id, title, display_title, COALESCE(NULLIF(topic_cluster, ''), group_name), file_path, content
        FROM documents WHERE id = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        var payload: (String, String, String, String, String?, String)?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, docID, -1, self.transientDestructor)
            if sqlite3_step(stmt) == SQLITE_ROW,
               let idC = sqlite3_column_text(stmt, 0),
               let titleC = sqlite3_column_text(stmt, 1),
               let dispC = sqlite3_column_text(stmt, 2),
               let topC = sqlite3_column_text(stmt, 3),
               let bodyC = sqlite3_column_text(stmt, 5)
            {
                let path = sqlite3_column_text(stmt, 4).map { String(cString: $0) }
                payload = (
                    String(cString: idC),
                    String(cString: titleC),
                    String(cString: dispC),
                    String(cString: topC),
                    path,
                    String(cString: bodyC)
                )
            }
        }
        sqlite3_finalize(stmt)
        if let p = payload {
            self.upsertDocumentFTSRow(docID: p.0, title: p.1, displayTitle: p.2, topicCluster: p.3, filePath: p.4, content: p.5)
        }
    }
    
    
    // MARK: Covering-Index Projection Queries (No LIMIT 200/300 Truncation, Zero Content Reads)
    
    /// Reads all document metadata projections strictly via `idx_documents_triage_covering` without touching `content` blobs.
    func fetchAllDocumentProjections() -> [DocumentMetadataProjection] {
        let sql = """
        SELECT \(Self.coveringProjectionColumns)
        FROM documents INDEXED BY idx_documents_triage_covering
        WHERE id NOT LIKE 'weekly:%';
        """
        var items: [DocumentMetadataProjection] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let row = Self.decodeProjectionRow(stmt) {
                    items.append(row)
                }
            }
        } else {
            // Fallback without INDEXED BY hint if a custom test altered index layout
            sqlite3_finalize(stmt)
            stmt = nil
            let fallbackSQL = "SELECT \(Self.coveringProjectionColumns) FROM documents WHERE id NOT LIKE 'weekly:%';"
            if sqlite3_prepare_v2(self.db, fallbackSQL, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let row = Self.decodeProjectionRow(stmt) {
                        items.append(row)
                    }
                }
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    /// Returns `EXPLAIN QUERY PLAN` output for `fetchAllDocumentProjections` so tests can formally verify `USING COVERING INDEX`.
    func explainDocumentProjectionQueryPlan() -> String {
        let sql = """
        EXPLAIN QUERY PLAN
        SELECT \(Self.coveringProjectionColumns)
        FROM documents INDEXED BY idx_documents_triage_covering
        WHERE id NOT LIKE 'weekly:%';
        """
        var details: [String] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let detailC = sqlite3_column_text(stmt, 3) {
                    details.append(String(cString: detailC))
                }
            }
        }
        sqlite3_finalize(stmt)
        return details.joined(separator: "\n")
    }
    
    
    /// Searches the `documents_fts` inverted index with BM25 ranking and snippet extraction (`< 1ms`).
    func searchDocumentsFTS(query: String, limit: Int = 500) -> [String: DocumentFTSSearchHit] {
        guard let matchExpr = FTS5TokenizerHelper.compileMatchExpression(from: query) else {
            return [:]
        }
        let sql = """
        SELECT doc_id,
               bm25(documents_fts, 0.0, 12.0, 10.0, 5.0, 3.0, 1.0) AS rank_score,
               snippet(documents_fts, 5, '«', '»', '…', 20)
        FROM documents_fts
        WHERE documents_fts MATCH ?
        ORDER BY rank_score ASC
        LIMIT ?;
        """
        var results: [String: DocumentFTSSearchHit] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, matchExpr, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 2, Int32(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idC = sqlite3_column_text(stmt, 0) else { continue }
                let docID = String(cString: idC)
                let rawBM25 = sqlite3_column_double(stmt, 1) // negative in FTS5 (more negative = better)
                let rawSnippet = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                let hitMarkers = max(1, rawSnippet.filter { $0 == "«" }.count)
                let cleanedSnippet = FTS5TokenizerHelper.despaceSnippet(rawSnippet)
                let intScore = max(10, Int((-rawBM25 * 100.0).rounded()))
                results[docID] = DocumentFTSSearchHit(
                    id: docID,
                    score: intScore,
                    totalHits: hitMarkers,
                    snippet: cleanedSnippet.isEmpty ? nil : cleanedSnippet
                )
            }
        }
        sqlite3_finalize(stmt)
        return results
    }
    
    
    // MARK: Lazy Single-Document Body Read & Disk Mtime Reconciliation
    
    /// Fetches only one document's `content` column on demand (`SELECT content ... LIMIT 1`).
    func fetchDocumentBodyOnly(id: String, filePath: String? = nil) -> String? {
        let cleanID = id.hasPrefix("doc:") ? String(id.dropFirst(4)) : id
        let prefixedID = "doc:\(cleanID)"
        let sql: String = if let filePath, !filePath.isEmpty {
            "SELECT content FROM documents WHERE id = ? OR id = ? OR id = ? OR file_path = ? ORDER BY updated_at DESC LIMIT 1;"
        } else {
            "SELECT content FROM documents WHERE id = ? OR id = ? OR id = ? ORDER BY updated_at DESC LIMIT 1;"
        }
        var stmt: OpaquePointer?
        var body: String?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, cleanID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, prefixedID, -1, self.transientDestructor)
            if let filePath, !filePath.isEmpty {
                sqlite3_bind_text(stmt, 4, filePath, -1, self.transientDestructor)
            }
            if sqlite3_step(stmt) == SQLITE_ROW, let bodyC = sqlite3_column_text(stmt, 0) {
                body = String(cString: bodyC)
            }
        }
        sqlite3_finalize(stmt)
        return body
    }
    
    
    /// Reads only the leading character slice (`SUBSTR(content, 1, maxChars)`) for lightweight Gallery paper thumbnails.
    func fetchDocumentPreviewPrefix(id: String, filePath: String? = nil, maxChars: Int = 960) -> String? {
        let cleanID = id.hasPrefix("doc:") ? String(id.dropFirst(4)) : id
        let prefixedID = "doc:\(cleanID)"
        let clamped = Int32(max(120, min(4_000, maxChars)))
        let sql: String = if let filePath, !filePath.isEmpty {
            "SELECT SUBSTR(content, 1, ?) FROM documents WHERE id = ? OR id = ? OR id = ? OR file_path = ? ORDER BY updated_at DESC LIMIT 1;"
        } else {
            "SELECT SUBSTR(content, 1, ?) FROM documents WHERE id = ? OR id = ? OR id = ? ORDER BY updated_at DESC LIMIT 1;"
        }
        var stmt: OpaquePointer?
        var prefixText: String?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int(stmt, 1, clamped)
            sqlite3_bind_text(stmt, 2, id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, cleanID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, prefixedID, -1, self.transientDestructor)
            if let filePath, !filePath.isEmpty {
                sqlite3_bind_text(stmt, 5, filePath, -1, self.transientDestructor)
            }
            if sqlite3_step(stmt) == SQLITE_ROW, let textC = sqlite3_column_text(stmt, 0) {
                prefixText = String(cString: textC)
            }
        }
        sqlite3_finalize(stmt)
        return prefixText
    }
    
    
    /// Lazily loads a single document's body for previewing and reconciles external disk modifications (`mtime`) or deletions.
    func resolveDocumentBody(
        for projection: DocumentMetadataProjection,
        liveOpenContent: String? = nil
    ) -> ResolvedDocumentBody {
        let canonicalID = DocumentCenterState.canonicalKey(filePath: projection.filePath, rawID: projection.id)
        if let liveOpenContent {
            return ResolvedDocumentBody(
                docID: canonicalID,
                content: liveOpenContent,
                syncState: .liveOpenBuffer,
                updatedAt: projection.updatedAt
            )
        }
        
        let storedBody = self.fetchDocumentBodyOnly(id: projection.id, filePath: projection.filePath) ?? ""
        guard let filePath = projection.filePath, !filePath.isEmpty else {
            return ResolvedDocumentBody(
                docID: canonicalID,
                content: storedBody,
                syncState: .scratchpad,
                updatedAt: projection.updatedAt
            )
        }
        
        guard FileManager.default.fileExists(atPath: filePath) else {
            return ResolvedDocumentBody(
                docID: canonicalID,
                content: storedBody,
                syncState: .missingOnDisk,
                updatedAt: projection.updatedAt
            )
        }
        
        let attrs = try? FileManager.default.attributesOfItem(atPath: filePath)
        let fsModDate = (attrs?[.modificationDate] as? Date)
        let fsMtime = fsModDate?.timeIntervalSince1970
        
        let recordedMtime = projection.diskMtime
        let needsDiskCheck: Bool = if let fsMtime {
            if let recordedMtime {
                abs(fsMtime - recordedMtime) > 0.5
            } else {
                fsMtime > projection.updatedAt.timeIntervalSince1970 + 0.5
            }
        } else {
            false
        }
        
        guard needsDiskCheck, let diskText = Self.readTextFileWithFallbackEncodings(atPath: filePath) else {
            if recordedMtime == nil, let fsMtime {
                self.updateRecordedDiskMtime(fsMtime, forDocID: projection.id)
            }
            return ResolvedDocumentBody(
                docID: canonicalID,
                content: storedBody,
                syncState: .inSync,
                updatedAt: fsModDate ?? projection.updatedAt
            )
        }
        
        if diskText != storedBody {
            self.reconcileExternalDiskChange(
                projection: projection,
                freshContent: diskText,
                diskMtime: fsMtime ?? Date().timeIntervalSince1970
            )
            return ResolvedDocumentBody(
                docID: canonicalID,
                content: diskText,
                syncState: .reconciledExternalEdit,
                updatedAt: fsModDate ?? Date()
            )
        } else {
            if let fsMtime {
                self.updateRecordedDiskMtime(fsMtime, forDocID: projection.id)
            }
            return ResolvedDocumentBody(
                docID: canonicalID,
                content: storedBody,
                syncState: .inSync,
                updatedAt: fsModDate ?? projection.updatedAt
            )
        }
    }
    
    
    private func reconcileExternalDiskChange(
        projection: DocumentMetadataProjection,
        freshContent: String,
        diskMtime: TimeInterval
    ) {
        let meta = IncrementalTopicClusterer.computeMeta(
            title: projection.rawTitle,
            filePath: projection.filePath,
            syntax: projection.syntax,
            explicitGroup: projection.effectiveTopic,
            content: freshContent,
            knownClusters: self.documentGroups
        )
        let sql = """
        UPDATE documents
        SET content = ?, display_title = ?, excerpt = ?, char_count = ?, topic_cluster = ?,
            content_fingerprint = ?, disk_mtime = ?, updated_at = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, freshContent, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, meta.displayTitle, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, meta.excerpt, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 4, Int32(meta.charCount))
            sqlite3_bind_text(stmt, 5, meta.topicCluster, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, meta.contentFingerprint, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 7, diskMtime)
            sqlite3_bind_double(stmt, 8, diskMtime)
            sqlite3_bind_text(stmt, 9, projection.id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        self.upsertDocumentFTSRow(
            docID: projection.id,
            title: projection.rawTitle,
            displayTitle: meta.displayTitle,
            topicCluster: meta.topicCluster,
            filePath: projection.filePath,
            content: freshContent
        )
        self.invalidateCachedDocumentBlobs()
    }
    
    
    private func updateRecordedDiskMtime(_ mtime: TimeInterval, forDocID docID: String) {
        let sql = "UPDATE documents SET disk_mtime = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, mtime)
            sqlite3_bind_text(stmt, 2, docID, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    private static func readTextFileWithFallbackEncodings(atPath path: String) -> String? {
        let url = URL(filePath: path)
        guard let data = try? Data(contentsOf: url), data.count <= 8_000_000 else { return nil }
        let encodings: [String.Encoding] = [.utf8, .utf16, .cfStringEncodingGB_18030_2000, .isoLatin1]
        for encoding in encodings {
            if let text = String(data: data, encoding: encoding) {
                return text
            }
        }
        return nil
    }
    
    
    // MARK: Pinning & Topic Facet Mutations
    
    func setDocumentPinned(
        id: String,
        filePath: String? = nil,
        isPinned: Bool,
        fallbackTitle: String? = nil,
        fallbackSyntax: String = "Plain Text",
        fallbackContent: String? = nil,
        reloadAfter: Bool = true
    ) {
        let cleanID = id.hasPrefix("doc:") ? String(id.dropFirst(4)) : id
        let prefixedID = "doc:\(cleanID)"
        let targetStage: DocumentLifecycleStage = isPinned ? .canonical : .inbox
        let sql: String = if let filePath, !filePath.isEmpty {
            "UPDATE documents SET is_pinned = ?, lifecycle_stage = CASE WHEN lifecycle_stage = 'archived' THEN ? ELSE ? END WHERE id = ? OR id = ? OR id = ? OR file_path = ?;"
        } else {
            "UPDATE documents SET is_pinned = ?, lifecycle_stage = CASE WHEN lifecycle_stage = 'archived' THEN ? ELSE ? END WHERE id = ? OR id = ? OR id = ?;"
        }
        var changed = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
            sqlite3_bind_text(stmt, 2, targetStage.rawValue, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, targetStage.rawValue, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, cleanID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, prefixedID, -1, self.transientDestructor)
            if let filePath, !filePath.isEmpty {
                sqlite3_bind_text(stmt, 7, filePath, -1, self.transientDestructor)
            }
            sqlite3_step(stmt)
            changed = Int(sqlite3_changes(self.db))
        }
        sqlite3_finalize(stmt)
        
        if changed == 0, let fallbackTitle, let fallbackContent {
            self.saveDocument(id: id, title: fallbackTitle, filePath: filePath, syntax: fallbackSyntax, content: fallbackContent)
            self.setDocumentPinned(id: id, filePath: filePath, isPinned: isPinned, reloadAfter: reloadAfter)
            return
        }
        if reloadAfter {
            self.reloadDocuments()
        }
    }
    
    
    func setDocumentTopicCluster(
        id: String,
        filePath: String? = nil,
        topic: String,
        reloadAfter: Bool = true
    ) {
        let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = (trimmed == "未分组") ? "" : trimmed
        if !resolved.isEmpty {
            _ = self.createDocumentGroup(named: resolved)
        }
        let cleanID = id.hasPrefix("doc:") ? String(id.dropFirst(4)) : id
        let prefixedID = "doc:\(cleanID)"
        let sql: String = if let filePath, !filePath.isEmpty {
            "UPDATE documents SET topic_cluster = ?, group_name = ? WHERE id = ? OR id = ? OR id = ? OR file_path = ?;"
        } else {
            "UPDATE documents SET topic_cluster = ?, group_name = ? WHERE id = ? OR id = ? OR id = ?;"
        }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, resolved, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, resolved, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, cleanID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, prefixedID, -1, self.transientDestructor)
            if let filePath, !filePath.isEmpty {
                sqlite3_bind_text(stmt, 6, filePath, -1, self.transientDestructor)
            }
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        self.refreshDocumentFTSFromStoredRow(docID: id)
        if reloadAfter {
            self.reloadDocuments()
        }
    }
    
    
    // MARK: Persistent Document Revision History & Atomic Batch Undo
    
    func recordDocumentRevision(_ entry: DocumentRevisionRecord) {
        let sql = """
        INSERT OR REPLACE INTO document_revisions (
            revision_id, batch_id, batch_label, doc_id, file_path, syntax,
            previous_title, previous_content, previous_topic, previous_stage,
            previous_pinned, previous_digest, previous_derived_json, previous_compacted_into,
            was_trashed, was_created_new, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, entry.revisionID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, entry.batchID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, entry.batchLabel, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, entry.docID, -1, self.transientDestructor)
            if let path = entry.filePath {
                sqlite3_bind_text(stmt, 5, path, -1, self.transientDestructor)
            } else {
                sqlite3_bind_null(stmt, 5)
            }
            sqlite3_bind_text(stmt, 6, entry.syntax, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 7, entry.previousTitle, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 8, entry.previousContent, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 9, entry.previousTopic, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 10, entry.previousStage.rawValue, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 11, entry.previousPinned ? 1 : 0)
            sqlite3_bind_text(stmt, 12, entry.previousDigest, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 13, entry.previousDerivedJSON, -1, self.transientDestructor)
            if let into = entry.previousCompactedInto {
                sqlite3_bind_text(stmt, 14, into, -1, self.transientDestructor)
            } else {
                sqlite3_bind_null(stmt, 14)
            }
            sqlite3_bind_int(stmt, 15, entry.wasTrashed ? 1 : 0)
            sqlite3_bind_int(stmt, 16, entry.wasCreatedNew ? 1 : 0)
            sqlite3_bind_double(stmt, 17, entry.createdAt.timeIntervalSince1970)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func latestRevisionBatchSummary() -> DocumentRevisionBatchSummary? {
        let sql = """
        SELECT batch_id, MAX(batch_label), COUNT(*), MAX(created_at)
        FROM document_revisions
        GROUP BY batch_id
        ORDER BY MAX(created_at) DESC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        var summary: DocumentRevisionBatchSummary?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK,
           sqlite3_step(stmt) == SQLITE_ROW,
           let bidC = sqlite3_column_text(stmt, 0)
        {
            let label = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let count = Int(sqlite3_column_int(stmt, 2))
            let ts = sqlite3_column_double(stmt, 3)
            summary = DocumentRevisionBatchSummary(
                batchID: String(cString: bidC),
                label: label,
                entryCount: count,
                createdAt: Date(timeIntervalSince1970: ts)
            )
        }
        sqlite3_finalize(stmt)
        return summary
    }
    
    
    func fetchRevisions(forDocID docID: String, limit: Int = 30) -> [DocumentRevisionRecord] {
        let cleanID = docID.hasPrefix("doc:") ? String(docID.dropFirst(4)) : docID
        let prefixedID = "doc:\(cleanID)"
        let sql = """
        SELECT revision_id, batch_id, batch_label, doc_id, file_path, syntax,
               previous_title, previous_content, previous_topic, previous_stage,
               previous_pinned, previous_digest, previous_derived_json, previous_compacted_into,
               was_trashed, was_created_new, created_at
        FROM document_revisions
        WHERE (doc_id = ? OR doc_id = ? OR doc_id = ?) AND was_created_new = 0
        ORDER BY created_at DESC
        LIMIT ?;
        """
        var list: [DocumentRevisionRecord] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, docID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, cleanID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, prefixedID, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 4, Int32(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let rec = Self.decodeRevisionRow(stmt) {
                    list.append(rec)
                }
            }
        }
        sqlite3_finalize(stmt)
        return list
    }
    
    
    func fetchRevisions(forBatchID batchID: String) -> [DocumentRevisionRecord] {
        let sql = """
        SELECT revision_id, batch_id, batch_label, doc_id, file_path, syntax,
               previous_title, previous_content, previous_topic, previous_stage,
               previous_pinned, previous_digest, previous_derived_json, previous_compacted_into,
               was_trashed, was_created_new, created_at
        FROM document_revisions
        WHERE batch_id = ?
        ORDER BY created_at ASC;
        """
        var list: [DocumentRevisionRecord] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, batchID, -1, self.transientDestructor)
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let rec = Self.decodeRevisionRow(stmt) {
                    list.append(rec)
                }
            }
        }
        sqlite3_finalize(stmt)
        return list
    }
    
    
    /// Atomically rolls back an entire persisted triage batch (surviving app restarts) and deletes that batch record.
    @discardableResult
    func rollbackRevisionBatch(
        batchID: String,
        onRestoreLiveDoc: ((DocumentRevisionRecord) -> Void)? = nil
    ) -> Bool {
        let entries = self.fetchRevisions(forBatchID: batchID)
        guard !entries.isEmpty else { return false }
        
        self.withTransaction {
            for entry in entries {
                self.restoreSingleRevisionRecord(entry, onRestoreLiveDoc: onRestoreLiveDoc, reloadAfter: false)
            }
            let delSQL = "DELETE FROM document_revisions WHERE batch_id = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, delSQL, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, batchID, -1, self.transientDestructor)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        }
        self.reloadDocuments()
        return true
    }
    
    
    /// Restores one document to a specific historical revision snapshot.
    func restoreSingleRevisionRecord(
        _ entry: DocumentRevisionRecord,
        onRestoreLiveDoc: ((DocumentRevisionRecord) -> Void)? = nil,
        reloadAfter: Bool = true
    ) {
        if entry.wasCreatedNew {
            self.permanentlyDeleteDocument(id: entry.docID, filePath: nil)
            return
        }
        if entry.wasTrashed {
            self.restoreDocument(id: entry.docID, filePath: entry.filePath)
        }
        onRestoreLiveDoc?(entry)
        self.saveDocument(
            id: entry.docID,
            title: entry.previousTitle,
            filePath: entry.filePath,
            syntax: entry.syntax,
            content: entry.previousContent,
            groupName: entry.previousTopic
        )
        self.setDocumentLifecycle(
            id: entry.docID,
            filePath: entry.filePath,
            stage: entry.previousStage,
            compactedIntoID: .some(entry.previousCompactedInto),
            digestSummary: entry.previousDigest,
            derivedFromJSON: entry.previousDerivedJSON,
            reloadAfter: false
        )
        self.setDocumentPinned(
            id: entry.docID,
            filePath: entry.filePath,
            isPinned: entry.previousPinned,
            reloadAfter: false
        )
        if reloadAfter {
            self.reloadDocuments()
        }
    }
    
    
    // MARK: Private Row Decoders
    
    private func scalarInt(_ sql: String) -> Int {
        var value = 0
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK,
           sqlite3_step(stmt) == SQLITE_ROW
        {
            value = Int(sqlite3_column_int(stmt, 0))
        }
        sqlite3_finalize(stmt)
        return value
    }
    
    
    private static func decodeProjectionRow(_ stmt: OpaquePointer?) -> DocumentMetadataProjection? {
        guard let stmt,
              let idC = sqlite3_column_text(stmt, 0),
              let titleC = sqlite3_column_text(stmt, 1),
              let synC = sqlite3_column_text(stmt, 4)
        else { return nil }
        
        let displayTitle = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
        let filePath = sqlite3_column_text(stmt, 3).map { String(cString: $0) }
        let charCount = Int(sqlite3_column_int(stmt, 5))
        let updatedTS = sqlite3_column_double(stmt, 6)
        let deletedAt: Date? = sqlite3_column_type(stmt, 7) == SQLITE_NULL
            ? nil
            : {
                let ts = sqlite3_column_double(stmt, 7)
                return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
            }()
        let stageRaw = sqlite3_column_text(stmt, 8).map { String(cString: $0) } ?? DocumentLifecycleStage.inbox.rawValue
        let isPinned = sqlite3_column_int(stmt, 9) != 0 || stageRaw == DocumentLifecycleStage.canonical.rawValue
        let topicCluster = sqlite3_column_text(stmt, 10).map { String(cString: $0) } ?? ""
        let groupName = sqlite3_column_text(stmt, 11).map { String(cString: $0) } ?? ""
        let excerpt = sqlite3_column_text(stmt, 12).map { String(cString: $0) } ?? ""
        let digest = sqlite3_column_text(stmt, 13).map { String(cString: $0) } ?? ""
        let compactedInto: String? = {
            guard let ptr = sqlite3_column_text(stmt, 14) else { return nil }
            let val = String(cString: ptr)
            return val.isEmpty ? nil : val
        }()
        let derivedJSON = sqlite3_column_text(stmt, 15).map { String(cString: $0) } ?? "[]"
        let diskMtime: TimeInterval? = sqlite3_column_type(stmt, 16) == SQLITE_NULL
            ? nil
            : sqlite3_column_double(stmt, 16)
        
        return DocumentMetadataProjection(
            id: String(cString: idC),
            rawTitle: String(cString: titleC),
            displayTitle: displayTitle,
            filePath: filePath,
            syntax: String(cString: synC),
            charCount: charCount,
            updatedAt: Date(timeIntervalSince1970: updatedTS),
            deletedAt: deletedAt,
            lifecycleStage: DocumentLifecycleStage(rawValue: stageRaw) ?? .inbox,
            isPinned: isPinned,
            topicCluster: topicCluster,
            groupName: groupName,
            excerpt: excerpt,
            digestSummary: digest,
            compactedIntoID: compactedInto,
            derivedFromJSON: derivedJSON,
            diskMtime: diskMtime
        )
    }
    
    
    private static func decodeRevisionRow(_ stmt: OpaquePointer?) -> DocumentRevisionRecord? {
        guard let stmt,
              let revC = sqlite3_column_text(stmt, 0),
              let batchC = sqlite3_column_text(stmt, 1),
              let docC = sqlite3_column_text(stmt, 3),
              let synC = sqlite3_column_text(stmt, 5),
              let titleC = sqlite3_column_text(stmt, 6),
              let bodyC = sqlite3_column_text(stmt, 7)
        else { return nil }
        
        let label = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
        let path = sqlite3_column_text(stmt, 4).map { String(cString: $0) }
        let topic = sqlite3_column_text(stmt, 8).map { String(cString: $0) } ?? ""
        let stageRaw = sqlite3_column_text(stmt, 9).map { String(cString: $0) } ?? "inbox"
        let pinned = sqlite3_column_int(stmt, 10) != 0
        let digest = sqlite3_column_text(stmt, 11).map { String(cString: $0) } ?? ""
        let derived = sqlite3_column_text(stmt, 12).map { String(cString: $0) } ?? "[]"
        let into = sqlite3_column_text(stmt, 13).map { String(cString: $0) }
        let wasTrashed = sqlite3_column_int(stmt, 14) != 0
        let wasCreated = sqlite3_column_int(stmt, 15) != 0
        let ts = sqlite3_column_double(stmt, 16)
        
        return DocumentRevisionRecord(
            revisionID: String(cString: revC),
            batchID: String(cString: batchC),
            batchLabel: label,
            docID: String(cString: docC),
            filePath: path,
            syntax: String(cString: synC),
            previousTitle: String(cString: titleC),
            previousContent: String(cString: bodyC),
            previousTopic: topic,
            previousStage: DocumentLifecycleStage(rawValue: stageRaw) ?? .inbox,
            previousPinned: pinned,
            previousDigest: digest,
            previousDerivedJSON: derived,
            previousCompactedInto: into,
            wasTrashed: wasTrashed,
            wasCreatedNew: wasCreated,
            createdAt: Date(timeIntervalSince1970: ts)
        )
    }
}


extension String.Encoding {
    
    fileprivate static var cfStringEncodingGB_18030_2000: String.Encoding {
        let cfEnc = CFStringEncodings.GB_18030_2000
        let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue))
        return String.Encoding(rawValue: nsEnc)
    }
}
