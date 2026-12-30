//
//  CotDatabaseRecordCodec.swift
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

// MARK: - Pure Nonisolated Database Value Models

/// One calibrated policy knob: a persisted number with a shipped default and a legal range.
nonisolated enum PolicyKnob {

    static func double(raw: String?, fallback: Double, range: ClosedRange<Double>) -> Double {
        guard let raw else { return fallback }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }


    static func int(raw: String?, fallback: Int, range: ClosedRange<Int>) -> Int {
        guard let raw else { return fallback }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Int(trimmed) else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }


    /// Canonical persisted form: no locale, no trailing zeros that would read back differently.
    static func text(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(value)
    }
}


/// A stored document snapshot inside the local SQLite database.
nonisolated struct StoredDocumentRecord: Identifiable, Codable, Sendable, Equatable {

    var id: String
    var title: String
    var filePath: String?
    var syntax: String
    var content: String
    var highlightsJSON: String
    var updatedAt: Date
    var groupName: String = ""
    var deletedAt: Date?
    var createdAt: Date? = nil
    var lifecycleStage: DocumentLifecycleStage = .inbox
    var derivedFromJSON: String = "[]"
    var compactedIntoID: String? = nil
    var digestSummary: String = ""
    var contentFingerprint: String = ""
}


/// A stored historical or generated weekly report inside the local SQLite database.
nonisolated struct StoredWeeklyReport: Identifiable, Codable, Sendable, Equatable {

    var id: String
    var periodLabel: String
    var yearMonth: String
    var title: String
    var content: String
    var sourcePath: String?
    var isEnhanced: Bool
    var createdAt: Date
    var updatedAt: Date
}


/// A single tab entry inside a window's persisted pane/tab session.
nonisolated struct PersistedPaneTabItem: Codable, Sendable, Equatable {

    var title: String
    var filePath: String?
    var syntax: String
    var content: String
    var isPinned: Bool
    var paneIndex: Int
    var highlightsJSON: String?
    var databaseID: String? = nil
    var boardState: PaneBoardState? = nil
}


/// A recursive node representing either a split container or a leaf editor pane.
nonisolated indirect enum PersistedLayoutNode: Codable, Sendable, Equatable {

    case split(isVertical: Bool, children: [PersistedLayoutNode], weights: [Double])
    case pane(tabs: [PersistedPaneTabItem], selectedTabIndex: Int, showsLineNumber: Bool)
}


/// The full persisted layout of a single document window.
nonisolated struct PersistedWindowLayout: Codable, Sendable, Equatable {

    var root: PersistedLayoutNode
    var focusedPaneIndex: Int
    var windowFrame: String?
}


/// The persisted workspace session across all open document windows.
nonisolated struct PersistedWorkspaceSession: Codable, Sendable, Equatable {

    var windows: [PersistedWindowLayout]
}


/// A single key-value entry in the local database's configuration table.
nonisolated struct DatabaseConfigEntry: Identifiable, Codable, Sendable, Equatable {

    var key: String
    var value: String
    var updatedAt: Date

    var id: String { self.key }
}


/// Portable snapshot of the active local user's profile stored inside `cot_user_data.sqlite3`.
nonisolated struct PortableUserProfileSnapshot: Codable, Sendable, Equatable {

    var displayName: String
    var avatarDataBase64: String?
    var avatarColorHex: String
    var accountKind: String
    var email: String?
    var remoteUserID: String?
    var createdAt: Date


    init(profile: UserProfile) {
        self.displayName = profile.displayName
        self.avatarDataBase64 = profile.avatarData?.base64EncodedString()
        self.avatarColorHex = profile.avatarColorHex
        self.accountKind = profile.accountKind
        self.email = profile.email
        self.remoteUserID = profile.remoteUserID
        self.createdAt = profile.createdAt
    }


    var decodedAvatarData: Data? {
        guard let avatarDataBase64, !avatarDataBase64.isEmpty else { return nil }
        return Data(base64Encoded: avatarDataBase64)
    }
}


/// Lightweight value payload for parsing weekly reports off `@MainActor`.
nonisolated struct CotDatabaseWeeklyReportPayload: Sendable, Equatable {
    let id: String
    let periodLabel: String
    let yearMonth: String
    let title: String
    let content: String
    let sourcePath: String?
    let isEnhanced: Bool
    let modifiedAt: Date?
}


