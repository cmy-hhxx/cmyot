//
//  CotAIContextBus.swift
//
//  CotEditor
//  https://coteditor.com
//

import Foundation

/// MCP-inspired resource categories shared across News Companion, Editor AI actions, Memory, and Butler surfaces.
nonisolated enum CotAIResourceKind: String, Codable, Hashable, Sendable {
    case newsArticle
    case newsExcerpt
    case relatedNews
    case editorDocument
    case editorSelection
    case botMemory
    case weeklyReportDraft
}


/// A single typed context resource that any CotEditor AI surface can attach and inspect.
nonisolated struct CotAIResource: Identifiable, Equatable, Hashable, Sendable {
    
    let id: String
    let uri: String
    let kind: CotAIResourceKind
    let title: String
    let subtitle: String
    let content: String
    /// Higher priority resources are preserved first when enforcing the character budget.
    let priority: Int
}


/// Snapshot of all available cross-surface context for an AI turn.
nonisolated struct CotAIContextEnvelope: Equatable, Sendable {
    
    var resources: [CotAIResource]
    
    init(resources: [CotAIResource] = []) {
        self.resources = resources
    }
    
    
    mutating func append(_ resource: CotAIResource) {
        let trimmed = resource.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !self.resources.contains(where: { $0.uri == resource.uri }) {
            self.resources.append(CotAIResource(
                id: resource.id,
                uri: resource.uri,
                kind: resource.kind,
                title: resource.title,
                subtitle: resource.subtitle,
                content: trimmed,
                priority: resource.priority
            ))
        }
    }
}


