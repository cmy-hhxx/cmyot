//
//  CotLocalDatabase+StructuredMemory.swift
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

// MARK: - Multi-Angle KYC & Portable Asset Value Types

/// Eight orthogonal KYC angles capturing who the user is, how they think, what they follow, and their boundaries.
nonisolated enum KYCDimension: String, CaseIterable, Codable, Identifiable, Sendable {
    
    case identity
    case cognition
    case writingStyle
    case goals
    case finance
    case informationDiet
    case workflow
    case taboos
    
    var id: String { self.rawValue }
    
    var label: String {
        switch self {
            case .identity: AppLanguage.text("身份", en: "Identity")
            case .cognition: AppLanguage.text("思维", en: "Cognition")
            case .writingStyle: AppLanguage.text("表达", en: "Voice")
            case .goals: AppLanguage.text("目标", en: "Goals")
            case .finance: AppLanguage.text("市场", en: "Markets")
            case .informationDiet: AppLanguage.text("信息源", en: "Feeds")
            case .workflow: AppLanguage.text("工作流", en: "Workflow")
            case .taboos: AppLanguage.text("边界", en: "Taboos")
        }
    }
    
    var symbolName: String {
        switch self {
            case .identity: "person.text.rectangle"
            case .cognition: "brain.head.profile"
            case .writingStyle: "pencil.and.outline"
            case .goals: "scope"
            case .finance: "chart.xyaxis.line"
            case .informationDiet: "dot.radiowaves.left.and.right"
            case .workflow: "slider.horizontal.3"
            case .taboos: "hand.raised"
        }
    }
}


/// A single structured KYC / long-term memory fact stored in `user_kyc_memories`.
nonisolated struct UserKYCMemoryRecord: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var dimension: KYCDimension
    var factKey: String
    var title: String
    var detail: String
    var confidence: Double
    var source: String
    var evidenceRef: String?
    var isPinned: Bool
    var isArchived: Bool
    var reinforcementCount: Int
    var createdAt: Date
    var updatedAt: Date
}


/// Append-only audit log recording how Bots, Pi, or the user evolved KYC memory over time.
nonisolated struct UserMemoryJournalEntry: Identifiable, Codable, Sendable, Equatable {
    
    var id: Int64
    var timestamp: Date
    var actorBot: String
    var changeType: String
    var dimension: String
    var summary: String
}


/// A persisted watched market instrument inside `user_watchlist_stocks`.
nonisolated struct WatchlistStockRecord: Identifiable, Codable, Sendable, Equatable {
    
    var instrumentID: String
    var namespace: String
    var symbol: String
    var name: String
    var eastmoneySecID: String
    var tencentCode: String
    var sortOrder: Int
    var thesisNote: String
    var alertUpPrice: Double?
    var alertDownPrice: Double?
    var lastPrice: Double?
    var lastChangePct: Double?
    var addedBy: String
    var createdAt: Date
    var updatedAt: Date
    
    var id: String { self.instrumentID }
}


/// A persisted podcast episode or show entry inside `user_podcasts`.
nonisolated struct StoredPodcastRecord: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var itemKind: String
    var platform: String
    var title: String
    var showName: String
    var sourceURL: String
    var audioURL: String
    var artworkURL: String
    var durationSec: Double
    var playbackPositionSec: Double
    var isSaved: Bool
    var topicTag: String
    var notes: String
    var lastPlayedAt: Date?
    var createdAt: Date
    var updatedAt: Date
}


/// A persisted blog / RSS / Substack / site source inside `user_followed_feeds`.
nonisolated struct FollowedFeedRecord: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var title: String
    var siteURL: String
    var feedURL: String
    var category: String
    var author: String
    var notes: String
    var isPinned: Bool
    var addedBy: String
    var createdAt: Date
    var updatedAt: Date
}


/// A persisted X / social creator inside `user_followed_creators`.
nonisolated struct FollowedCreatorRecord: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var platform: String
    var handle: String
    var displayName: String
    var profileURL: String
    var avatarURL: String
    var focusTags: String
    var whyFollowing: String
    var isPinned: Bool
    var addedBy: String
    var createdAt: Date
    var updatedAt: Date
}


/// A logical or optional folder-linked workspace partition for Chief Butler sessions (`butler_workspaces`).
nonisolated struct ButlerWorkspaceRecord: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var name: String
    var folderPath: String? = nil
    var sortOrder: Int = 0
    var createdAt: Date
    var updatedAt: Date
    var botID: String? = nil
    var defaultDocGroup: String? = nil
    
    var isFolderBacked: Bool {
        guard let raw = self.folderPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else { return false }
        return true
    }
}


/// Persisted conversation session for the top-bar Chief Butler Bot (`butler_sessions`).
nonisolated struct ButlerSessionRecord: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var title: String
    var isPinned: Bool
    var createdAt: Date
    var updatedAt: Date
    var previewText: String = ""
    var messageCount: Int = 0
    var workspacePath: String? = nil
    var workspaceID: String? = nil
    var workspaceDisplayName: String? = nil
    var sortOrder: Int = 0
    var botID: String = "butler"
    var unreadCount: Int = 0
    var lastMessagePreview: String = ""
    var lastReadAt: Date? = nil
    var summary: String = ""
    
    var workspaceName: String? {
        if let custom = self.workspaceDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty
        {
            return custom
        }
        guard let raw = self.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else { return nil }
        let name = URL(filePath: raw).lastPathComponent
        return name.isEmpty ? raw : name
    }
}


/// Persisted conversation turn for the top-bar Chief Butler Bot (`butler_messages`).
nonisolated struct ButlerChatMessage: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var sessionID: String = "default"
    var role: String
    var content: String
    var actionsJSON: String
    var createdAt: Date
    
    init(
        id: String,
        sessionID: String = "default",
        role: String,
        content: String,
        actionsJSON: String,
        createdAt: Date
    ) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.actionsJSON = actionsJSON
        self.createdAt = createdAt
    }
}


/// Archived AI conversation turn stored across all AI entrypoints for background memory extraction (`ai_conversation_logs`).
nonisolated struct AIConversationLogRecord: Identifiable, Codable, Sendable, Equatable {
    
    var id: String
    var channel: String
    var sessionID: String
    var workspaceName: String
    var botID: String
    var role: String
    var content: String
    var createdAt: Date
    var memoryExtracted: Bool
}


/// Command queued in SQLite (`agent_command_queue`) by external or headless Pi Agents for live UI takeover.
nonisolated struct QueuedAgentCommand: Identifiable, Codable, Sendable, Equatable {
    
    var id: Int64
    var actionType: String
    var payloadJSON: String
    var status: String
    var resultNote: String
    var createdAt: Date
    var executedAt: Date?
}


// MARK: - Structured SQLite Schema & Modular CRUD Extension

extension CotLocalDatabase {
    