// MARK: - CotDatabaseRecordCodec Deep Module Seam (<= 3 Entry Points)

nonisolated enum CotDatabaseRecordCodec {

    static let inlineConfigMaxBytes = 4096

    static let documentSelectColumns = """
        id, title, file_path, syntax, content, highlights_json, updated_at,
        COALESCE(group_name, ''), COALESCE(deleted_at, 0), COALESCE(created_at, updated_at),
        COALESCE(lifecycle_stage, 'inbox'), COALESCE(derived_from_json, '[]'),
        compacted_into_id, COALESCE(digest_summary, ''), COALESCE(content_fingerprint, '')
        """

    struct PayloadFingerprint: Equatable, Hashable, Sendable {
        let fnv1a64: UInt64
        let utf8ByteCount: Int

        var isDeferredLargePayload: Bool {
            self.utf8ByteCount > CotDatabaseRecordCodec.inlineConfigMaxBytes
        }
    }

    struct RowSchema<Record>: Sendable {
        fileprivate let decodeImpl: @Sendable (OpaquePointer) -> Record?
    }

    enum WeeklyReportRequest: Sendable {
        case prepareFromURLs(urls: [URL], knownUpdatedAtBySourcePath: [String: Date])
        case prepareFromZip(zipURL: URL)
        case periodInfo(referenceDate: Date, weekOffset: Int)
        case composeTemplate(author: String, periodLabel: String, fragments: String)
        case normalizeReports(reports: [StoredWeeklyReport], author: String)
    }

    struct NormalizedReportMutation: Sendable, Equatable {
        let id: String
        let periodLabel: String
        let yearMonth: String
        let title: String
        let content: String
        let sourcePath: String?
        let createdAt: Date
    }

    struct WeeklyReportResponse: Sendable {
        var preparedPayloads: [CotDatabaseWeeklyReportPayload] = []
        var periodInfo: (periodLabel: String, yearMonth: String, displayRange: String)? = nil
        var templateMarkdown: String = ""
        var normalizedMutations: [NormalizedReportMutation] = []
    }


    /// Entry Point 1: Deterministic 64-bit FNV-1a payload fingerprint & byte-size classifier for O(1) no-op write elision.
    static func fingerprint(_ text: String) -> PayloadFingerprint {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        var count = 0
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
            count += 1
        }
        return PayloadFingerprint(fnv1a64: hash, utf8ByteCount: count)
    }


    /// Entry Point 2: Type-safe pure SQLite row decoder across all primary CotLocalDatabase record schemas.
    static func decodeRow<Record>(_ schema: RowSchema<Record>, statement: OpaquePointer?) -> Record? {
        guard let statement else { return nil }
        return schema.decodeImpl(statement)
    }


    /// Entry Point 3: Pure off-thread weekly-report archive extractor, period solver, Markdown template builder, and normalizer.
    static func resolveWeeklyReports(_ request: WeeklyReportRequest) throws -> WeeklyReportResponse {
        switch request {
            case let .prepareFromURLs(urls, knownDates):
                let payloads = try Self.preparePayloads(fromURLs: urls, knownUpdatedAtBySourcePath: knownDates)
                return WeeklyReportResponse(preparedPayloads: payloads)

            case let .prepareFromZip(zipURL):
                let payloads = try Self.preparePayloads(fromZipURL: zipURL)
                return WeeklyReportResponse(preparedPayloads: payloads)

            case let .periodInfo(referenceDate, weekOffset):
                return WeeklyReportResponse(
                    periodInfo: Self.computeWeekPeriodInfo(for: referenceDate, weekOffset: weekOffset)
                )

            case let .composeTemplate(author, periodLabel, fragments):
                return WeeklyReportResponse(
                    templateMarkdown: Self.buildWeeklyReportTemplate(
                        author: author,
                        periodLabel: periodLabel,
                        fragments: fragments
                    )
                )

            case let .normalizeReports(reports, author):
                return WeeklyReportResponse(
                    normalizedMutations: Self.computeNormalizedMutations(reports: reports, author: author)
                )
        }
    }
}