/// Pure, deterministic context assembler, suggestion planner, and cross-surface formatter.
nonisolated enum CotAIContextBus {
    
    /// Builds a structured `CotAIContextEnvelope` for a News Companion turn from article, quote, memory,
    /// active editor document, and related feed items.
    static func buildNewsEnvelope(
        item: AIHotNewsItem,
        articleBlocks: [NewsArticleBlock],
        quotedExcerpt: String? = nil,
        relatedItems: [AIHotNewsItem] = [],
        memorySummary: String? = nil,
        activeEditorTitle: String? = nil,
        activeEditorExcerpt: String? = nil
    ) -> CotAIContextEnvelope {
        var envelope = CotAIContextEnvelope()
        
        if let quote = quotedExcerpt?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty {
            envelope.append(CotAIResource(
                id: "quote:\(item.id)",
                uri: "cot://news/\(item.id)/excerpt",
                kind: .newsExcerpt,
                title: "Quoted Excerpt",
                subtitle: item.title,
                content: String(quote.prefix(1200)),
                priority: 100
            ))
        }
        
        let bodyText = articleBlocks.map(\.markdownText).joined(separator: "\n\n")
        let fallbackSummary = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedBody = bodyText.isEmpty ? fallbackSummary : bodyText
        let publisher = item.displayPublisherLabel.isEmpty ? item.resolvedCategory.badgeLabel : item.displayPublisherLabel
        
        if !resolvedBody.isEmpty {
            envelope.append(CotAIResource(
                id: "article:\(item.id)",
                uri: "cot://news/\(item.id)",
                kind: .newsArticle,
                title: item.title,
                subtitle: publisher,
                content: String(resolvedBody.prefix(4400)),
                priority: 90
            ))
        }
        
        if let editorExcerpt = activeEditorExcerpt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !editorExcerpt.isEmpty
        {
            let docTitle = (activeEditorTitle?.isEmpty == false) ? activeEditorTitle! : "Active Document"
            envelope.append(CotAIResource(
                id: "editor:active",
                uri: "cot://editor/active",
                kind: .editorDocument,
                title: docTitle,
                subtitle: "Editor Context",
                content: String(editorExcerpt.prefix(1200)),
                priority: 70
            ))
        }
        
        if let memory = memorySummary?.trimmingCharacters(in: .whitespacesAndNewlines), !memory.isEmpty {
            envelope.append(CotAIResource(
                id: "memory:reading-companion",
                uri: "cot://memory/reading-companion",
                kind: .botMemory,
                title: "Reader Memory",
                subtitle: "Long-term preferences",
                content: String(memory.prefix(900)),
                priority: 60
            ))
        }
        
        let relatedLines = relatedItems
            .filter { $0.id != item.id }
            .prefix(3)
            .map { rel in
                let pub = rel.displayPublisherLabel.isEmpty ? rel.resolvedCategory.badgeLabel : rel.displayPublisherLabel
                return "- \(rel.title) (\(pub))"
            }
            .joined(separator: "\n")
        if !relatedLines.isEmpty {
            envelope.append(CotAIResource(
                id: "related:\(item.id)",
                uri: "cot://news/\(item.id)/related",
                kind: .relatedNews,
                title: "Related Stories",
                subtitle: "\(min(3, relatedItems.count)) items",
                content: relatedLines,
                priority: 40
            ))
        }
        
        return envelope
    }
    
    
    /// Serializes resources into a deterministic XML-delimited prompt block respecting `maxChars` by priority.
    static func assemblePromptContext(from envelope: CotAIContextEnvelope, maxChars: Int = 6000) -> String {
        guard maxChars > 120, !envelope.resources.isEmpty else { return "" }
        let ordered = envelope.resources.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.uri < rhs.uri
        }
        
        var sections: [String] = []
        var usedChars = 0
        for resource in ordered {
            let header = "<resource uri=\"\(resource.uri)\" kind=\"\(resource.kind.rawValue)\" title=\"\(resource.title)\">\n"
            let footer = "\n</resource>"
            let overhead = header.count + footer.count + 2
            let remaining = maxChars - usedChars - overhead
            guard remaining >= 40 else { break }
            let clipped = resource.content.count <= remaining
                ? resource.content
                : String(resource.content.prefix(remaining))
            let block = header + clipped + footer
            sections.append(block)
            usedChars += block.count + 2
        }
        return sections.joined(separator: "\n\n")
    }
    
    
    /// Produces interactive `@` context source chips for `BeautifulAgentWebView` in News mode.
    static func buildWebContextSources(
        item: AIHotNewsItem,
        quotedExcerpt: String?,
        activeEditorTitle: String?,
        hasMemory: Bool,
        isChinese: Bool
    ) -> [BeautifulAgentContextSourcePayload] {
        var sources: [BeautifulAgentContextSourcePayload] = []
        let publisher = item.displayPublisherLabel.isEmpty ? item.resolvedCategory.badgeLabel : item.displayPublisherLabel
        sources.append(BeautifulAgentContextSourcePayload(
            key: "article",
            name: isChinese ? "当前文章" : "Current Article",
            desc: publisher,
            glyph: "doc.text",
            insertText: isChinese ? "结合这篇「\(item.title)」的正文，" : "Using this article \"\(item.title)\", "
        ))
        
        if let quote = quotedExcerpt?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty {
            sources.append(BeautifulAgentContextSourcePayload(
                key: "excerpt",
                name: isChinese ? "已引用段落" : "Quoted Excerpt",
                desc: String(quote.prefix(36)),
                glyph: "text.quote",
                insertText: isChinese ? "针对我引用的这段内容，" : "Focusing on my quoted excerpt, "
            ))
        }
        
        if let docTitle = activeEditorTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !docTitle.isEmpty {
            sources.append(BeautifulAgentContextSourcePayload(
                key: "editor",
                name: isChinese ? "当前编辑器文档" : "Active Editor Doc",
                desc: String(docTitle.prefix(36)),
                glyph: "square.and.pencil",
                insertText: isChinese ? "对照我当前正在编辑的文档「\(docTitle)」，" : "Comparing with my open editor document \"\(docTitle)\", "
            ))
        }
        
        if hasMemory {
            sources.append(BeautifulAgentContextSourcePayload(
                key: "memory",
                name: isChinese ? "阅读偏好记忆" : "Reader Memory",
                desc: isChinese ? "历史关注主题" : "Saved focus areas",
                glyph: "tray.full",
                insertText: isChinese ? "结合我平时关注的领域，" : "Given my recurring interests, "
            ))
        }
        
        return sources
    }
    
    
    /// Produces concise, category-aware quick-action suggestions for News Companion (zero emojis, restrained copy).
    static func buildNewsSuggestions(
        item: AIHotNewsItem,
        hasActiveEditorDoc: Bool,
        isChinese: Bool
    ) -> [BeautifulAgentSuggestionPayload] {
        var suggestions: [BeautifulAgentSuggestionPayload] = [
            BeautifulAgentSuggestionPayload(
                id: "tldr-\(item.id)",
                label: isChinese ? "3 条核心事实" : "3 Key Facts",
                prompt: isChinese
                    ? "用 3 条要点提炼这篇文章最核心的事实、关键数字和结论。"
                    : "Distill the 3 core facts, key numbers, and main takeaway of this article.",
                icon: "list.bullet"
            ),
        ]
        
        switch item.resolvedCategory {
            case .finance:
                suggestions.append(BeautifulAgentSuggestionPayload(
                    id: "fin-impact-\(item.id)",
                    label: isChinese ? "市场与产业链影响" : "Market Impact",
                    prompt: isChinese
                        ? "拆解这件事对相关公司基本面、现金流和上下游产业链的实质影响。"
                        : "Analyze the concrete impact on fundamentals, cash flow, and supply chain.",
                    icon: "chart.line.uptrend.xyaxis"
                ))
            case .xSocial:
                suggestions.append(BeautifulAgentSuggestionPayload(
                    id: "x-verify-\(item.id)",
                    label: isChinese ? "观点与反方视角" : "Counter-Argument",
                    prompt: isChinese
                        ? "提炼这条观点的核心前提，并给出 2 个最强的反方质疑或适用边界。"
                        : "Identify the core assumption here and give 2 strong counter-arguments or limits.",
                    icon: "scale.3d"
                ))
            case .ai, .all:
                suggestions.append(BeautifulAgentSuggestionPayload(
                    id: "ai-arch-\(item.id)",
                    label: isChinese ? "技术取舍拆解" : "Architecture Trade-offs",
                    prompt: isChinese
                        ? "从工程落地角度拆解这项方案的核心权衡、性能瓶颈和可复用点。"
                        : "Break down the engineering trade-offs, bottlenecks, and reusable patterns.",
                    icon: "slider.horizontal.3"
                ))
        }
        
        if hasActiveEditorDoc {
            suggestions.append(BeautifulAgentSuggestionPayload(
                id: "cross-editor-\(item.id)",
                label: isChinese ? "对照当前文档" : "Compare w/ Active Doc",
                prompt: isChinese
                    ? "对照我当前编辑器里打开的文档，指出这篇文章里哪些信息能补充或修正我的内容。"
                    : "Compare this article against my currently open editor document and highlight useful additions.",
                icon: "doc.on.doc"
            ))
        } else {
            suggestions.append(BeautifulAgentSuggestionPayload(
                id: "weekly-\(item.id)",
                label: isChinese ? "提炼周报素材" : "Weekly Report Bullet",
                prompt: isChinese
                    ? "把这篇文章浓缩成 2 句可直接放进技术/行业周报的高密度素材。"
                    : "Condense this article into 2 concise bullets ready for a weekly report.",
                icon: "calendar"
            ))
        }
        
        return suggestions
    }
    
    
    /// Formats a clean, high-density weekly report bullet from a news item and optional AI brief or summary.
    static func formatWeeklyReportFragment(item: AIHotNewsItem, aiBrief: String? = nil) -> String {
        let publisher = item.displayPublisherLabel.isEmpty ? item.resolvedCategory.badgeLabel : item.displayPublisherLabel
        let note = (aiBrief?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? aiBrief!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (item.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let clippedNote = String(note.prefix(220))
        if clippedNote.isEmpty {
            return "- [\(publisher)] \(item.title)"
        }
        return "- [\(publisher)] \(item.title)：\(clippedNote)"
    }
    
    
    /// Builds a structured, budget-bounded NEWS digest for Butler (`@资讯` / `@NEWS`), prioritizing
    /// bookmarked stories with AI briefs and recently read articles before general headlines.
    static func buildButlerNewsDigestResource(
        items: [AIHotNewsItem],
        bookmarked: [AIHotNewsItem],
        browsingHistory: [NewsBrowsingHistoryItem],
        aiBriefs: [String: String],
        maxChars: Int = 2400
    ) -> String {
        var envelope = CotAIContextEnvelope()
        
        let savedLines = bookmarked.prefix(4).map { item -> String in
            let brief = aiBriefs[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = (brief?.isEmpty == false) ? " — \(String(brief!.prefix(140)))" : ""
            return "- [\(item.resolvedCategory.label)] \(item.title)\(suffix)"
        }.joined(separator: "\n")
        if !savedLines.isEmpty {
            envelope.append(CotAIResource(
                id: "butler:news:bookmarked",
                uri: "cot://news/bookmarked",
                kind: .newsArticle,
                title: "Bookmarked News",
                subtitle: "\(min(4, bookmarked.count)) saved",
                content: savedLines,
                priority: 100
            ))
        }
        
        let recentLines = browsingHistory.prefix(3).map { entry -> String in
            "- [\(entry.item.resolvedCategory.label)] \(entry.item.title)"
        }.joined(separator: "\n")
        if !recentLines.isEmpty {
            envelope.append(CotAIResource(
                id: "butler:news:recent",
                uri: "cot://news/recently-read",
                kind: .relatedNews,
                title: "Recently Read",
                subtitle: "\(min(3, browsingHistory.count)) items",
                content: recentLines,
                priority: 85
            ))
        }
        
        let topLines = items.prefix(8).map { item -> String in
            let pub = item.displayPublisherLabel.isEmpty ? item.resolvedCategory.label : item.displayPublisherLabel
            return "- [\(pub)] \(item.title)"
        }.joined(separator: "\n")
        if !topLines.isEmpty {
            envelope.append(CotAIResource(
                id: "butler:news:feed",
                uri: "cot://news/top-feed",
                kind: .relatedNews,
                title: "Latest Feed",
                subtitle: "\(min(8, items.count)) headlines",
                content: topLines,
                priority: 60
            ))
        }
        
        return Self.assemblePromptContext(from: envelope, maxChars: maxChars)
    }
    
    
    private nonisolated(unsafe) static let leakedTagRegex = try? NSRegularExpression(
        pattern: #"</?(?:resource|selected_article_excerpt|attached_active_document|attached_selection|attached_watchlist|attached_latest_news|attached_weekly_fragments)\b[^>]*>"#,
        options: [.caseInsensitive]
    )
    
    
    /// Strips any leaked internal prompt XML delimiters from saved AI briefs and exported Markdown study notes.
    static func sanitizeModelOutput(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if text.contains("<"), let regex = Self.leakedTagRegex {
            let ns = text as NSString
            text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