    func createStructuredAssetTablesIfNeeded(skipStarterSeeds: Bool = false) {
        self.executeSQL(Self.structuredMemoryAndSubscriptionsDDL)
        self.executeSQL(Self.structuredButlerAndAgentLogsDDL)
        self.createAutonomousAgentTablesIfNeeded()
        self.createBotAutomationsTableIfNeeded()
        
        self.ensureButlerMessageSessionColumnExists()
        self.ensureButlerWorkspaceColumnsExist()
        self.ensureButlerSessionColumnsExist()
        self.executeSQL("""
        CREATE INDEX IF NOT EXISTS idx_kyc_active_sort ON user_kyc_memories(is_archived, is_pinned DESC, confidence DESC, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_kyc_fact_key ON user_kyc_memories(fact_key);
        CREATE INDEX IF NOT EXISTS idx_watchlist_symbol_lower ON user_watchlist_stocks(lower(symbol));
        CREATE INDEX IF NOT EXISTS idx_butler_messages_session ON butler_messages(session_id, created_at ASC);
        CREATE INDEX IF NOT EXISTS idx_butler_sessions_order ON butler_sessions(is_pinned DESC, sort_order ASC, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_butler_sessions_bot_updated ON butler_sessions(bot_id, updated_at DESC);
        """)
        self.migrateLegacyButlerMessagesToSessionIfNeeded()
        self.migrateButlerWorkspacesAndOrderIfNeeded()
        
        let now = Date().timeIntervalSince1970
        let migrationSQL = "INSERT OR IGNORE INTO schema_migrations (version, module, applied_at) VALUES (1, 'structured_kyc_assets_v1', ?);"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, migrationSQL, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, now)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        
        if !skipStarterSeeds {
            self.seedStarterWatchlistIfNeeded()
            self.seedUserFocusStocksIfNeeded()
        }
        self.createStickersAndBotsTablesIfNeeded()
        self.createMediaBlobsTableIfNeeded()
    }
    
    
    nonisolated private static var structuredMemoryAndSubscriptionsDDL: String {
        """
        CREATE TABLE IF NOT EXISTS schema_migrations (
            version INTEGER PRIMARY KEY,
            module TEXT NOT NULL,
            applied_at REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS user_kyc_memories (
            id TEXT PRIMARY KEY,
            dimension TEXT NOT NULL,
            fact_key TEXT NOT NULL,
            title TEXT NOT NULL,
            detail TEXT NOT NULL DEFAULT '',
            confidence REAL NOT NULL DEFAULT 0.85,
            source TEXT NOT NULL DEFAULT 'user_explicit',
            evidence_ref TEXT,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            is_archived INTEGER NOT NULL DEFAULT 0,
            reinforcement_count INTEGER NOT NULL DEFAULT 1,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            UNIQUE(dimension, fact_key)
        );
        CREATE INDEX IF NOT EXISTS idx_kyc_dimension_pinned ON user_kyc_memories(dimension, is_pinned DESC, confidence DESC);

        CREATE TABLE IF NOT EXISTS user_memory_journal (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp REAL NOT NULL,
            actor_bot TEXT NOT NULL,
            change_type TEXT NOT NULL,
            dimension TEXT NOT NULL,
            summary TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_memory_journal_ts ON user_memory_journal(timestamp DESC);

        CREATE TABLE IF NOT EXISTS bot_memory_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            bot_id TEXT NOT NULL,
            author TEXT NOT NULL,
            created_at REAL NOT NULL,
            before_text TEXT NOT NULL,
            after_text TEXT NOT NULL,
            added_count INTEGER NOT NULL DEFAULT 0,
            removed_count INTEGER NOT NULL DEFAULT 0,
            undone_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_bot_memory_history_bot ON bot_memory_history(bot_id, id DESC);

        CREATE TABLE IF NOT EXISTS user_watchlist_stocks (
            instrument_id TEXT PRIMARY KEY,
            namespace TEXT NOT NULL,
            symbol TEXT NOT NULL,
            name TEXT NOT NULL,
            eastmoney_secid TEXT NOT NULL DEFAULT '',
            tencent_code TEXT NOT NULL DEFAULT '',
            sort_order INTEGER NOT NULL DEFAULT 0,
            thesis_note TEXT NOT NULL DEFAULT '',
            alert_up_price REAL,
            alert_down_price REAL,
            last_price REAL,
            last_change_pct REAL,
            added_by TEXT NOT NULL DEFAULT 'user',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_watchlist_sort ON user_watchlist_stocks(sort_order ASC, updated_at DESC);

        CREATE TABLE IF NOT EXISTS user_podcasts (
            id TEXT PRIMARY KEY,
            item_kind TEXT NOT NULL DEFAULT 'episode',
            platform TEXT NOT NULL,
            title TEXT NOT NULL,
            show_name TEXT NOT NULL DEFAULT '',
            source_url TEXT NOT NULL,
            audio_url TEXT NOT NULL DEFAULT '',
            artwork_url TEXT NOT NULL DEFAULT '',
            duration_sec REAL NOT NULL DEFAULT 0,
            playback_position_sec REAL NOT NULL DEFAULT 0,
            is_saved INTEGER NOT NULL DEFAULT 0,
            topic_tag TEXT NOT NULL DEFAULT '',
            notes TEXT NOT NULL DEFAULT '',
            last_played_at REAL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_podcasts_saved_played ON user_podcasts(is_saved DESC, last_played_at DESC, updated_at DESC);

        CREATE TABLE IF NOT EXISTS user_followed_feeds (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            site_url TEXT NOT NULL,
            feed_url TEXT NOT NULL DEFAULT '',
            category TEXT NOT NULL DEFAULT '',
            author TEXT NOT NULL DEFAULT '',
            notes TEXT NOT NULL DEFAULT '',
            is_pinned INTEGER NOT NULL DEFAULT 0,
            added_by TEXT NOT NULL DEFAULT 'user',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_feeds_pinned ON user_followed_feeds(is_pinned DESC, updated_at DESC);

        CREATE TABLE IF NOT EXISTS user_followed_creators (
            id TEXT PRIMARY KEY,
            platform TEXT NOT NULL DEFAULT 'x',
            handle TEXT NOT NULL,
            display_name TEXT NOT NULL,
            profile_url TEXT NOT NULL DEFAULT '',
            avatar_url TEXT NOT NULL DEFAULT '',
            focus_tags TEXT NOT NULL DEFAULT '',
            why_following TEXT NOT NULL DEFAULT '',
            is_pinned INTEGER NOT NULL DEFAULT 0,
            added_by TEXT NOT NULL DEFAULT 'user',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_creators_pinned ON user_followed_creators(is_pinned DESC, updated_at DESC);
        """
    }
    
    
    nonisolated private static var structuredButlerAndAgentLogsDDL: String {
        """
        CREATE TABLE IF NOT EXISTS butler_workspaces (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            folder_path TEXT NOT NULL DEFAULT '',
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            bot_id TEXT NOT NULL DEFAULT '',
            default_doc_group TEXT NOT NULL DEFAULT ''
        );
        CREATE INDEX IF NOT EXISTS idx_butler_workspaces_sort ON butler_workspaces(sort_order ASC, created_at ASC);

        CREATE TABLE IF NOT EXISTS butler_sessions (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            workspace_id TEXT NOT NULL DEFAULT '',
            workspace_path TEXT NOT NULL DEFAULT '',
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            bot_id TEXT NOT NULL DEFAULT 'butler',
            unread_count INTEGER NOT NULL DEFAULT 0,
            last_message_preview TEXT NOT NULL DEFAULT '',
            last_read_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_butler_sessions_updated ON butler_sessions(is_pinned DESC, updated_at DESC);

        CREATE TABLE IF NOT EXISTS butler_messages (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL DEFAULT 'default',
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            actions_json TEXT NOT NULL DEFAULT '[]',
            created_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_butler_created ON butler_messages(created_at ASC);

        CREATE TABLE IF NOT EXISTS workspace_live_state (
            slot TEXT PRIMARY KEY,
            payload_json TEXT NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS agent_command_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            action_type TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            result_note TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL,
            executed_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_agent_queue_status ON agent_command_queue(status, id ASC);

        CREATE TABLE IF NOT EXISTS ai_conversation_logs (
            id TEXT PRIMARY KEY,
            channel TEXT NOT NULL,
            session_id TEXT NOT NULL,
            workspace_name TEXT NOT NULL DEFAULT '',
            bot_id TEXT NOT NULL DEFAULT 'butler',
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            created_at REAL NOT NULL,
            memory_extracted INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_ai_conv_logs_unextracted ON ai_conversation_logs(memory_extracted, created_at ASC);
        CREATE INDEX IF NOT EXISTS idx_ai_conv_logs_channel_session ON ai_conversation_logs(channel, session_id, created_at ASC);
        """
    }
    
    
    func seedStarterWatchlistIfNeeded(allowDuringTests: Bool = false) {
        guard allowDuringTests || !Self.isRunningUnitTests else { return }
        guard !self.bool(forKey: ConfigKey.watchlistSeededV1, default: false) else { return }
        self.set(true, forKey: ConfigKey.watchlistSeededV1)
        
        guard self.fetchWatchlistStocks().isEmpty else { return }
        let now = Date()
        let defaults: [WatchlistStockRecord] = [
            WatchlistStockRecord(
                instrumentID: "sh:600703",
                namespace: "sh",
                symbol: "600703",
                name: "三安光电",
                eastmoneySecID: "1.600703",
                tencentCode: "sh600703",
                sortOrder: 0,
                thesisNote: "化合物半导体与 Mini/Micro LED 核心标的",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
            WatchlistStockRecord(
                instrumentID: "sz:000725",
                namespace: "sz",
                symbol: "000725",
                name: "京东方A",
                eastmoneySecID: "0.000725",
                tencentCode: "sz000725",
                sortOrder: 1,
                thesisNote: "半导体显示与 OLED 周期龙头",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
            WatchlistStockRecord(
                instrumentID: "hk:HSTECH",
                namespace: "hk",
                symbol: "HSTECH",
                name: "恒生科技指数",
                eastmoneySecID: "124.HSTECH",
                tencentCode: "hkHSTECH",
                sortOrder: 2,
                thesisNote: "",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
            WatchlistStockRecord(
                instrumentID: "hk:00700",
                namespace: "hk",
                symbol: "00700",
                name: "腾讯控股",
                eastmoneySecID: "116.00700",
                tencentCode: "hk00700",
                sortOrder: 3,
                thesisNote: "",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
            WatchlistStockRecord(
                instrumentID: "sh:600519",
                namespace: "sh",
                symbol: "600519",
                name: "贵州茅台",
                eastmoneySecID: "1.600519",
                tencentCode: "sh600519",
                sortOrder: 4,
                thesisNote: "",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
            WatchlistStockRecord(
                instrumentID: "us:NVDA",
                namespace: "us",
                symbol: "NVDA",
                name: "英伟达",
                eastmoneySecID: "105.NVDA",
                tencentCode: "usNVDA.OQ",
                sortOrder: 5,
                thesisNote: "",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
        ]
        self.withTransaction {
            for stock in defaults {
                self.upsertWatchlistStock(stock)
            }
        }
    }
    
    
    /// Ensures user-priority A-share focus tickers (三安光电 600703.SH & 京东方A 000725.SZ) are pinned at the top even for existing databases.
    func seedUserFocusStocksIfNeeded(allowDuringTests: Bool = false) {
        guard allowDuringTests || !Self.isRunningUnitTests else { return }
        guard !self.bool(forKey: ConfigKey.watchlistSeededUserFocusV2, default: false) else { return }
        self.set(true, forKey: ConfigKey.watchlistSeededUserFocusV2)
        
        let existingIDs = Set(self.fetchWatchlistStocks().map(\.instrumentID))
        let now = Date()
        let focus: [WatchlistStockRecord] = [
            WatchlistStockRecord(
                instrumentID: "sh:600703",
                namespace: "sh",
                symbol: "600703",
                name: "三安光电",
                eastmoneySecID: "1.600703",
                tencentCode: "sh600703",
                sortOrder: -2,
                thesisNote: "化合物半导体与 Mini/Micro LED 核心标的",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
            WatchlistStockRecord(
                instrumentID: "sz:000725",
                namespace: "sz",
                symbol: "000725",
                name: "京东方A",
                eastmoneySecID: "0.000725",
                tencentCode: "sz000725",
                sortOrder: -1,
                thesisNote: "半导体显示与 OLED 周期龙头",
                alertUpPrice: nil,
                alertDownPrice: nil,
                lastPrice: nil,
                lastChangePct: nil,
                addedBy: "seed",
                createdAt: now,
                updatedAt: now
            ),
        ]
        let missing = focus.filter { !existingIDs.contains($0.instrumentID) }
        guard !missing.isEmpty else { return }
        self.withTransaction {
            for stock in missing {
                self.upsertWatchlistStock(stock)
            }
        }
    }
    
    
    // MARK: - KYC Memories & Journal
    
    func fetchKYCMemories(dimension: KYCDimension? = nil, includeArchived: Bool = false) -> [UserKYCMemoryRecord] {
        var clauses: [String] = []
        if !includeArchived {
            clauses.append("is_archived = 0")
        }
        if dimension != nil {
            clauses.append("dimension = ?")
        }
        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = """
        SELECT id, dimension, fact_key, title, detail, confidence, source, evidence_ref,
               is_pinned, is_archived, reinforcement_count, created_at, updated_at
        FROM user_kyc_memories
        \(whereClause)
        ORDER BY is_pinned DESC, confidence DESC, updated_at DESC;
        """
        var stmt: OpaquePointer?
        var items: [UserKYCMemoryRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            if let dimension {
                sqlite3_bind_text(stmt, 1, dimension.rawValue, -1, self.transientDestructor)
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let idCStr = sqlite3_column_text(stmt, 0),
                    let dimCStr = sqlite3_column_text(stmt, 1),
                    let keyCStr = sqlite3_column_text(stmt, 2),
                    let titleCStr = sqlite3_column_text(stmt, 3),
                    let detailCStr = sqlite3_column_text(stmt, 4),
                    let srcCStr = sqlite3_column_text(stmt, 6)
                else { continue }
                
                let dim = KYCDimension(rawValue: String(cString: dimCStr)) ?? .identity
                let evidence: String? = if let evCStr = sqlite3_column_text(stmt, 7) {
                    String(cString: evCStr)
                } else {
                    nil
                }
                items.append(UserKYCMemoryRecord(
                    id: String(cString: idCStr),
                    dimension: dim,
                    factKey: String(cString: keyCStr),
                    title: String(cString: titleCStr),
                    detail: String(cString: detailCStr),
                    confidence: sqlite3_column_double(stmt, 5),
                    source: String(cString: srcCStr),
                    evidenceRef: evidence,
                    isPinned: sqlite3_column_int(stmt, 8) != 0,
                    isArchived: sqlite3_column_int(stmt, 9) != 0,
                    reinforcementCount: Int(sqlite3_column_int64(stmt, 10)),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 11)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 12))
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func upsertKYCMemory(
        id: String? = nil,
        dimension: KYCDimension,
        factKey: String,
        title: String,
        detail: String = "",
        confidence: Double = 0.9,
        source: String = "user_explicit",
        evidenceRef: String? = nil,
        isPinned: Bool? = nil,
        actorBot: String = "Butler"
    ) {
        let cleanKey = factKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty, !cleanTitle.isEmpty else { return }
        
        let resolvedID = id ?? "\(dimension.rawValue):\(cleanKey)"
        let cleanDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedConf = min(1.0, max(0.1, confidence))
        let now = Date().timeIntervalSince1970
        let pinInt: Int32? = isPinned.map { $0 ? 1 : 0 }
        
        let sql = """
        INSERT INTO user_kyc_memories (
            id, dimension, fact_key, title, detail, confidence, source, evidence_ref,
            is_pinned, is_archived, reinforcement_count, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, COALESCE(?, 0), 0, 1, ?, ?)
        ON CONFLICT(dimension, fact_key) DO UPDATE SET
            title = excluded.title,
            detail = CASE WHEN excluded.detail != '' THEN excluded.detail ELSE user_kyc_memories.detail END,
            confidence = MAX(user_kyc_memories.confidence, excluded.confidence),
            source = excluded.source,
            evidence_ref = COALESCE(excluded.evidence_ref, user_kyc_memories.evidence_ref),
            is_pinned = COALESCE(?, user_kyc_memories.is_pinned),
            is_archived = 0,
            reinforcement_count = user_kyc_memories.reinforcement_count + 1,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, resolvedID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, dimension.rawValue, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, cleanKey, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, cleanTitle, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, cleanDetail, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 6, clampedConf)
            sqlite3_bind_text(stmt, 7, source, -1, self.transientDestructor)
            if let evidenceRef {
                sqlite3_bind_text(stmt, 8, evidenceRef, -1, self.transientDestructor)
            } else {
                sqlite3_bind_null(stmt, 8)
            }
            if let pinInt {
                sqlite3_bind_int(stmt, 9, pinInt)
            } else {
                sqlite3_bind_null(stmt, 9)
            }
            sqlite3_bind_double(stmt, 10, now)
            sqlite3_bind_double(stmt, 11, now)
            if let pinInt {
                sqlite3_bind_int(stmt, 12, pinInt)
            } else {
                sqlite3_bind_null(stmt, 12)
            }
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE {
                self.logSQLiteError(#function, code: rc)
            }
        }
        sqlite3_finalize(stmt)
        
        self.appendMemoryJournal(actorBot: actorBot, changeType: "upsert", dimension: dimension.rawValue, summary: cleanTitle)
    }
    
    
    func toggleKYCMemoryPinned(id: String, isPinned: Bool) {
        let sql = "UPDATE user_kyc_memories SET is_pinned = ?, updated_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
            sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 3, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func deleteKYCMemory(idOrKey: String) {
        let sql = "DELETE FROM user_kyc_memories WHERE id = ? OR fact_key = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, idOrKey, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, idOrKey, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    /// One recorded change to a bot's `MEMORY.md`, kept outside the bot's folder so its own tools cannot rewrite it.
    nonisolated struct BotMemoryHistoryRow: Sendable, Equatable {
        var id: Int64
        var botID: String
        var author: String
        var createdAt: Date
        var beforeText: String
        var afterText: String
        var addedCount: Int
        var removedCount: Int
        var undoneAt: Date?
    }


    func appendBotMemoryHistory(
        botID: String,
        author: String,
        beforeText: String,
        afterText: String,
        addedCount: Int,
        removedCount: Int
    ) {
        let sql = """
        INSERT INTO bot_memory_history (bot_id, author, created_at, before_text, after_text, added_count, removed_count)
        VALUES (?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, botID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, author, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 4, beforeText, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, afterText, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 6, Int32(max(0, addedCount)))
            sqlite3_bind_int(stmt, 7, Int32(max(0, removedCount)))
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }


    /// The newest change of `botID` that has not been undone yet.
    func latestBotMemoryHistory(botID: String) -> BotMemoryHistoryRow? {
        let sql = """
        SELECT id, bot_id, author, created_at, before_text, after_text, added_count, removed_count, undone_at
        FROM bot_memory_history WHERE bot_id = ? AND undone_at IS NULL ORDER BY id DESC LIMIT 1;
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(stmt, 1, botID, -1, self.transientDestructor)
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let botCStr = sqlite3_column_text(stmt, 1),
              let authorCStr = sqlite3_column_text(stmt, 2),
              let beforeCStr = sqlite3_column_text(stmt, 4),
              let afterCStr = sqlite3_column_text(stmt, 5)
        else { return nil }
        return BotMemoryHistoryRow(
            id: sqlite3_column_int64(stmt, 0),
            botID: String(cString: botCStr),
            author: String(cString: authorCStr),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
            beforeText: String(cString: beforeCStr),
            afterText: String(cString: afterCStr),
            addedCount: Int(sqlite3_column_int(stmt, 6)),
            removedCount: Int(sqlite3_column_int(stmt, 7)),
            undoneAt: sqlite3_column_type(stmt, 8) == SQLITE_NULL
                ? nil
                : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
        )
    }


    /// The recorded changes of `botID`, newest first, at most `limit` of them.
    /// Write timestamps of every bot's `MEMORY.md` history, oldest first; the tidy-up calibration reads the
    /// rhythm of real writes from this.
    func botMemoryHistoryTimestamps(limit: Int = 500) -> [Date] {
        let sql = "SELECT created_at FROM bot_memory_history ORDER BY created_at ASC LIMIT ?;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int(stmt, 1, Int32(max(1, limit)))
        var dates: [Date] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            dates.append(Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)))
        }
        return dates
    }


    func botMemoryHistory(botID: String, limit: Int = 50) -> [BotMemoryHistoryRow] {
        let sql = """
        SELECT id, bot_id, author, created_at, before_text, after_text, added_count, removed_count, undone_at
        FROM bot_memory_history WHERE bot_id = ? ORDER BY id DESC LIMIT ?;
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_text(stmt, 1, botID, -1, self.transientDestructor)
        sqlite3_bind_int(stmt, 2, Int32(max(1, limit)))
        var rows: [BotMemoryHistoryRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let botCStr = sqlite3_column_text(stmt, 1),
                  let authorCStr = sqlite3_column_text(stmt, 2),
                  let beforeCStr = sqlite3_column_text(stmt, 4),
                  let afterCStr = sqlite3_column_text(stmt, 5)
            else { continue }
            rows.append(BotMemoryHistoryRow(
                id: sqlite3_column_int64(stmt, 0),
                botID: String(cString: botCStr),
                author: String(cString: authorCStr),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
                beforeText: String(cString: beforeCStr),
                afterText: String(cString: afterCStr),
                addedCount: Int(sqlite3_column_int(stmt, 6)),
                removedCount: Int(sqlite3_column_int(stmt, 7)),
                undoneAt: sqlite3_column_type(stmt, 8) == SQLITE_NULL
                    ? nil
                    : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
            ))
        }
        return rows
    }


    func markBotMemoryHistoryUndone(id: Int64) {
        let sql = "UPDATE bot_memory_history SET undone_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }


    func appendMemoryJournal(actorBot: String, changeType: String, dimension: String, summary: String) {
        let sql = "INSERT INTO user_memory_journal (timestamp, actor_bot, change_type, dimension, summary) VALUES (?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 2, actorBot, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, changeType, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, dimension, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, summary, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func fetchMemoryJournal(limit: Int = 50) -> [UserMemoryJournalEntry] {
        let sql = "SELECT id, timestamp, actor_bot, change_type, dimension, summary FROM user_memory_journal ORDER BY id DESC LIMIT ?;"
        var stmt: OpaquePointer?
        var items: [UserMemoryJournalEntry] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, Int64(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let actorCStr = sqlite3_column_text(stmt, 2),
                    let typeCStr = sqlite3_column_text(stmt, 3),
                    let dimCStr = sqlite3_column_text(stmt, 4),
                    let sumCStr = sqlite3_column_text(stmt, 5)
                else { continue }
                items.append(UserMemoryJournalEntry(
                    id: sqlite3_column_int64(stmt, 0),
                    timestamp: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                    actorBot: String(cString: actorCStr),
                    changeType: String(cString: typeCStr),
                    dimension: String(cString: dimCStr),
                    summary: String(cString: sumCStr)
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    // MARK: - Watchlist Stocks
    
    func fetchWatchlistStocks() -> [WatchlistStockRecord] {
        let sql = """
        SELECT instrument_id, namespace, symbol, name, eastmoney_secid, tencent_code,
               sort_order, thesis_note, alert_up_price, alert_down_price,
               last_price, last_change_pct, added_by, created_at, updated_at
        FROM user_watchlist_stocks
        ORDER BY sort_order ASC, updated_at DESC;
        """
        var stmt: OpaquePointer?
        var items: [WatchlistStockRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let idCStr = sqlite3_column_text(stmt, 0),
                    let nsCStr = sqlite3_column_text(stmt, 1),
                    let symCStr = sqlite3_column_text(stmt, 2),
                    let nameCStr = sqlite3_column_text(stmt, 3),
                    let emCStr = sqlite3_column_text(stmt, 4),
                    let tcCStr = sqlite3_column_text(stmt, 5),
                    let noteCStr = sqlite3_column_text(stmt, 7),
                    let addedCStr = sqlite3_column_text(stmt, 12)
                else { continue }
                
                let upPrice = sqlite3_column_type(stmt, 8) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 8)
                let downPrice = sqlite3_column_type(stmt, 9) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 9)
                let lastPrice = sqlite3_column_type(stmt, 10) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 10)
                let lastChange = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 11)
                items.append(WatchlistStockRecord(
                    instrumentID: String(cString: idCStr),
                    namespace: String(cString: nsCStr),
                    symbol: String(cString: symCStr),
                    name: String(cString: nameCStr),
                    eastmoneySecID: String(cString: emCStr),
                    tencentCode: String(cString: tcCStr),
                    sortOrder: Int(sqlite3_column_int(stmt, 6)),
                    thesisNote: String(cString: noteCStr),
                    alertUpPrice: upPrice,
                    alertDownPrice: downPrice,
                    lastPrice: lastPrice,
                    lastChangePct: lastChange,
                    addedBy: String(cString: addedCStr),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 13)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 14))
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func upsertWatchlistStock(_ stock: WatchlistStockRecord) {
        let now = Date().timeIntervalSince1970
        let sql = """
        INSERT INTO user_watchlist_stocks (
            instrument_id, namespace, symbol, name, eastmoney_secid, tencent_code,
            sort_order, thesis_note, alert_up_price, alert_down_price,
            last_price, last_change_pct, added_by, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(instrument_id) DO UPDATE SET
            namespace = excluded.namespace,
            symbol = excluded.symbol,
            name = excluded.name,
            eastmoney_secid = CASE WHEN excluded.eastmoney_secid != '' THEN excluded.eastmoney_secid ELSE user_watchlist_stocks.eastmoney_secid END,
            tencent_code = CASE WHEN excluded.tencent_code != '' THEN excluded.tencent_code ELSE user_watchlist_stocks.tencent_code END,
            thesis_note = CASE WHEN excluded.thesis_note != '' THEN excluded.thesis_note ELSE user_watchlist_stocks.thesis_note END,
            alert_up_price = COALESCE(excluded.alert_up_price, user_watchlist_stocks.alert_up_price),
            alert_down_price = COALESCE(excluded.alert_down_price, user_watchlist_stocks.alert_down_price),
            last_price = COALESCE(excluded.last_price, user_watchlist_stocks.last_price),
            last_change_pct = COALESCE(excluded.last_change_pct, user_watchlist_stocks.last_change_pct),
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, stock.instrumentID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, stock.namespace, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, stock.symbol, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, stock.name, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, stock.eastmoneySecID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, stock.tencentCode, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 7, Int32(stock.sortOrder))
            sqlite3_bind_text(stmt, 8, stock.thesisNote, -1, self.transientDestructor)
            Self.bindOptionalDouble(stmt, index: 9, value: stock.alertUpPrice)
            Self.bindOptionalDouble(stmt, index: 10, value: stock.alertDownPrice)
            Self.bindOptionalDouble(stmt, index: 11, value: stock.lastPrice)
            Self.bindOptionalDouble(stmt, index: 12, value: stock.lastChangePct)
            sqlite3_bind_text(stmt, 13, stock.addedBy, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 14, stock.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 15, now)
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE {
                self.logSQLiteError(#function, code: rc)
            }
        }
        sqlite3_finalize(stmt)
    }
    
    
    func updateWatchlistStockQuote(instrumentID: String, lastPrice: Double, changePercent: Double) {
        let sql = "UPDATE user_watchlist_stocks SET last_price = ?, last_change_pct = ?, updated_at = ? WHERE instrument_id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, lastPrice)
            sqlite3_bind_double(stmt, 2, changePercent)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 4, instrumentID, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func deleteWatchlistStock(instrumentIDOrSymbol: String) {
        let sql = "DELETE FROM user_watchlist_stocks WHERE instrument_id = ? OR lower(symbol) = lower(?) OR name = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, instrumentIDOrSymbol, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, instrumentIDOrSymbol, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, instrumentIDOrSymbol, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func reorderWatchlistStocks(orderedIDs: [String]) {
        self.withTransaction {
            let sql = "UPDATE user_watchlist_stocks SET sort_order = ? WHERE instrument_id = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
                for (idx, id) in orderedIDs.enumerated() {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_int(stmt, 1, Int32(idx))
                    sqlite3_bind_text(stmt, 2, id, -1, self.transientDestructor)
                    sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
        }
    }
    
    
    // MARK: - Podcasts
    
    func fetchStoredPodcasts() -> [StoredPodcastRecord] {
        let sql = """
        SELECT id, item_kind, platform, title, show_name, source_url, audio_url, artwork_url,
               duration_sec, playback_position_sec, is_saved, topic_tag, notes, last_played_at, created_at, updated_at
        FROM user_podcasts
        ORDER BY is_saved DESC, last_played_at DESC, updated_at DESC;
        """
        var stmt: OpaquePointer?
        var items: [StoredPodcastRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let idCStr = sqlite3_column_text(stmt, 0),
                    let kindCStr = sqlite3_column_text(stmt, 1),
                    let platCStr = sqlite3_column_text(stmt, 2),
                    let titleCStr = sqlite3_column_text(stmt, 3),
                    let showCStr = sqlite3_column_text(stmt, 4),
                    let srcCStr = sqlite3_column_text(stmt, 5),
                    let audCStr = sqlite3_column_text(stmt, 6),
                    let artCStr = sqlite3_column_text(stmt, 7),
                    let tagCStr = sqlite3_column_text(stmt, 11),
                    let notesCStr = sqlite3_column_text(stmt, 12)
                else { continue }
                
                let lastPlayed: Date? = sqlite3_column_type(stmt, 13) == SQLITE_NULL
                    ? nil
                    : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 13))
                items.append(StoredPodcastRecord(
                    id: String(cString: idCStr),
                    itemKind: String(cString: kindCStr),
                    platform: String(cString: platCStr),
                    title: String(cString: titleCStr),
                    showName: String(cString: showCStr),
                    sourceURL: String(cString: srcCStr),
                    audioURL: String(cString: audCStr),
                    artworkURL: String(cString: artCStr),
                    durationSec: sqlite3_column_double(stmt, 8),
                    playbackPositionSec: sqlite3_column_double(stmt, 9),
                    isSaved: sqlite3_column_int(stmt, 10) != 0,
                    topicTag: String(cString: tagCStr),
                    notes: String(cString: notesCStr),
                    lastPlayedAt: lastPlayed,
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 14)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 15))
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func upsertStoredPodcast(_ podcast: StoredPodcastRecord) {
        let now = Date().timeIntervalSince1970
        let sql = """
        INSERT INTO user_podcasts (
            id, item_kind, platform, title, show_name, source_url, audio_url, artwork_url,
            duration_sec, playback_position_sec, is_saved, topic_tag, notes, last_played_at, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            show_name = CASE WHEN excluded.show_name != '' THEN excluded.show_name ELSE user_podcasts.show_name END,
            source_url = excluded.source_url,
            audio_url = CASE WHEN excluded.audio_url != '' THEN excluded.audio_url ELSE user_podcasts.audio_url END,
            artwork_url = CASE WHEN excluded.artwork_url != '' THEN excluded.artwork_url ELSE user_podcasts.artwork_url END,
            duration_sec = MAX(user_podcasts.duration_sec, excluded.duration_sec),
            playback_position_sec = MAX(excluded.playback_position_sec, user_podcasts.playback_position_sec),
            is_saved = excluded.is_saved,
            topic_tag = CASE WHEN excluded.topic_tag != '' THEN excluded.topic_tag ELSE user_podcasts.topic_tag END,
            notes = CASE WHEN excluded.notes != '' THEN excluded.notes ELSE user_podcasts.notes END,
            last_played_at = COALESCE(excluded.last_played_at, user_podcasts.last_played_at),
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, podcast.id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, podcast.itemKind, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, podcast.platform, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, podcast.title, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, podcast.showName, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, podcast.sourceURL, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 7, podcast.audioURL, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 8, podcast.artworkURL, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 9, podcast.durationSec)
            sqlite3_bind_double(stmt, 10, podcast.playbackPositionSec)
            sqlite3_bind_int(stmt, 11, podcast.isSaved ? 1 : 0)
            sqlite3_bind_text(stmt, 12, podcast.topicTag, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 13, podcast.notes, -1, self.transientDestructor)
            Self.bindOptionalDouble(stmt, index: 14, value: podcast.lastPlayedAt?.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 15, podcast.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 16, now)
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE {
                self.logSQLiteError(#function, code: rc)
            }
        }
        sqlite3_finalize(stmt)
    }
    
    
    func updatePodcastPlaybackPosition(id: String, positionSec: Double, durationSec: Double) {
        let now = Date().timeIntervalSince1970
        let sql = """
        UPDATE user_podcasts
        SET playback_position_sec = ?,
            duration_sec = CASE WHEN ? > 0 THEN ? ELSE duration_sec END,
            last_played_at = ?,
            updated_at = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, max(0, positionSec))
            sqlite3_bind_double(stmt, 2, durationSec)
            sqlite3_bind_double(stmt, 3, durationSec)
            sqlite3_bind_double(stmt, 4, now)
            sqlite3_bind_double(stmt, 5, now)
            sqlite3_bind_text(stmt, 6, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func deleteStoredPodcast(id: String) {
        let sql = "DELETE FROM user_podcasts WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    // MARK: - Followed Blogs & Feeds
    
    func fetchFollowedFeeds() -> [FollowedFeedRecord] {
        let sql = """
        SELECT id, title, site_url, feed_url, category, author, notes, is_pinned, added_by, created_at, updated_at
        FROM user_followed_feeds
        ORDER BY is_pinned DESC, updated_at DESC;
        """
        var stmt: OpaquePointer?
        var items: [FollowedFeedRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let idCStr = sqlite3_column_text(stmt, 0),
                    let titleCStr = sqlite3_column_text(stmt, 1),
                    let siteCStr = sqlite3_column_text(stmt, 2),
                    let feedCStr = sqlite3_column_text(stmt, 3),
                    let catCStr = sqlite3_column_text(stmt, 4),
                    let authCStr = sqlite3_column_text(stmt, 5),
                    let notesCStr = sqlite3_column_text(stmt, 6),
                    let addedCStr = sqlite3_column_text(stmt, 8)
                else { continue }
                items.append(FollowedFeedRecord(
                    id: String(cString: idCStr),
                    title: String(cString: titleCStr),
                    siteURL: String(cString: siteCStr),
                    feedURL: String(cString: feedCStr),
                    category: String(cString: catCStr),
                    author: String(cString: authCStr),
                    notes: String(cString: notesCStr),
                    isPinned: sqlite3_column_int(stmt, 7) != 0,
                    addedBy: String(cString: addedCStr),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func upsertFollowedFeed(_ feed: FollowedFeedRecord) {
        let now = Date().timeIntervalSince1970
        let sql = """
        INSERT INTO user_followed_feeds (
            id, title, site_url, feed_url, category, author, notes, is_pinned, added_by, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            site_url = excluded.site_url,
            feed_url = CASE WHEN excluded.feed_url != '' THEN excluded.feed_url ELSE user_followed_feeds.feed_url END,
            category = CASE WHEN excluded.category != '' THEN excluded.category ELSE user_followed_feeds.category END,
            author = CASE WHEN excluded.author != '' THEN excluded.author ELSE user_followed_feeds.author END,
            notes = CASE WHEN excluded.notes != '' THEN excluded.notes ELSE user_followed_feeds.notes END,
            is_pinned = excluded.is_pinned,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, feed.id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, feed.title, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, feed.siteURL, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, feed.feedURL, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, feed.category, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, feed.author, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 7, feed.notes, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 8, feed.isPinned ? 1 : 0)
            sqlite3_bind_text(stmt, 9, feed.addedBy, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 10, feed.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 11, now)
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE {
                self.logSQLiteError(#function, code: rc)
            }
        }
        sqlite3_finalize(stmt)
    }
    
    
    func deleteFollowedFeed(id: String) {
        let sql = "DELETE FROM user_followed_feeds WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    // MARK: - Followed X / Social Creators
    
    func fetchFollowedCreators() -> [FollowedCreatorRecord] {
        let sql = """
        SELECT id, platform, handle, display_name, profile_url, avatar_url,
               focus_tags, why_following, is_pinned, added_by, created_at, updated_at
        FROM user_followed_creators
        ORDER BY is_pinned DESC, updated_at DESC;
        """
        var stmt: OpaquePointer?
        var items: [FollowedCreatorRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let idCStr = sqlite3_column_text(stmt, 0),
                    let platCStr = sqlite3_column_text(stmt, 1),
                    let handleCStr = sqlite3_column_text(stmt, 2),
                    let nameCStr = sqlite3_column_text(stmt, 3),
                    let profCStr = sqlite3_column_text(stmt, 4),
                    let avCStr = sqlite3_column_text(stmt, 5),
                    let tagsCStr = sqlite3_column_text(stmt, 6),
                    let whyCStr = sqlite3_column_text(stmt, 7),
                    let addedCStr = sqlite3_column_text(stmt, 9)
                else { continue }
                items.append(FollowedCreatorRecord(
                    id: String(cString: idCStr),
                    platform: String(cString: platCStr),
                    handle: String(cString: handleCStr),
                    displayName: String(cString: nameCStr),
                    profileURL: String(cString: profCStr),
                    avatarURL: String(cString: avCStr),
                    focusTags: String(cString: tagsCStr),
                    whyFollowing: String(cString: whyCStr),
                    isPinned: sqlite3_column_int(stmt, 8) != 0,
                    addedBy: String(cString: addedCStr),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 11))
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func upsertFollowedCreator(_ creator: FollowedCreatorRecord) {
        let now = Date().timeIntervalSince1970
        let sql = """
        INSERT INTO user_followed_creators (
            id, platform, handle, display_name, profile_url, avatar_url,
            focus_tags, why_following, is_pinned, added_by, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            display_name = excluded.display_name,
            profile_url = CASE WHEN excluded.profile_url != '' THEN excluded.profile_url ELSE user_followed_creators.profile_url END,
            focus_tags = CASE WHEN excluded.focus_tags != '' THEN excluded.focus_tags ELSE user_followed_creators.focus_tags END,
            why_following = CASE WHEN excluded.why_following != '' THEN excluded.why_following ELSE user_followed_creators.why_following END,
            is_pinned = excluded.is_pinned,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, creator.id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, creator.platform, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, creator.handle, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, creator.displayName, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, creator.profileURL, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, creator.avatarURL, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 7, creator.focusTags, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 8, creator.whyFollowing, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 9, creator.isPinned ? 1 : 0)
            sqlite3_bind_text(stmt, 10, creator.addedBy, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 11, creator.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 12, now)
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE {
                self.logSQLiteError(#function, code: rc)
            }
        }
        sqlite3_finalize(stmt)
    }
    
    
    func deleteFollowedCreator(id: String) {
        let sql = "DELETE FROM user_followed_creators WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    // MARK: - Butler Sessions, Messages & Live Workspace / Agent Queue
    
    private func ensureButlerMessageSessionColumnExists() {
        var stmt: OpaquePointer?
        var hasColumn = false
        if sqlite3_prepare_v2(self.db, "PRAGMA table_info(butler_messages);", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let nameCStr = sqlite3_column_text(stmt, 1),
                   String(cString: nameCStr) == "session_id"
                {
                    hasColumn = true
                    break
                }
            }
        }
        sqlite3_finalize(stmt)
        if !hasColumn {
            self.executeSQL("ALTER TABLE butler_messages ADD COLUMN session_id TEXT NOT NULL DEFAULT 'default';")
        }
    }
    
    
    func tableColumns(_ tableName: String) -> Set<String> {
        var existing: Set<String> = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, "PRAGMA table_info(\(tableName));", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let nameCStr = sqlite3_column_text(stmt, 1) {
                    existing.insert(String(cString: nameCStr))
                }
            }
        }
        sqlite3_finalize(stmt)
        return existing
    }
    
    
    private func ensureButlerWorkspaceColumnsExist() {
        let existing = self.tableColumns("butler_workspaces")
        if !existing.contains("bot_id") {
            self.executeSQL("ALTER TABLE butler_workspaces ADD COLUMN bot_id TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("default_doc_group") {
            self.executeSQL("ALTER TABLE butler_workspaces ADD COLUMN default_doc_group TEXT NOT NULL DEFAULT '';")
        }
    }
    
    
    private func ensureButlerSessionColumnsExist() {
        let existing = self.tableColumns("butler_sessions")
        if !existing.contains("workspace_path") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN workspace_path TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("workspace_id") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN workspace_id TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("sort_order") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0;")
        }
        if !existing.contains("bot_id") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN bot_id TEXT NOT NULL DEFAULT 'butler';")
        }
        if !existing.contains("unread_count") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN unread_count INTEGER NOT NULL DEFAULT 0;")
        }
        if !existing.contains("last_message_preview") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN last_message_preview TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("last_read_at") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN last_read_at REAL;")
        }
        if !existing.contains("summary") {
            self.executeSQL("ALTER TABLE butler_sessions ADD COLUMN summary TEXT NOT NULL DEFAULT '';")
        }
    }
    
    
    private func migrateButlerWorkspacesAndOrderIfNeeded() {
        // 1. Promote legacy folder-path-only sessions into explicit `butler_workspaces` rows
        var legacyPaths: [String] = []
        let pathSQL = "SELECT DISTINCT workspace_path FROM butler_sessions WHERE COALESCE(workspace_path, '') != '' AND COALESCE(workspace_id, '') = '';"
        var pathStmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, pathSQL, -1, &pathStmt, nil) == SQLITE_OK {
            while sqlite3_step(pathStmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(pathStmt, 0) {
                    let raw = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !raw.isEmpty { legacyPaths.append(raw) }
                }
            }
        }
        sqlite3_finalize(pathStmt)
        
        if !legacyPaths.isEmpty {
            self.withTransaction {
                for rawPath in legacyPaths {
                    let stdPath = URL(filePath: rawPath).standardizedFileURL.path(percentEncoded: false)
                    let ws = self.findButlerWorkspace(folderPath: stdPath)
                        ?? self.findButlerWorkspace(folderPath: rawPath)
                        ?? {
                            let baseName = URL(filePath: stdPath).lastPathComponent
                            let name = baseName.isEmpty ? stdPath : baseName
                            return self.createButlerWorkspace(name: name, folderPath: stdPath)
                        }()
                    let updateSQL = "UPDATE butler_sessions SET workspace_id = ?, workspace_path = ? WHERE workspace_path = ? AND COALESCE(workspace_id, '') = '';"
                    var updStmt: OpaquePointer?
                    if sqlite3_prepare_v2(self.db, updateSQL, -1, &updStmt, nil) == SQLITE_OK {
                        sqlite3_bind_text(updStmt, 1, ws.id, -1, self.transientDestructor)
                        sqlite3_bind_text(updStmt, 2, ws.folderPath ?? stdPath, -1, self.transientDestructor)
                        sqlite3_bind_text(updStmt, 3, rawPath, -1, self.transientDestructor)
                        sqlite3_step(updStmt)
                    }
                    sqlite3_finalize(updStmt)
                }
            }
        }
        
        // 2. Backfill deterministic sort_order when legacy sessions all share sort_order == 0
        var sessionCount = 0
        var minOrder = 0
        var maxOrder = 0
        var statStmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, "SELECT COUNT(*), COALESCE(MIN(sort_order), 0), COALESCE(MAX(sort_order), 0) FROM butler_sessions;", -1, &statStmt, nil) == SQLITE_OK {
            if sqlite3_step(statStmt) == SQLITE_ROW {
                sessionCount = Int(sqlite3_column_int64(statStmt, 0))
                minOrder = Int(sqlite3_column_int64(statStmt, 1))
                maxOrder = Int(sqlite3_column_int64(statStmt, 2))
            }
        }
        sqlite3_finalize(statStmt)
        
        if sessionCount > 1 && minOrder == 0 && maxOrder == 0 {
            var orderedIDs: [String] = []
            var listStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "SELECT id FROM butler_sessions ORDER BY is_pinned DESC, updated_at DESC;", -1, &listStmt, nil) == SQLITE_OK {
                while sqlite3_step(listStmt) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(listStmt, 0) {
                        orderedIDs.append(String(cString: cStr))
                    }
                }
            }
            sqlite3_finalize(listStmt)
            
            self.withTransaction {
                var updStmt: OpaquePointer?
                if sqlite3_prepare_v2(self.db, "UPDATE butler_sessions SET sort_order = ? WHERE id = ?;", -1, &updStmt, nil) == SQLITE_OK {
                    for (idx, sid) in orderedIDs.enumerated() {
                        sqlite3_reset(updStmt)
                        sqlite3_clear_bindings(updStmt)
                        sqlite3_bind_int(updStmt, 1, Int32((idx + 1) * 10))
                        sqlite3_bind_text(updStmt, 2, sid, -1, self.transientDestructor)
                        sqlite3_step(updStmt)
                    }
                }
                sqlite3_finalize(updStmt)
            }
        }
    }
    
    
    private func migrateLegacyButlerMessagesToSessionIfNeeded() {
        var stmt: OpaquePointer?
        var earliestTitle = AppLanguage.text("历史对话", en: "Previous Chat")
        var minTS = Date().timeIntervalSince1970
        var maxTS = minTS
        var hasDefaultMessages = false
        
        let checkSQL = """
        SELECT MIN(created_at), MAX(created_at),
               (SELECT content FROM butler_messages WHERE session_id = 'default' AND role = 'user' ORDER BY created_at ASC LIMIT 1)
        FROM butler_messages
        WHERE session_id = 'default';
        """
        if sqlite3_prepare_v2(self.db, checkSQL, -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_type(stmt, 0) != SQLITE_NULL {
                hasDefaultMessages = true
                minTS = sqlite3_column_double(stmt, 0)
                maxTS = sqlite3_column_double(stmt, 1)
                if let cStr = sqlite3_column_text(stmt, 2) {
                    let condensed = Self.condensedSessionTitle(from: String(cString: cStr))
                    if !condensed.isEmpty {
                        earliestTitle = condensed
                    }
                }
            }
        }
        sqlite3_finalize(stmt)
        guard hasDefaultMessages else { return }
        
        let insertSQL = """
        INSERT OR IGNORE INTO butler_sessions (id, title, is_pinned, created_at, updated_at)
        VALUES ('default', ?, 0, ?, ?);
        """
        var insStmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, insertSQL, -1, &insStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(insStmt, 1, earliestTitle, -1, self.transientDestructor)
            sqlite3_bind_double(insStmt, 2, minTS)
            sqlite3_bind_double(insStmt, 3, maxTS)
            sqlite3_step(insStmt)
        }
        sqlite3_finalize(insStmt)
    }
    
    
    private static func condensedSessionTitle(from raw: String) -> String {
        let singleLine = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard singleLine.count > 16 else { return singleLine }
        return String(singleLine.prefix(16))
    }
    
    
    // MARK: - Butler Workspaces CRUD
    
    private func parseButlerWorkspaceRow(_ stmt: OpaquePointer?) -> ButlerWorkspaceRecord? {
        guard let stmt,
              let idCStr = sqlite3_column_text(stmt, 0),
              let nameCStr = sqlite3_column_text(stmt, 1)
        else { return nil }
        let rawFolder = sqlite3_column_text(stmt, 2).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawBotID = sqlite3_column_text(stmt, 6).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawDocGroup = sqlite3_column_text(stmt, 7).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ButlerWorkspaceRecord(
            id: String(cString: idCStr),
            name: String(cString: nameCStr),
            folderPath: rawFolder.isEmpty ? nil : rawFolder,
            sortOrder: Int(sqlite3_column_int(stmt, 3)),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
            botID: rawBotID.isEmpty ? nil : rawBotID,
            defaultDocGroup: rawDocGroup.isEmpty ? nil : rawDocGroup
        )
    }
    
    
    func fetchButlerWorkspaces() -> [ButlerWorkspaceRecord] {
        let sql = """
        SELECT id, name, COALESCE(folder_path, ''), sort_order, created_at, updated_at,
               COALESCE(bot_id, ''), COALESCE(default_doc_group, '')
        FROM butler_workspaces
        ORDER BY sort_order ASC, created_at ASC;
        """
        var stmt: OpaquePointer?
        var items: [ButlerWorkspaceRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let record = self.parseButlerWorkspaceRow(stmt) {
                    items.append(record)
                }
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func findButlerWorkspace(folderPath: String) -> ButlerWorkspaceRecord? {
        let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let std = URL(filePath: trimmed).standardizedFileURL.path(percentEncoded: false)
        let sql = """
        SELECT id, name, COALESCE(folder_path, ''), sort_order, created_at, updated_at,
               COALESCE(bot_id, ''), COALESCE(default_doc_group, '')
        FROM butler_workspaces
        WHERE folder_path = ? OR folder_path = ?
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        var match: ButlerWorkspaceRecord?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, std, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, trimmed, -1, self.transientDestructor)
            if sqlite3_step(stmt) == SQLITE_ROW {
                match = self.parseButlerWorkspaceRow(stmt)
            }
        }
        sqlite3_finalize(stmt)
        return match
    }
    
    
    func findButlerWorkspace(botID: String) -> ButlerWorkspaceRecord? {
        let trimmed = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let sql = """
        SELECT id, name, COALESCE(folder_path, ''), sort_order, created_at, updated_at,
               COALESCE(bot_id, ''), COALESCE(default_doc_group, '')
        FROM butler_workspaces
        WHERE bot_id = ?
        ORDER BY sort_order ASC, created_at ASC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        var match: ButlerWorkspaceRecord?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, trimmed, -1, self.transientDestructor)
            if sqlite3_step(stmt) == SQLITE_ROW {
                match = self.parseButlerWorkspaceRow(stmt)
            }
        }
        sqlite3_finalize(stmt)
        return match
    }
    
    
    /// Ensures every Bot owns a dedicated isolated workspace folder under `BotWorkspaces/<botID>`
    /// without requiring manual configuration from the user.
    @discardableResult
    func ensureDedicatedWorkspace(forBotID botID: String, displayName: String) -> ButlerWorkspaceRecord {
        let trimmedBot = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBotID = trimmedBot.isEmpty ? "butler" : trimmedBot
        let sanitizedSlug = cleanBotID
            .map { ($0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")) ? $0 : "_" }
            .reduce(into: "") { $0.append($1) }
        let slug = sanitizedSlug.isEmpty ? "bot" : sanitizedSlug
        let folderURL = self.databaseURL
            .deletingLastPathComponent()
            .appending(path: "BotWorkspaces/\(slug)", directoryHint: .isDirectory)
        let folderPath = folderURL.standardizedFileURL.path(percentEncoded: false)
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        
        if let existing = self.findButlerWorkspace(botID: cleanBotID) {
            if let currentPath = existing.folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !currentPath.isEmpty {
                return existing
            }
            self.updateButlerWorkspaceFolder(id: existing.id, folderPath: folderPath)
            return self.findButlerWorkspace(botID: cleanBotID) ?? existing
        }
        
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = cleanName.isEmpty ? cleanBotID : cleanName
        return self.createButlerWorkspace(
            id: "bot-ws-\(slug)",
            name: resolvedName,
            folderPath: folderPath,
            botID: cleanBotID
        )
    }
    
    
    @discardableResult
    func createButlerWorkspace(
        id: String = UUID().uuidString,
        name: String,
        folderPath: String? = nil,
        botID: String? = nil,
        defaultDocGroup: String? = nil
    ) -> ButlerWorkspaceRecord {
        let now = Date()
        let nowTS = now.timeIntervalSince1970
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = cleanName.isEmpty ? AppLanguage.text("新工作区", en: "Workspace") : cleanName
        let cleanFolder: String = {
            guard let raw = folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return ""
            }
            return URL(filePath: raw).standardizedFileURL.path(percentEncoded: false)
        }()
        let cleanBotID = botID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanDocGroup = defaultDocGroup?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        var nextSort = 10
        var sortStmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, "SELECT COALESCE(MAX(sort_order), 0) + 10 FROM butler_workspaces;", -1, &sortStmt, nil) == SQLITE_OK {
            if sqlite3_step(sortStmt) == SQLITE_ROW {
                nextSort = Int(sqlite3_column_int(sortStmt, 0))
            }
        }
        sqlite3_finalize(sortStmt)
        
        let sql = """
        INSERT OR IGNORE INTO butler_workspaces (id, name, folder_path, sort_order, created_at, updated_at, bot_id, default_doc_group)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, resolvedName, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, cleanFolder, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 4, Int32(nextSort))
            sqlite3_bind_double(stmt, 5, nowTS)
            sqlite3_bind_double(stmt, 6, nowTS)
            sqlite3_bind_text(stmt, 7, cleanBotID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 8, cleanDocGroup, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        
        return ButlerWorkspaceRecord(
            id: id,
            name: resolvedName,
            folderPath: cleanFolder.isEmpty ? nil : cleanFolder,
            sortOrder: nextSort,
            createdAt: now,
            updatedAt: now,
            botID: cleanBotID.isEmpty ? nil : cleanBotID,
            defaultDocGroup: cleanDocGroup.isEmpty ? nil : cleanDocGroup
        )
    }
    
    
    func assignButlerWorkspace(id: String, botID: String?, defaultDocGroup: String? = nil) {
        let cleanBotID = botID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanDocGroup = defaultDocGroup?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.withTransaction {
            if !cleanBotID.isEmpty {
                let clearSQL = "UPDATE butler_workspaces SET bot_id = '' WHERE bot_id = ? AND id != ?;"
                var clearStmt: OpaquePointer?
                if sqlite3_prepare_v2(self.db, clearSQL, -1, &clearStmt, nil) == SQLITE_OK {
                    sqlite3_bind_text(clearStmt, 1, cleanBotID, -1, self.transientDestructor)
                    sqlite3_bind_text(clearStmt, 2, id, -1, self.transientDestructor)
                    sqlite3_step(clearStmt)
                }
                sqlite3_finalize(clearStmt)
            }
            let sql = "UPDATE butler_workspaces SET bot_id = ?, default_doc_group = ?, updated_at = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, cleanBotID, -1, self.transientDestructor)
                sqlite3_bind_text(stmt, 2, cleanDocGroup, -1, self.transientDestructor)
                sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
                sqlite3_bind_text(stmt, 4, id, -1, self.transientDestructor)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        }
    }
    
    
    func clearBotFromWorkspaces(botID: String) {
        let cleanBotID = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBotID.isEmpty else { return }
        let sql = "UPDATE butler_workspaces SET bot_id = '' WHERE bot_id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, cleanBotID, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func renameButlerWorkspace(id: String, name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let sql = "UPDATE butler_workspaces SET name = ?, updated_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, clean, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 3, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func updateButlerWorkspaceFolder(id: String, folderPath: String?) {
        let cleanFolder: String = {
            guard let raw = folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return ""
            }
            return URL(filePath: raw).standardizedFileURL.path(percentEncoded: false)
        }()
        let nowTS = Date().timeIntervalSince1970
        self.withTransaction {
            var wsStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "UPDATE butler_workspaces SET folder_path = ?, updated_at = ? WHERE id = ?;", -1, &wsStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(wsStmt, 1, cleanFolder, -1, self.transientDestructor)
                sqlite3_bind_double(wsStmt, 2, nowTS)
                sqlite3_bind_text(wsStmt, 3, id, -1, self.transientDestructor)
                sqlite3_step(wsStmt)
            }
            sqlite3_finalize(wsStmt)
            
            var sessStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "UPDATE butler_sessions SET workspace_path = ? WHERE workspace_id = ?;", -1, &sessStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(sessStmt, 1, cleanFolder, -1, self.transientDestructor)
                sqlite3_bind_text(sessStmt, 2, id, -1, self.transientDestructor)
                sqlite3_step(sessStmt)
            }
            sqlite3_finalize(sessStmt)
        }
    }
    
    
    func deleteButlerWorkspace(id: String) {
        self.withTransaction {
            var sessStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "UPDATE butler_sessions SET workspace_id = '', workspace_path = '' WHERE workspace_id = ?;", -1, &sessStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(sessStmt, 1, id, -1, self.transientDestructor)
                sqlite3_step(sessStmt)
            }
            sqlite3_finalize(sessStmt)
            
            var wsStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "DELETE FROM butler_workspaces WHERE id = ?;", -1, &wsStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(wsStmt, 1, id, -1, self.transientDestructor)
                sqlite3_step(wsStmt)
            }
            sqlite3_finalize(wsStmt)
        }
    }
    
    
    func reorderButlerWorkspaces(orderedIDs: [String]) {
        self.withTransaction {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "UPDATE butler_workspaces SET sort_order = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                for (idx, wid) in orderedIDs.enumerated() {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_int(stmt, 1, Int32((idx + 1) * 10))
                    sqlite3_bind_text(stmt, 2, wid, -1, self.transientDestructor)
                    sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
        }
    }
    
    
    private static let butlerSessionSelectColumns = """
        SELECT s.id,
               s.title,
               s.is_pinned,
               s.created_at,
               s.updated_at,
               COALESCE((SELECT SUBSTR(m.content, 1, 200) FROM butler_messages m WHERE m.session_id = s.id ORDER BY m.created_at DESC LIMIT 1), ''),
               (SELECT COUNT(*) FROM butler_messages m WHERE m.session_id = s.id),
               CASE WHEN COALESCE(w.id, '') != '' THEN COALESCE(w.folder_path, '') ELSE COALESCE(s.workspace_path, '') END,
               COALESCE(s.workspace_id, ''),
               COALESCE(w.name, ''),
               COALESCE(s.sort_order, 0),
               COALESCE(NULLIF(s.bot_id, ''), 'butler'),
               COALESCE(s.unread_count, 0),
               COALESCE(s.last_message_preview, ''),
               s.last_read_at,
               COALESCE(s.summary, '')
        FROM butler_sessions s
        LEFT JOIN butler_workspaces w ON s.workspace_id = w.id
    """
    
    
    private func parseButlerSessionRow(_ stmt: OpaquePointer?) -> ButlerSessionRecord? {
        guard let stmt,
              let idCStr = sqlite3_column_text(stmt, 0),
              let titleCStr = sqlite3_column_text(stmt, 1)
        else { return nil }
        let preview = sqlite3_column_text(stmt, 5).map { String(cString: $0) } ?? ""
        let rawWorkspacePath = sqlite3_column_text(stmt, 7).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawWorkspaceID = sqlite3_column_text(stmt, 8).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawWorkspaceName = sqlite3_column_text(stmt, 9).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawBotID = sqlite3_column_text(stmt, 11).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "butler"
        let unreadCount = Int(sqlite3_column_int(stmt, 12))
        let storedPreview = sqlite3_column_text(stmt, 13).map { String(cString: $0) } ?? ""
        let lastReadAt: Date? = sqlite3_column_type(stmt, 14) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 14))
        let summary = sqlite3_column_text(stmt, 15).map { String(cString: $0) } ?? ""
        return ButlerSessionRecord(
            id: String(cString: idCStr),
            title: String(cString: titleCStr),
            isPinned: sqlite3_column_int(stmt, 2) != 0,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
            previewText: preview,
            messageCount: Int(sqlite3_column_int64(stmt, 6)),
            workspacePath: rawWorkspacePath.isEmpty ? nil : rawWorkspacePath,
            workspaceID: rawWorkspaceID.isEmpty ? nil : rawWorkspaceID,
            workspaceDisplayName: rawWorkspaceName.isEmpty ? nil : rawWorkspaceName,
            sortOrder: Int(sqlite3_column_int(stmt, 10)),
            botID: rawBotID.isEmpty ? "butler" : rawBotID,
            unreadCount: unreadCount,
            lastMessagePreview: storedPreview.isEmpty ? preview : storedPreview,
            lastReadAt: lastReadAt,
            summary: summary
        )
    }
    
    
    func fetchButlerSessions() -> [ButlerSessionRecord] {
        let sql = """
        \(Self.butlerSessionSelectColumns)
        ORDER BY s.is_pinned DESC, s.sort_order ASC, s.updated_at DESC;
        """
        var stmt: OpaquePointer?
        var sessions: [ButlerSessionRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let record = self.parseButlerSessionRow(stmt) {
                    sessions.append(record)
                }
            }
        }
        sqlite3_finalize(stmt)
        return sessions
    }
    
    
    func fetchLatestSession(forBotID botID: String) -> ButlerSessionRecord? {
        let cleanBotID = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetBot = cleanBotID.isEmpty ? "butler" : cleanBotID
        let sql = """
        \(Self.butlerSessionSelectColumns)
        WHERE COALESCE(NULLIF(s.bot_id, ''), 'butler') = ?
        ORDER BY s.updated_at DESC, s.created_at DESC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        var match: ButlerSessionRecord?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, targetBot, -1, self.transientDestructor)
            if sqlite3_step(stmt) == SQLITE_ROW {
                match = self.parseButlerSessionRow(stmt)
            }
        }
        sqlite3_finalize(stmt)
        return match
    }
    
    
    @discardableResult
    func ensureDirectSession(
        forBotID botID: String,
        defaultTitle: String,
        workspaceID: String? = nil,
        workspacePath: String? = nil
    ) -> ButlerSessionRecord {
        let cleanBotID = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetBot = cleanBotID.isEmpty ? "butler" : cleanBotID
        if let existing = self.fetchLatestSession(forBotID: targetBot) {
            return existing
        }
        return self.createButlerSession(
            title: defaultTitle,
            workspaceID: workspaceID,
            workspacePath: workspacePath,
            botID: targetBot
        )
    }
    
    
    @discardableResult
    func createButlerSession(
        id: String = UUID().uuidString,
        title: String = AppLanguage.text("新对话", en: "New Chat"),
        workspaceID: String? = nil,
        workspacePath: String? = nil,
        botID: String = "butler"
    ) -> ButlerSessionRecord {
        let now = Date()
        let nowTS = now.timeIntervalSince1970
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty ? AppLanguage.text("新对话", en: "New Chat") : cleanTitle
        let cleanBotID = botID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBotID = cleanBotID.isEmpty ? "butler" : cleanBotID
        let cleanWorkspaceID = workspaceID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var cleanWorkspacePath = workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var resolvedWorkspaceName: String? = nil
        
        if !cleanWorkspaceID.isEmpty {
            var wsStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "SELECT name, COALESCE(folder_path, '') FROM butler_workspaces WHERE id = ? LIMIT 1;", -1, &wsStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(wsStmt, 1, cleanWorkspaceID, -1, self.transientDestructor)
                if sqlite3_step(wsStmt) == SQLITE_ROW {
                    if let nameCStr = sqlite3_column_text(wsStmt, 0) {
                        resolvedWorkspaceName = String(cString: nameCStr)
                    }
                    if cleanWorkspacePath.isEmpty, let folderCStr = sqlite3_column_text(wsStmt, 1) {
                        cleanWorkspacePath = String(cString: folderCStr)
                    }
                }
            }
            sqlite3_finalize(wsStmt)
        }
        
        var nextSortOrder = 0
        var sortStmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, "SELECT COALESCE(MIN(sort_order), 10) - 10 FROM butler_sessions WHERE COALESCE(workspace_id, '') = ?;", -1, &sortStmt, nil) == SQLITE_OK {
            sqlite3_bind_text(sortStmt, 1, cleanWorkspaceID, -1, self.transientDestructor)
            if sqlite3_step(sortStmt) == SQLITE_ROW {
                nextSortOrder = Int(sqlite3_column_int(sortStmt, 0))
            }
        }
        sqlite3_finalize(sortStmt)
        
        let sql = """
        INSERT OR IGNORE INTO butler_sessions (id, title, is_pinned, workspace_id, workspace_path, sort_order, created_at, updated_at, bot_id, unread_count, last_message_preview)
        VALUES (?, ?, 0, ?, ?, ?, ?, ?, ?, 0, '');
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, resolvedTitle, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, cleanWorkspaceID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, cleanWorkspacePath, -1, self.transientDestructor)
            sqlite3_bind_int(stmt, 5, Int32(nextSortOrder))
            sqlite3_bind_double(stmt, 6, nowTS)
            sqlite3_bind_double(stmt, 7, nowTS)
            sqlite3_bind_text(stmt, 8, resolvedBotID, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        return ButlerSessionRecord(
            id: id,
            title: resolvedTitle,
            isPinned: false,
            createdAt: now,
            updatedAt: now,
            previewText: "",
            messageCount: 0,
            workspacePath: cleanWorkspacePath.isEmpty ? nil : cleanWorkspacePath,
            workspaceID: cleanWorkspaceID.isEmpty ? nil : cleanWorkspaceID,
            workspaceDisplayName: resolvedWorkspaceName,
            sortOrder: nextSortOrder,
            botID: resolvedBotID,
            unreadCount: 0,
            lastMessagePreview: "",
            lastReadAt: nil
        )
    }
    
    
    func markSessionRead(id: String) {
        let sql = "UPDATE butler_sessions SET unread_count = 0, last_read_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 2, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func incrementSessionUnread(id: String, preview: String) {
        let trimmed = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = String(trimmed.prefix(200))
        let sql = """
        UPDATE butler_sessions
        SET unread_count = COALESCE(unread_count, 0) + 1,
            last_message_preview = CASE WHEN ? != '' THEN ? ELSE last_message_preview END,
            updated_at = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, clipped, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, clipped, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 4, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func updateButlerSessionWorkspace(id: String, workspaceID: String?, workspacePath: String?) {
        let cleanID = workspaceID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanPath = workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sql = "UPDATE butler_sessions SET workspace_id = ?, workspace_path = ?, updated_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, cleanID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, cleanPath, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 4, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func updateButlerSessionWorkspace(id: String, workspacePath: String?) {
        self.updateButlerSessionWorkspace(id: id, workspaceID: nil, workspacePath: workspacePath)
    }
    
    
    func moveButlerSession(
        id: String,
        toWorkspaceID targetWorkspaceID: String?,
        orderedSessionIDs: [String],
        isPinned: Bool? = nil
    ) {
        let cleanWSID = targetWorkspaceID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nowTS = Date().timeIntervalSince1970
        self.withTransaction {
            var resolvedFolderPath = ""
            if !cleanWSID.isEmpty {
                var wsStmt: OpaquePointer?
                if sqlite3_prepare_v2(self.db, "SELECT COALESCE(folder_path, '') FROM butler_workspaces WHERE id = ? LIMIT 1;", -1, &wsStmt, nil) == SQLITE_OK {
                    sqlite3_bind_text(wsStmt, 1, cleanWSID, -1, self.transientDestructor)
                    if sqlite3_step(wsStmt) == SQLITE_ROW, let cStr = sqlite3_column_text(wsStmt, 0) {
                        resolvedFolderPath = String(cString: cStr)
                    }
                }
                sqlite3_finalize(wsStmt)
            }
            
            let updateSQL = """
            UPDATE butler_sessions
            SET workspace_id = ?,
                workspace_path = ?,
                is_pinned = COALESCE(?, is_pinned),
                updated_at = ?
            WHERE id = ?;
            """
            var updStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, updateSQL, -1, &updStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(updStmt, 1, cleanWSID, -1, self.transientDestructor)
                sqlite3_bind_text(updStmt, 2, resolvedFolderPath, -1, self.transientDestructor)
                if let isPinned {
                    sqlite3_bind_int(updStmt, 3, isPinned ? 1 : 0)
                } else {
                    sqlite3_bind_null(updStmt, 3)
                }
                sqlite3_bind_double(updStmt, 4, nowTS)
                sqlite3_bind_text(updStmt, 5, id, -1, self.transientDestructor)
                sqlite3_step(updStmt)
            }
            sqlite3_finalize(updStmt)
            
            var sortStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "UPDATE butler_sessions SET sort_order = ? WHERE id = ?;", -1, &sortStmt, nil) == SQLITE_OK {
                for (idx, sid) in orderedSessionIDs.enumerated() {
                    sqlite3_reset(sortStmt)
                    sqlite3_clear_bindings(sortStmt)
                    sqlite3_bind_int(sortStmt, 1, Int32((idx + 1) * 10))
                    sqlite3_bind_text(sortStmt, 2, sid, -1, self.transientDestructor)
                    sqlite3_step(sortStmt)
                }
            }
            sqlite3_finalize(sortStmt)
        }
    }
    
    
    func renameButlerSession(id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let sql = "UPDATE butler_sessions SET title = ?, updated_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, trimmed, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 3, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func toggleButlerSessionPinned(id: String, isPinned: Bool) {
        let sql = "UPDATE butler_sessions SET is_pinned = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
            sqlite3_bind_text(stmt, 2, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func deleteButlerSession(id: String) {
        self.withTransaction {
            let msgSQL = "DELETE FROM butler_messages WHERE session_id = ?;"
            var msgStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, msgSQL, -1, &msgStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(msgStmt, 1, id, -1, self.transientDestructor)
                sqlite3_step(msgStmt)
            }
            sqlite3_finalize(msgStmt)
            
            let sessSQL = "DELETE FROM butler_sessions WHERE id = ?;"
            var sessStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, sessSQL, -1, &sessStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(sessStmt, 1, id, -1, self.transientDestructor)
                sqlite3_step(sessStmt)
            }
            sqlite3_finalize(sessStmt)
        }
    }
    
    
    func fetchButlerMessages(sessionID: String? = nil, limit: Int = 120) -> [ButlerChatMessage] {
        let sql: String = if sessionID != nil {
            """
            SELECT id, session_id, role, content, actions_json, created_at
            FROM (
                SELECT id, session_id, role, content, actions_json, created_at
                FROM butler_messages
                WHERE session_id = ?
                ORDER BY created_at DESC
                LIMIT ?
            )
            ORDER BY created_at ASC;
            """
        } else {
            """
            SELECT id, session_id, role, content, actions_json, created_at
            FROM (
                SELECT id, session_id, role, content, actions_json, created_at
                FROM butler_messages
                ORDER BY created_at DESC
                LIMIT ?
            )
            ORDER BY created_at ASC;
            """
        }
        var stmt: OpaquePointer?
        var items: [ButlerChatMessage] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            if let sessionID {
                sqlite3_bind_text(stmt, 1, sessionID, -1, self.transientDestructor)
                sqlite3_bind_int64(stmt, 2, Int64(max(1, limit)))
            } else {
                sqlite3_bind_int64(stmt, 1, Int64(max(1, limit)))
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let idCStr = sqlite3_column_text(stmt, 0),
                    let sessCStr = sqlite3_column_text(stmt, 1),
                    let roleCStr = sqlite3_column_text(stmt, 2),
                    let contentCStr = sqlite3_column_text(stmt, 3),
                    let actionsCStr = sqlite3_column_text(stmt, 4)
                else { continue }
                items.append(ButlerChatMessage(
                    id: String(cString: idCStr),
                    sessionID: String(cString: sessCStr),
                    role: String(cString: roleCStr),
                    content: String(cString: contentCStr),
                    actionsJSON: String(cString: actionsCStr),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func appendButlerMessage(_ message: ButlerChatMessage) {
        let resolvedSessionID = message.sessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "default"
            : message.sessionID
        self.withTransaction {
            _ = self.createButlerSession(id: resolvedSessionID)
            
            let sql = "INSERT OR REPLACE INTO butler_messages (id, session_id, role, content, actions_json, created_at) VALUES (?, ?, ?, ?, ?, ?);"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, message.id, -1, self.transientDestructor)
                sqlite3_bind_text(stmt, 2, resolvedSessionID, -1, self.transientDestructor)
                sqlite3_bind_text(stmt, 3, message.role, -1, self.transientDestructor)
                sqlite3_bind_text(stmt, 4, message.content, -1, self.transientDestructor)
                sqlite3_bind_text(stmt, 5, message.actionsJSON, -1, self.transientDestructor)
                sqlite3_bind_double(stmt, 6, message.createdAt.timeIntervalSince1970)
                let rc = sqlite3_step(stmt)
                if rc != SQLITE_DONE {
                    self.logSQLiteError(#function, code: rc)
                }
            }
            sqlite3_finalize(stmt)
            
            // Update session updated_at and auto-title untitled sessions on the first user turn
            let ts = message.createdAt.timeIntervalSince1970
            if message.role == "user" {
                let candidateTitle = Self.condensedSessionTitle(from: message.content)
                if !candidateTitle.isEmpty {
                    let titleSQL = """
                    UPDATE butler_sessions
                    SET title = CASE WHEN title IN ('新对话', 'New Chat', '历史对话', 'Previous Chat') THEN ? ELSE title END,
                        updated_at = MAX(updated_at, ?)
                    WHERE id = ?;
                    """
                    var tStmt: OpaquePointer?
                    if sqlite3_prepare_v2(self.db, titleSQL, -1, &tStmt, nil) == SQLITE_OK {
                        sqlite3_bind_text(tStmt, 1, candidateTitle, -1, self.transientDestructor)
                        sqlite3_bind_double(tStmt, 2, ts)
                        sqlite3_bind_text(tStmt, 3, resolvedSessionID, -1, self.transientDestructor)
                        sqlite3_step(tStmt)
                    }
                    sqlite3_finalize(tStmt)
                    return
                }
            }
            let touchSQL = "UPDATE butler_sessions SET updated_at = MAX(updated_at, ?) WHERE id = ?;"
            var touchStmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, touchSQL, -1, &touchStmt, nil) == SQLITE_OK {
                sqlite3_bind_double(touchStmt, 1, ts)
                sqlite3_bind_text(touchStmt, 2, resolvedSessionID, -1, self.transientDestructor)
                sqlite3_step(touchStmt)
            }
            sqlite3_finalize(touchStmt)
        }
    }
    
    
    func clearButlerMessages(sessionID: String? = nil) {
        if let sessionID {
            let sql = "DELETE FROM butler_messages WHERE session_id = ?;"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, sessionID, -1, self.transientDestructor)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        } else {
            self.executeSQL("DELETE FROM butler_messages;")
            self.executeSQL("DELETE FROM butler_sessions;")
        }
    }
    
    
    func saveWorkspaceLiveState(slot: String = "active_workspace", payloadJSON: String) {
        let sql = """
        INSERT INTO workspace_live_state (slot, payload_json, updated_at)
        VALUES (?, ?, ?)
        ON CONFLICT(slot) DO UPDATE SET payload_json = excluded.payload_json, updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, slot, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, payloadJSON, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func queryWorkspaceLiveState(slot: String = "active_workspace") -> String? {
        let sql = "SELECT payload_json FROM workspace_live_state WHERE slot = ? LIMIT 1;"
        var stmt: OpaquePointer?
        var result: String?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, slot, -1, self.transientDestructor)
            if sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
                result = String(cString: cStr)
            }
        }
        sqlite3_finalize(stmt)
        return result
    }
    
    
    @discardableResult
    func enqueueAgentCommand(actionType: String, payloadJSON: String) -> Int64 {
        let sql = "INSERT INTO agent_command_queue (action_type, payload_json, status, created_at) VALUES (?, ?, 'pending', ?);"
        var stmt: OpaquePointer?
        var insertedID: Int64 = 0
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, actionType, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, payloadJSON, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            if sqlite3_step(stmt) == SQLITE_DONE {
                insertedID = sqlite3_last_insert_rowid(self.db)
            }
        }
        sqlite3_finalize(stmt)
        return insertedID
    }
    
    
    func fetchPendingAgentCommands(limit: Int = 20) -> [QueuedAgentCommand] {
        let sql = """
        SELECT id, action_type, payload_json, status, result_note, created_at, executed_at
        FROM agent_command_queue
        WHERE status = 'pending'
        ORDER BY id ASC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        var items: [QueuedAgentCommand] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, Int64(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let typeCStr = sqlite3_column_text(stmt, 1),
                    let payloadCStr = sqlite3_column_text(stmt, 2),
                    let statusCStr = sqlite3_column_text(stmt, 3),
                    let noteCStr = sqlite3_column_text(stmt, 4)
                else { continue }
                let execDate: Date? = sqlite3_column_type(stmt, 6) == SQLITE_NULL
                    ? nil
                    : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
                items.append(QueuedAgentCommand(
                    id: sqlite3_column_int64(stmt, 0),
                    actionType: String(cString: typeCStr),
                    payloadJSON: String(cString: payloadCStr),
                    status: String(cString: statusCStr),
                    resultNote: String(cString: noteCStr),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                    executedAt: execDate
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func markAgentCommandExecuted(id: Int64, status: String = "executed", resultNote: String = "") {
        let sql = "UPDATE agent_command_queue SET status = ?, result_note = ?, executed_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, status, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, resultNote, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 4, id)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    // MARK: - Unified AI Conversation Archive (Memory Extraction Source)
    
    func appendAIConversationLog(_ record: AIConversationLogRecord) {
        let cleanContent = record.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanContent.isEmpty else { return }
        let sql = """
        INSERT OR REPLACE INTO ai_conversation_logs (
            id, channel, session_id, workspace_name, bot_id, role, content, created_at, memory_extracted
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, record.id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, record.channel, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, record.sessionID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, record.workspaceName, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, record.botID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, record.role, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 7, cleanContent, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 8, record.createdAt.timeIntervalSince1970)
            sqlite3_bind_int(stmt, 9, record.memoryExtracted ? 1 : 0)
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE {
                self.logSQLiteError(#function, code: rc)
            }
        }
        sqlite3_finalize(stmt)
    }
    
    
    func fetchAIConversationLogs(
        channel: String? = nil,
        sessionID: String? = nil,
        onlyUnextracted: Bool = false,
        limit: Int = 80
    ) -> [AIConversationLogRecord] {
        var clauses: [String] = []
        if channel != nil { clauses.append("channel = ?") }
        if sessionID != nil { clauses.append("session_id = ?") }
        if onlyUnextracted { clauses.append("memory_extracted = 0") }
        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = """
        SELECT id, channel, session_id, workspace_name, bot_id, role, content, created_at, memory_extracted
        FROM (
            SELECT id, channel, session_id, workspace_name, bot_id, role, content, created_at, memory_extracted
            FROM ai_conversation_logs
            \(whereClause)
            ORDER BY created_at DESC
            LIMIT ?
        )
        ORDER BY created_at ASC;
        """
        var stmt: OpaquePointer?
        var items: [AIConversationLogRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            var bindIdx: Int32 = 1
            if let channel {
                sqlite3_bind_text(stmt, bindIdx, channel, -1, self.transientDestructor)
                bindIdx += 1
            }
            if let sessionID {
                sqlite3_bind_text(stmt, bindIdx, sessionID, -1, self.transientDestructor)
                bindIdx += 1
            }
            sqlite3_bind_int64(stmt, bindIdx, Int64(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard
                    let idCStr = sqlite3_column_text(stmt, 0),
                    let chCStr = sqlite3_column_text(stmt, 1),
                    let sessCStr = sqlite3_column_text(stmt, 2),
                    let wsCStr = sqlite3_column_text(stmt, 3),
                    let botCStr = sqlite3_column_text(stmt, 4),
                    let roleCStr = sqlite3_column_text(stmt, 5),
                    let contentCStr = sqlite3_column_text(stmt, 6)
                else { continue }
                items.append(AIConversationLogRecord(
                    id: String(cString: idCStr),
                    channel: String(cString: chCStr),
                    sessionID: String(cString: sessCStr),
                    workspaceName: String(cString: wsCStr),
                    botID: String(cString: botCStr),
                    role: String(cString: roleCStr),
                    content: String(cString: contentCStr),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7)),
                    memoryExtracted: sqlite3_column_int(stmt, 8) != 0
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    func countUnextractedAIConversationUserTurns() -> Int {
        let sql = "SELECT COUNT(*) FROM ai_conversation_logs WHERE memory_extracted = 0 AND role = 'user';"
        var stmt: OpaquePointer?
        var count = 0
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
        }
        sqlite3_finalize(stmt)
        return count
    }
    
    
    func markAIConversationLogsExtracted(ids: [String]) {
        guard !ids.isEmpty else { return }
        self.withTransaction {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "UPDATE ai_conversation_logs SET memory_extracted = 1 WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                for id in ids {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
                    sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
        }
    }
    
    
    // MARK: - Private SQLite Bind Helpers
    
    private static func bindOptionalDouble(_ stmt: OpaquePointer?, index: Int32, value: Double?) {
        if let value {
            sqlite3_bind_double(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }
    
    
    // MARK: - Butler Session Summaries & Autonomous Agent Tasks
    
    func createAutonomousAgentTablesIfNeeded() {
        self.executeSQL("""
        CREATE TABLE IF NOT EXISTS autonomous_agent_tasks (
            id TEXT PRIMARY KEY,
            bot_id TEXT NOT NULL,
            mission_key TEXT NOT NULL,
            title TEXT NOT NULL,
            detail TEXT NOT NULL DEFAULT '',
            deliverable_type TEXT NOT NULL DEFAULT '',
            deliverable_id TEXT NOT NULL DEFAULT '',
            deliverable_title TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL DEFAULT 'completed',
            created_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_autonomous_tasks_created ON autonomous_agent_tasks(created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_autonomous_tasks_bot ON autonomous_agent_tasks(bot_id, created_at DESC);
        """)
        self.ensureAutonomousTaskColumnsExist()
    }


    /// Adds the delegated-task lifecycle columns to databases created before the delegation loop existed.
    private func ensureAutonomousTaskColumnsExist() {
        let existing = self.tableColumns("autonomous_agent_tasks")
        if !existing.contains("goal") {
            self.executeSQL("ALTER TABLE autonomous_agent_tasks ADD COLUMN goal TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("attempt") {
            self.executeSQL("ALTER TABLE autonomous_agent_tasks ADD COLUMN attempt INTEGER NOT NULL DEFAULT 0;")
        }
        if !existing.contains("failure_kind") {
            self.executeSQL("ALTER TABLE autonomous_agent_tasks ADD COLUMN failure_kind TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("failure_detail") {
            self.executeSQL("ALTER TABLE autonomous_agent_tasks ADD COLUMN failure_detail TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("workspace_path") {
            self.executeSQL("ALTER TABLE autonomous_agent_tasks ADD COLUMN workspace_path TEXT NOT NULL DEFAULT '';")
        }
        if !existing.contains("reported_at") {
            self.executeSQL("ALTER TABLE autonomous_agent_tasks ADD COLUMN reported_at REAL;")
        }
    }
    
    func updateButlerSessionSummary(id: String, summary: String) {
        let clean = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !clean.isEmpty else { return }
        let sql = "UPDATE butler_sessions SET summary = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, String(clean.prefix(600)), -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, id, -1, self.transientDestructor)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }
    
    
    func fetchRecentButlerSessionSummaries(
        forBotID botID: String,
        excludingSessionID: String? = nil,
        limit: Int = 5
    ) -> [ButlerSessionRecord] {
        let targetBot = botID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "butler" : botID
        let excluded = excludingSessionID ?? ""
        let sql = """
        \(Self.butlerSessionSelectColumns)
        WHERE COALESCE(NULLIF(s.bot_id, ''), 'butler') = ?
          AND s.id != ?
          AND COALESCE(s.summary, '') != ''
        ORDER BY s.updated_at DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        var items: [ButlerSessionRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, targetBot, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, excluded, -1, self.transientDestructor)
            sqlite3_bind_int64(stmt, 3, Int64(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let record = self.parseButlerSessionRow(stmt) {
                    items.append(record)
                }
            }
        }
        sqlite3_finalize(stmt)
        return items
    }
    
    
    nonisolated struct AutonomousTaskRow: Identifiable, Codable, Sendable, Equatable {
        var id: String
        var botID: String
        var missionKey: String
        var title: String
        var detail: String
        var deliverableType: String
        var deliverableID: String
        var deliverableTitle: String
        var status: String
        var createdAt: Date
        /// What the delegating side asked for; empty for autonomous patrol rounds.
        var goal: String = ""
        /// How many worker attempts this task already spent.
        var attempt: Int = 0
        /// `DelegatedTaskFailureKind.rawValue` of the last failed attempt; empty when the task never failed.
        var failureKind: String = ""
        var failureDetail: String = ""
        /// Bot workspace the worker ran in; empty for rounds that never touched a workspace.
        var workspacePath: String = ""
        /// When the result was injected back into the Chief Butler session; `nil` while unreported.
        var reportedAt: Date? = nil
    }


    func upsertAutonomousTask(_ task: AutonomousTaskRow) {
        let sql = """
        INSERT INTO autonomous_agent_tasks (
            id, bot_id, mission_key, title, detail,
            deliverable_type, deliverable_id, deliverable_title, status, created_at,
            goal, attempt, failure_kind, failure_detail, workspace_path, reported_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            detail = excluded.detail,
            deliverable_type = excluded.deliverable_type,
            deliverable_id = excluded.deliverable_id,
            deliverable_title = excluded.deliverable_title,
            status = excluded.status,
            goal = excluded.goal,
            attempt = excluded.attempt,
            failure_kind = excluded.failure_kind,
            failure_detail = excluded.failure_detail,
            workspace_path = excluded.workspace_path,
            reported_at = excluded.reported_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, task.id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, task.botID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, task.missionKey, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, task.title, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, task.detail, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, task.deliverableType, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 7, task.deliverableID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 8, task.deliverableTitle, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 9, task.status, -1, self.transientDestructor)
            sqlite3_bind_double(stmt, 10, task.createdAt.timeIntervalSince1970)
            sqlite3_bind_text(stmt, 11, task.goal, -1, self.transientDestructor)
            sqlite3_bind_int64(stmt, 12, Int64(max(0, task.attempt)))
            sqlite3_bind_text(stmt, 13, task.failureKind, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 14, task.failureDetail, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 15, task.workspacePath, -1, self.transientDestructor)
            Self.bindOptionalDouble(stmt, index: 16, value: task.reportedAt?.timeIntervalSince1970)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }


    func fetchAutonomousTask(id: String) -> AutonomousTaskRow? {
        let sql = """
        \(Self.autonomousTaskSelectColumns)
        FROM autonomous_agent_tasks
        WHERE id = ?
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        var match: AutonomousTaskRow?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, id, -1, self.transientDestructor)
            if sqlite3_step(stmt) == SQLITE_ROW, let row = self.parseAutonomousTaskRow(stmt) {
                match = row
            }
        }
        sqlite3_finalize(stmt)
        return match
    }


    func fetchRecentAutonomousTasks(limit: Int = 20) -> [AutonomousTaskRow] {
        let sql = """
        \(Self.autonomousTaskSelectColumns)
        FROM autonomous_agent_tasks
        ORDER BY created_at DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        var items: [AutonomousTaskRow] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, Int64(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let row = self.parseAutonomousTaskRow(stmt) else { continue }
                items.append(row)
            }
        }
        sqlite3_finalize(stmt)
        return items
    }


    /// Counts completed autonomous tasks since `date` with a single SQL aggregate instead of loading rows.
    func countCompletedAutonomousTasks(since date: Date) -> Int {
        let sql = """
        SELECT COUNT(*)
        FROM autonomous_agent_tasks
        WHERE status = 'completed' AND created_at >= ?;
        """
        var stmt: OpaquePointer?
        var count = 0
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, date.timeIntervalSince1970)
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
        }
        sqlite3_finalize(stmt)
        return count
    }


    private static let autonomousTaskSelectColumns = """
    SELECT id, bot_id, mission_key, title, detail,
           deliverable_type, deliverable_id, deliverable_title, status, created_at,
           COALESCE(goal, ''), COALESCE(attempt, 0), COALESCE(failure_kind, ''),
           COALESCE(failure_detail, ''), COALESCE(workspace_path, ''), reported_at
    """


    private func parseAutonomousTaskRow(_ stmt: OpaquePointer?) -> AutonomousTaskRow? {
        guard let idCStr = sqlite3_column_text(stmt, 0),
              let botCStr = sqlite3_column_text(stmt, 1),
              let keyCStr = sqlite3_column_text(stmt, 2),
              let titleCStr = sqlite3_column_text(stmt, 3)
        else { return nil }
        let reportedAt: Date? = sqlite3_column_type(stmt, 15) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 15))
        return AutonomousTaskRow(
            id: String(cString: idCStr),
            botID: String(cString: botCStr),
            missionKey: String(cString: keyCStr),
            title: String(cString: titleCStr),
            detail: sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "",
            deliverableType: sqlite3_column_text(stmt, 5).map { String(cString: $0) } ?? "",
            deliverableID: sqlite3_column_text(stmt, 6).map { String(cString: $0) } ?? "",
            deliverableTitle: sqlite3_column_text(stmt, 7).map { String(cString: $0) } ?? "",
            status: sqlite3_column_text(stmt, 8).map { String(cString: $0) } ?? "completed",
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9)),
            goal: sqlite3_column_text(stmt, 10).map { String(cString: $0) } ?? "",
            attempt: Int(sqlite3_column_int64(stmt, 11)),
            failureKind: sqlite3_column_text(stmt, 12).map { String(cString: $0) } ?? "",
            failureDetail: sqlite3_column_text(stmt, 13).map { String(cString: $0) } ?? "",
            workspacePath: sqlite3_column_text(stmt, 14).map { String(cString: $0) } ?? "",
            reportedAt: reportedAt
        )
    }
}


// MARK: - Bot Automations (schedules & triggers)

/// One automation a Bot owns: what to run, when it fires, and how the last round went.
nonisolated struct BotAutomationRecord: Codable, Equatable, Sendable, Identifiable {

    var id: String
    var botID: String
    var title: String
    /// What one unattended round must accomplish.
    var prompt: String
    /// `"schedule"` | `"event"`; see `BotAutomationTriggerKind`.
    var triggerKind: String
    /// `"hourly"` | `"daily"` | `"weekdays"` | `"weekly"` | `"cron"`; see `BotAutomationScheduleKind`.
    var scheduleKind: String
    var hour: Int
    var minute: Int
    /// Calendar weekday, `1` = Sunday … `7` = Saturday.
    var weekday: Int
    var cron: String
    /// `ProactiveSignalKind.rawValue` when `triggerKind == "event"`.
    var eventKind: String
    var isPaused: Bool
    /// Slot of the last completed round, so one schedule slot never fires twice.
    var lastRunKey: String
    var lastRunAt: Date?
    var runCount: Int
    var createdAt: Date
    var updatedAt: Date
}


extension CotLocalDatabase {

    func createBotAutomationsTableIfNeeded() {
        self.executeSQL("""
        CREATE TABLE IF NOT EXISTS bot_automations (
            id TEXT PRIMARY KEY,
            bot_id TEXT NOT NULL,
            title TEXT NOT NULL,
            prompt TEXT NOT NULL DEFAULT '',
            trigger_kind TEXT NOT NULL DEFAULT 'schedule',
            schedule_kind TEXT NOT NULL DEFAULT 'daily',
            hour INTEGER NOT NULL DEFAULT 9,
            minute INTEGER NOT NULL DEFAULT 0,
            weekday INTEGER NOT NULL DEFAULT 2,
            cron TEXT NOT NULL DEFAULT '',
            event_kind TEXT NOT NULL DEFAULT '',
            is_paused INTEGER NOT NULL DEFAULT 0,
            last_run_key TEXT NOT NULL DEFAULT '',
            last_run_at REAL,
            run_count INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_bot_automations_bot ON bot_automations(bot_id, created_at ASC);
        """)
    }


    func upsertBotAutomation(_ record: BotAutomationRecord) {
        let sql = """
        INSERT INTO bot_automations (
            id, bot_id, title, prompt, trigger_kind, schedule_kind,
            hour, minute, weekday, cron, event_kind,
            is_paused, last_run_key, last_run_at, run_count, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            bot_id = excluded.bot_id,
            title = excluded.title,
            prompt = excluded.prompt,
            trigger_kind = excluded.trigger_kind,
            schedule_kind = excluded.schedule_kind,
            hour = excluded.hour,
            minute = excluded.minute,
            weekday = excluded.weekday,
            cron = excluded.cron,
            event_kind = excluded.event_kind,
            is_paused = excluded.is_paused,
            last_run_key = excluded.last_run_key,
            last_run_at = excluded.last_run_at,
            run_count = excluded.run_count,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, record.id, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, record.botID, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 3, record.title, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 4, record.prompt, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 5, record.triggerKind, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 6, record.scheduleKind, -1, self.transientDestructor)
            sqlite3_bind_int64(stmt, 7, Int64(record.hour))
            sqlite3_bind_int64(stmt, 8, Int64(record.minute))
            sqlite3_bind_int64(stmt, 9, Int64(record.weekday))
            sqlite3_bind_text(stmt, 10, record.cron, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 11, record.eventKind, -1, self.transientDestructor)
            sqlite3_bind_int64(stmt, 12, record.isPaused ? 1 : 0)
            sqlite3_bind_text(stmt, 13, record.lastRunKey, -1, self.transientDestructor)
            Self.bindOptionalDouble(stmt, index: 14, value: record.lastRunAt?.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 15, Int64(record.runCount))
            sqlite3_bind_double(stmt, 16, record.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 17, record.updatedAt.timeIntervalSince1970)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }


    func fetchBotAutomations(botID: String? = nil) -> [BotAutomationRecord] {
        let filter = botID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sql = """
        SELECT id, bot_id, title, prompt, trigger_kind, schedule_kind,
               hour, minute, weekday, cron, event_kind,
               is_paused, last_run_key, last_run_at, run_count, created_at, updated_at
        FROM bot_automations
        WHERE (? = '' OR bot_id = ?)
        ORDER BY created_at ASC;
        """
        var stmt: OpaquePointer?
        var items: [BotAutomationRecord] = []
        if sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, filter, -1, self.transientDestructor)
            sqlite3_bind_text(stmt, 2, filter, -1, self.transientDestructor)
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idCStr = sqlite3_column_text(stmt, 0),
                      let botCStr = sqlite3_column_text(stmt, 1),
                      let titleCStr = sqlite3_column_text(stmt, 2)
                else { continue }
                let lastRunRaw = sqlite3_column_type(stmt, 13) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 13)
                items.append(BotAutomationRecord(
                    id: String(cString: idCStr),
                    botID: String(cString: botCStr),
                    title: String(cString: titleCStr),
                    prompt: sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? "",
                    triggerKind: sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "schedule",
                    scheduleKind: sqlite3_column_text(stmt, 5).map { String(cString: $0) } ?? "daily",
                    hour: Int(sqlite3_column_int64(stmt, 6)),
                    minute: Int(sqlite3_column_int64(stmt, 7)),
                    weekday: Int(sqlite3_column_int64(stmt, 8)),
                    cron: sqlite3_column_text(stmt, 9).map { String(cString: $0) } ?? "",
                    eventKind: sqlite3_column_text(stmt, 10).map { String(cString: $0) } ?? "",
                    isPaused: sqlite3_column_int64(stmt, 11) != 0,
                    lastRunKey: sqlite3_column_text(stmt, 12).map { String(cString: $0) } ?? "",
                    lastRunAt: lastRunRaw.map { Date(timeIntervalSince1970: $0) },
                    runCount: Int(sqlite3_column_int64(stmt, 14)),
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 15)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 16))
                ))
            }
        }
        sqlite3_finalize(stmt)
        return items
    }


    @discardableResult
    func deleteBotAutomation(id: String) -> Bool {
        let target = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        var stmt: OpaquePointer?
        var removed = false
        if sqlite3_prepare_v2(self.db, "DELETE FROM bot_automations WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, target, -1, self.transientDestructor)
            sqlite3_step(stmt)
            removed = sqlite3_changes(self.db) > 0
        }
        sqlite3_finalize(stmt)
        return removed
    }
}