// MARK: - Typed Row Schemas (Private Implementations Behind `decodeRow`)

nonisolated extension CotDatabaseRecordCodec.RowSchema where Record == StoredDocumentRecord {
    static let storedDocument = Self { stmt in
        CotDatabaseRecordCodec.decodeStoredDocument(stmt)
    }
}

nonisolated extension CotDatabaseRecordCodec.RowSchema where Record == StoredWeeklyReport {
    static let weeklyReport = Self { stmt in
        CotDatabaseRecordCodec.decodeWeeklyReport(stmt)
    }
}

nonisolated extension CotDatabaseRecordCodec.RowSchema where Record == DailyWritingStats {
    static let dailyWritingStats = Self { stmt in
        CotDatabaseRecordCodec.decodeDailyWritingStats(stmt)
    }
}

nonisolated extension CotDatabaseRecordCodec.RowSchema where Record == AIUsageEvent {
    static let aiUsageEvent = Self { stmt in
        CotDatabaseRecordCodec.decodeAIUsageEvent(stmt)
    }
}

nonisolated extension CotDatabaseRecordCodec.RowSchema where Record == DailyAIDigest {
    static let dailyDigest = Self { stmt in
        CotDatabaseRecordCodec.decodeDailyDigest(stmt)
    }
}

nonisolated extension CotDatabaseRecordCodec.RowSchema where Record == UserReminder {
    static let userReminder = Self { stmt in
        CotDatabaseRecordCodec.decodeUserReminder(stmt)
    }
}


// MARK: - Private Row Decoders & Weekly Report Archive Implementations

private nonisolated extension CotDatabaseRecordCodec {

    static func decodeStoredDocument(_ stmt: OpaquePointer) -> StoredDocumentRecord? {
        guard
            let idCStr = sqlite3_column_text(stmt, 0),
            let titleCStr = sqlite3_column_text(stmt, 1),
            let syntaxCStr = sqlite3_column_text(stmt, 3),
            let contentCStr = sqlite3_column_text(stmt, 4),
            let highlightsCStr = sqlite3_column_text(stmt, 5)
        else { return nil }

        let filePath = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
        let ts = sqlite3_column_double(stmt, 6)
        let groupName = sqlite3_column_text(stmt, 7)
            .map { String(cString: $0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let deletedTS = sqlite3_column_double(stmt, 8)
        let createdTS = sqlite3_column_double(stmt, 9)
        let rawStage = sqlite3_column_text(stmt, 10).map { String(cString: $0) }
            ?? DocumentLifecycleStage.inbox.rawValue
        let derivedFromJSON = sqlite3_column_text(stmt, 11).map { String(cString: $0) } ?? "[]"
        let compactedIntoID: String? = {
            guard let intoCStr = sqlite3_column_text(stmt, 12) else { return nil }
            let value = String(cString: intoCStr)
            return value.isEmpty ? nil : value
        }()
        let digestSummary = sqlite3_column_text(stmt, 13).map { String(cString: $0) } ?? ""
        let contentFingerprint = sqlite3_column_text(stmt, 14).map { String(cString: $0) } ?? ""

        return StoredDocumentRecord(
            id: String(cString: idCStr),
            title: String(cString: titleCStr),
            filePath: filePath,
            syntax: String(cString: syntaxCStr),
            content: String(cString: contentCStr),
            highlightsJSON: String(cString: highlightsCStr),
            updatedAt: Date(timeIntervalSince1970: ts),
            groupName: groupName,
            deletedAt: deletedTS > 0 ? Date(timeIntervalSince1970: deletedTS) : nil,
            createdAt: createdTS > 0 ? Date(timeIntervalSince1970: createdTS) : nil,
            lifecycleStage: DocumentLifecycleStage(rawValue: rawStage) ?? .inbox,
            derivedFromJSON: derivedFromJSON,
            compactedIntoID: compactedIntoID,
            digestSummary: digestSummary,
            contentFingerprint: contentFingerprint
        )
    }


    static func decodeWeeklyReport(_ stmt: OpaquePointer) -> StoredWeeklyReport? {
        guard
            let idCStr = sqlite3_column_text(stmt, 0),
            let periodCStr = sqlite3_column_text(stmt, 1),
            let ymCStr = sqlite3_column_text(stmt, 2),
            let titleCStr = sqlite3_column_text(stmt, 3),
            let contentCStr = sqlite3_column_text(stmt, 4)
        else { return nil }

        let sourcePath = sqlite3_column_text(stmt, 5).map { String(cString: $0) }
        let isEnhanced = sqlite3_column_int(stmt, 6) != 0
        let createdTS = sqlite3_column_double(stmt, 7)
        let updatedTS = sqlite3_column_double(stmt, 8)

        return StoredWeeklyReport(
            id: String(cString: idCStr),
            periodLabel: String(cString: periodCStr),
            yearMonth: String(cString: ymCStr),
            title: String(cString: titleCStr),
            content: String(cString: contentCStr),
            sourcePath: sourcePath,
            isEnhanced: isEnhanced,
            createdAt: Date(timeIntervalSince1970: createdTS),
            updatedAt: Date(timeIntervalSince1970: updatedTS)
        )
    }


    static func decodeDailyWritingStats(_ stmt: OpaquePointer) -> DailyWritingStats? {
        guard let keyCStr = sqlite3_column_text(stmt, 0) else { return nil }
        var hourly = Array(repeating: 0, count: 24)
        if let hourlyCStr = sqlite3_column_text(stmt, 12) {
            let raw = String(cString: hourlyCStr)
            if !raw.isEmpty,
               let data = raw.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([Int].self, from: data),
               decoded.count == 24
            {
                hourly = decoded
            }
        }
        return DailyWritingStats(
            dateKey: String(cString: keyCStr),
            typedChars: Int(sqlite3_column_int64(stmt, 1)),
            aiCompletedChars: Int(sqlite3_column_int64(stmt, 2)),
            aiCompletionAccepts: Int(sqlite3_column_int64(stmt, 3)),
            filesCreated: Int(sqlite3_column_int64(stmt, 4)),
            documentsSaved: Int(sqlite3_column_int64(stmt, 5)),
            aiRequests: Int(sqlite3_column_int64(stmt, 6)),
            inputTokens: Int(sqlite3_column_int64(stmt, 7)),
            outputTokens: Int(sqlite3_column_int64(stmt, 8)),
            localHits: Int(sqlite3_column_int64(stmt, 9)),
            localAcceptedChars: Int(sqlite3_column_int64(stmt, 10)),
            maxSingleAcceptChars: Int(sqlite3_column_int64(stmt, 11)),
            hourlyTypedChars: hourly,
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 13))
        )
    }


    static func decodeAIUsageEvent(_ stmt: OpaquePointer) -> AIUsageEvent? {
        guard
            let keyCStr = sqlite3_column_text(stmt, 1),
            let featureCStr = sqlite3_column_text(stmt, 3),
            let modelCStr = sqlite3_column_text(stmt, 4),
            let providerCStr = sqlite3_column_text(stmt, 5)
        else { return nil }
        return AIUsageEvent(
            id: sqlite3_column_int64(stmt, 0),
            dateKey: String(cString: keyCStr),
            timestamp: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
            feature: String(cString: featureCStr),
            model: String(cString: modelCStr),
            provider: String(cString: providerCStr),
            inputTokens: Int(sqlite3_column_int64(stmt, 6)),
            outputTokens: Int(sqlite3_column_int64(stmt, 7)),
            latencyMs: Int(sqlite3_column_int64(stmt, 8)),
            success: sqlite3_column_int(stmt, 9) != 0
        )
    }


    static func decodeDailyDigest(_ stmt: OpaquePointer) -> DailyAIDigest? {
        guard
            let keyCStr = sqlite3_column_text(stmt, 0),
            let summaryCStr = sqlite3_column_text(stmt, 1),
            let topicsCStr = sqlite3_column_text(stmt, 2),
            let focusCStr = sqlite3_column_text(stmt, 3),
            let fpCStr = sqlite3_column_text(stmt, 5),
            let modelCStr = sqlite3_column_text(stmt, 6)
        else { return nil }

        let topicsRaw = String(cString: topicsCStr)
        let topics = topicsRaw.data(using: .utf8).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        return DailyAIDigest(
            dateKey: String(cString: keyCStr),
            summary: String(cString: summaryCStr),
            topics: topics,
            tomorrowFocus: String(cString: focusCStr),
            sourceCharCount: Int(sqlite3_column_int64(stmt, 4)),
            sourceFingerprint: String(cString: fpCStr),
            modelUsed: String(cString: modelCStr),
            generatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
        )
    }


    static func decodeUserReminder(_ stmt: OpaquePointer) -> UserReminder? {
        guard
            let idCStr = sqlite3_column_text(stmt, 0),
            let titleCStr = sqlite3_column_text(stmt, 1),
            let notesCStr = sqlite3_column_text(stmt, 2),
            let dayCStr = sqlite3_column_text(stmt, 4)
        else { return nil }

        let priorityRaw = Int(sqlite3_column_int(stmt, 5))
        let completedTS = sqlite3_column_double(stmt, 8)
        return UserReminder(
            id: String(cString: idCStr),
            title: String(cString: titleCStr),
            notes: String(cString: notesCStr),
            dueDate: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
            dueDayKey: String(cString: dayCStr),
            priority: ReminderPriority(rawValue: priorityRaw) ?? .normal,
            isCompleted: sqlite3_column_int(stmt, 6) != 0,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7)),
            completedAt: completedTS > 0 ? Date(timeIntervalSince1970: completedTS) : nil,
            isPinned: sqlite3_column_int(stmt, 9) != 0,
            hasDeadline: sqlite3_column_int(stmt, 10) != 0
        )
    }


    static func preparePayloads(
        fromURLs urls: [URL],
        knownUpdatedAtBySourcePath: [String: Date]
    ) throws -> [CotDatabaseWeeklyReportPayload] {
        var payloads: [CotDatabaseWeeklyReportPayload] = []
        let fm = FileManager.default

        for url in urls {
            if url.pathExtension.lowercased() == "zip" {
                payloads.append(contentsOf: try Self.preparePayloads(fromZipURL: url))
                continue
            }

            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
                ) {
                    var files: [URL] = []
                    for case let fileURL as URL in enumerator {
                        let name = fileURL.lastPathComponent
                        let lower = name.lowercased()
                        if !name.hasPrefix("._"),
                           !lower.contains("_enhanced"),
                           !name.contains("增强版"),
                           ["md", "txt", "markdown"].contains(fileURL.pathExtension.lowercased())
                        {
                            files.append(fileURL)
                        }
                    }
                    payloads.append(contentsOf: Self.prepareFiles(
                        files,
                        baseFolder: url,
                        knownUpdatedAtBySourcePath: knownUpdatedAtBySourcePath
                    ))
                }
            } else {
                payloads.append(contentsOf: Self.prepareFiles(
                    [url],
                    baseFolder: url.deletingLastPathComponent(),
                    knownUpdatedAtBySourcePath: knownUpdatedAtBySourcePath
                ))
            }
        }
        return payloads
    }


    static func preparePayloads(fromZipURL zipURL: URL) throws -> [CotDatabaseWeeklyReportPayload] {
        guard FileManager.default.fileExists(atPath: zipURL.path) else {
            throw CocoaError(.fileNoSuchFile)
        }

        let listProcess = Process()
        listProcess.executableURL = URL(filePath: "/usr/bin/unzip")
        listProcess.arguments = ["-Z1", zipURL.path]
        let listPipe = Pipe()
        listProcess.standardOutput = listPipe
        listProcess.standardError = Pipe()
        try listProcess.run()
        let listData = listPipe.fileHandleForReading.readDataToEndOfFile()
        listProcess.waitUntilExit()

        guard listProcess.terminationStatus == 0,
              let listOutput = String(data: listData, encoding: .utf8)
        else { throw CocoaError(.fileReadCorruptFile) }

        let entryPaths = listOutput
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { path in
                let lower = path.lowercased()
                return !path.isEmpty
                    && !path.contains("..")
                    && !path.hasPrefix("__MACOSX/")
                    && !URL(filePath: path).lastPathComponent.hasPrefix("._")
                    && !lower.contains("_enhanced")
                    && !path.contains("增强版")
                    && lower.hasSuffix(".md")
            }
        guard !entryPaths.isEmpty else { return [] }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appending(path: "cot_zip_\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let extractProcess = Process()
        extractProcess.executableURL = URL(filePath: "/usr/bin/unzip")
        extractProcess.arguments = ["-qq", "-o", zipURL.path, "-d", tempDir.path]
        extractProcess.standardOutput = Pipe()
        extractProcess.standardError = Pipe()
        try extractProcess.run()
        extractProcess.waitUntilExit()
        guard extractProcess.terminationStatus == 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }

        var payloads: [CotDatabaseWeeklyReportPayload] = []
        payloads.reserveCapacity(entryPaths.count)
        for entryPath in entryPaths {
            let extractedURL = tempDir.appending(path: entryPath)
            guard let content = try? String(contentsOf: extractedURL, encoding: .utf8),
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            let parsed = Self.parseWeeklyReportMetadata(relativePath: entryPath, content: content)
            payloads.append(CotDatabaseWeeklyReportPayload(
                id: parsed.id,
                periodLabel: parsed.periodLabel,
                yearMonth: parsed.yearMonth,
                title: parsed.title,
                content: content,
                sourcePath: entryPath,
                isEnhanced: parsed.isEnhanced,
                modifiedAt: nil
            ))
        }
        return payloads
    }


    static func prepareFiles(
        _ urls: [URL],
        baseFolder: URL,
        knownUpdatedAtBySourcePath: [String: Date]
    ) -> [CotDatabaseWeeklyReportPayload] {
        let basePath = baseFolder.path
        var payloads: [CotDatabaseWeeklyReportPayload] = []
        payloads.reserveCapacity(urls.count)

        for fileURL in urls {
            let name = fileURL.lastPathComponent
            if name.lowercased().contains("_enhanced") || name.contains("增强版") {
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
            let modDate = values?.contentModificationDate
            if let modDate,
               let knownUpdatedAt = knownUpdatedAtBySourcePath[fileURL.path],
               knownUpdatedAt.timeIntervalSince(modDate) > 2.0
            {
                continue
            }
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8),
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }

            let relPath = fileURL.path.hasPrefix(basePath + "/")
                ? String(fileURL.path.dropFirst(basePath.count + 1))
                : fileURL.lastPathComponent
            let parsed = Self.parseWeeklyReportMetadata(relativePath: relPath, content: content)
            payloads.append(CotDatabaseWeeklyReportPayload(
                id: parsed.id,
                periodLabel: parsed.periodLabel,
                yearMonth: parsed.yearMonth,
                title: parsed.title,
                content: content,
                sourcePath: fileURL.path,
                isEnhanced: parsed.isEnhanced,
                modifiedAt: modDate
            ))
        }
        return payloads
    }


    static func computeWeekPeriodInfo(
        for referenceDate: Date,
        weekOffset: Int
    ) -> (periodLabel: String, yearMonth: String, displayRange: String) {
        let calendar = Calendar(identifier: .gregorian)
        let targetDate = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: referenceDate) ?? referenceDate
        let weekday = calendar.component(.weekday, from: targetDate) // 1 = Sun, 2 = Mon
        let daysFromMonday = (weekday == 1) ? 6 : (weekday - 2)
        let monday = calendar.date(byAdding: .day, value: -daysFromMonday, to: targetDate) ?? targetDate
        let friday = calendar.date(byAdding: .day, value: 4, to: monday) ?? monday

        let m = calendar.dateComponents([.year, .month, .day], from: monday)
        let f = calendar.dateComponents([.year, .month, .day], from: friday)
        let my = m.year ?? 1970, mm = m.month ?? 1, md = m.day ?? 1
        let fm = f.month ?? 1, fd = f.day ?? 1

        let periodLabel = String(format: "%04d%02d%02d-%02d%02d", my, mm, md, fm, fd)
        let yearMonth = String(format: "%04d%02d", my, mm)
        let displayRange = String(format: "%02d/%02d - %02d/%02d", mm, md, fm, fd)
        return (periodLabel, yearMonth, displayRange)
    }


    static func buildWeeklyReportTemplate(
        author: String,
        periodLabel: String,
        fragments: String
    ) -> String {
        let trimmedAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthor = trimmedAuthor.isEmpty ? "陈明扬" : trimmedAuthor
        let cleanFragments = fragments.trimmingCharacters(in: .whitespacesAndNewlines)

        let fragmentLines: String = if cleanFragments.isEmpty {
            "1. \n2. "
        } else {
            cleanFragments
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .enumerated()
                .map { idx, line in
                    let stripped = line.replacingOccurrences(of: #"^\d+[\.\、]\s*"#, with: "", options: .regularExpression)
                    return "\(idx + 1). \(stripped)"
                }
                .joined(separator: "\n")
        }

        return """
        # \(cleanAuthor)-周报-\(periodLabel)

        本周主要干了以下几件事：

        1. 
        2. 

        ## 重点事项一

        进展：
        \(fragmentLines)

        卡点：
        1. （无卡点可删除本段）

        ## 下周计划

        1. 
        """
    }


    static func parseWeeklyReportMetadata(
        relativePath: String,
        content: String
    ) -> (id: String, periodLabel: String, yearMonth: String, title: String, isEnhanced: Bool) {
        let cleanPath = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let url = URL(filePath: cleanPath)
        let stem = url.deletingPathExtension().lastPathComponent
        let isEnhanced = stem.lowercased().hasSuffix("_enhanced")
        let basePeriod = isEnhanced ? String(stem.dropLast("_enhanced".count)) : stem

        let components = cleanPath.split(separator: "/").map(String.init)
        var yearMonth = ""
        if components.count >= 2 {
            let parent = components[components.count - 2]
            if parent.count == 6, parent.allSatisfy(\.isNumber) {
                yearMonth = parent
            }
        }

        let lines = content.components(separatedBy: .newlines)
        let headingTitle = lines
            .first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("# ") })?
            .trimmingCharacters(in: .whitespaces)
            .dropFirst(2)
            .trimmingCharacters(in: .whitespaces)

        let title = (headingTitle?.isEmpty == false ? headingTitle! : stem)
            .replacingOccurrences(of: "（增强版）", with: "")
            .replacingOccurrences(of: "(增强版)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if yearMonth.isEmpty {
            if let range = title.range(of: #"(20\d{2})(0[1-9]|1[0-2])"#, options: .regularExpression) {
                yearMonth = String(title[range])
            } else {
                let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
                yearMonth = String(format: "%04d%02d", comps.year ?? 2026, comps.month ?? 1)
            }
        }

        let periodLabel: String = if let range = basePeriod.range(of: #"20\d{6}-\d{4}"#, options: .regularExpression) {
            String(basePeriod[range])
        } else if let range = title.range(of: #"20\d{6}-\d{4}"#, options: .regularExpression) {
            String(title[range])
        } else {
            basePeriod
        }
        let stableID = cleanPath.hasSuffix(".md") ? String(cleanPath.dropLast(3)) : cleanPath
        return (stableID, periodLabel, yearMonth, title, false)
    }


    static func computeNormalizedMutations(
        reports: [StoredWeeklyReport],
        author: String
    ) -> [NormalizedReportMutation] {
        var mutations: [NormalizedReportMutation] = []
        for report in reports {
            var normalizedPeriod = report.periodLabel
                .replacingOccurrences(of: "（增强版）", with: "")
                .replacingOccurrences(of: "(增强版)", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let match = normalizedPeriod.range(of: #"20\d{6}-\d{4}"#, options: .regularExpression) {
                normalizedPeriod = String(normalizedPeriod[match])
            } else if let match = report.title.range(of: #"20\d{6}-\d{4}"#, options: .regularExpression) {
                normalizedPeriod = String(report.title[match])
            }

            var normalizedTitle = report.title
                .replacingOccurrences(of: "（增强版）", with: "")
                .replacingOccurrences(of: "(增强版)", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if normalizedPeriod.range(of: #"^20\d{6}-\d{4}$"#, options: .regularExpression) != nil {
                normalizedTitle = "\(author)-周报-\(normalizedPeriod)"
            }

            if normalizedPeriod != report.periodLabel || normalizedTitle != report.title || report.isEnhanced {
                mutations.append(NormalizedReportMutation(
                    id: report.id,
                    periodLabel: normalizedPeriod,
                    yearMonth: report.yearMonth,
                    title: normalizedTitle,
                    content: report.content,
                    sourcePath: report.sourcePath,
                    createdAt: report.createdAt
                ))
            }
        }
        return mutations
    }
}
