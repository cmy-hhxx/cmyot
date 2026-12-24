//
//  NewsReaderPanes.swift
//
//  CotEditor
//  https://coteditor.com
//

import AppKit
import SwiftUI

// MARK: - Immersive Editorial Reel Reading Pane

struct NewsImmersiveReelPane: View {
    
    let story: AIHotNewsItem
    let cover: NSImage?
    let blocks: [NewsArticleBlock]
    let isLoadingArticle: Bool
    let index: Int
    let totalCount: Int
    let isBookmarked: Bool
    let transitionEdge: Edge
    let hasCustomBackground: Bool
    let tokens: StudioColorTokens
    let bui: BeautifulUITokens
    let secondaryInk: Color
    let mutedInk: Color
    let onStep: (Int) -> Void
    let onToggleBookmark: () -> Void
    let onRefetch: () -> Void
    let onQuoteToAI: (String) -> Void
    
    @State private var hoveredBlockIndex: Int?
    
    
    var body: some View {
        let progress = CGFloat(self.index + 1) / CGFloat(max(1, self.totalCount))
        let slideOffset: CGFloat = self.transitionEdge == .bottom ? 20 : -20
        
        VStack(spacing: 0) {
            GeometryReader { barGeo in
                Rectangle()
                    .fill(self.tokens.primaryInk.opacity(self.tokens.isDark ? 0.22 : 0.14))
                    .frame(width: max(12, barGeo.size.width * progress), height: 1.5)
                    .animation(.spring(response: 0.28, dampingFraction: 0.90, blendDuration: 0), value: self.index)
            }
            .frame(height: 1.5)
            
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        self.kickerBar
                            .id("reel-top")
                            .padding(.bottom, 8)
                        
                        Text(self.story.title)
                            .font(.system(size: 22, weight: .bold))
                            .tracking(-0.35)
                            .foregroundStyle(self.bui.ink)
                            .lineSpacing(5.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(.bottom, 10)
                        
                        if let summary = self.story.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !summary.isEmpty
                        {
                            Text(summary)
                                .font(.system(size: 14.5, weight: .regular))
                                .foregroundStyle(self.secondaryInk)
                                .lineSpacing(6)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .padding(.bottom, 16)
                        }
                        
                        if let cover = self.cover {
                            Color.clear
                                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: 280)
                                .overlay {
                                    Image(nsImage: cover)
                                        .resizable()
                                        .interpolation(.high)
                                        .antialiased(true)
                                        .scaledToFill()
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(self.bui.line, lineWidth: 0.6)
                                )
                                .padding(.bottom, 20)
                        } else {
                            Rectangle()
                                .fill(self.bui.line)
                                .frame(height: 0.75)
                                .padding(.bottom, 16)
                        }
                        
                        self.articleBodySection
                        
                        self.endOfArticleBar
                            .padding(.top, 22)
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 22)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .id(self.story.id)
                .transition(.asymmetric(
                    insertion: .offset(y: slideOffset).combined(with: .opacity),
                    removal: .opacity
                ))
                .onChange(of: self.story.id) { _, _ in
                    self.hoveredBlockIndex = nil
                    proxy.scrollTo("reel-top", anchor: .top)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(self.bui.surface.opacity(self.hasCustomBackground ? 0.92 : 1.0))
    }
    
    
    private var kickerBar: some View {
        HStack(spacing: 7) {
            Text(self.story.resolvedCategory == .xSocial ? "X" : self.story.resolvedCategory.badgeLabel)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(self.bui.accentInk)
            
            if !self.story.displayPublisherLabel.isEmpty {
                Text("·")
                    .foregroundStyle(self.mutedInk)
                Text(self.story.displayPublisherLabel)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(self.secondaryInk)
                    .lineLimit(1)
            }
            
            if let publishedAt = self.story.publishedAt {
                Text("·")
                    .foregroundStyle(self.mutedInk)
                Text(DashboardNewsCenterView.relativeTimeString(from: publishedAt))
                    .font(.system(size: 12, design: .monospaced).monospacedDigit())
                    .foregroundStyle(self.mutedInk)
            }
            
            Spacer(minLength: 8)
        }
    }
    
    
    @ViewBuilder
    private var articleBodySection: some View {
        if self.isLoadingArticle && self.blocks.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(self.tokens.inset)
                    .frame(maxWidth: .infinity)
                    .frame(height: 13)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(self.tokens.inset)
                    .frame(maxWidth: .infinity)
                    .frame(height: 13)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(self.tokens.inset)
                    .frame(width: 240, height: 13)
            }
            .padding(.vertical, 8)
        } else if self.blocks.isEmpty {
            HStack(spacing: 8) {
                if let url = URL(string: self.story.urlString) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 4) {
                            Text(AppLanguage.text("原文", en: "Original"))
                                .font(.system(size: 12.5, weight: .medium))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(self.bui.ink)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                
                Button(action: self.onRefetch) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(AppLanguage.text("重试", en: "Retry"))
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(self.secondaryInk)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(self.bui.inset.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            .padding(.top, 4)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(self.blocks.prefix(28).enumerated()), id: \.offset) { idx, block in
                    self.editorialBlockView(block, index: idx)
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func editorialBlockView(_ block: NewsArticleBlock, index: Int) -> some View {
        let isHovered = (self.hoveredBlockIndex == index)
        switch block {
            case .heading(let level, let text):
                Text(text)
                    .font(.system(size: level <= 2 ? 18 : 16, weight: .semibold))
                    .foregroundStyle(self.bui.ink)
                    .padding(.top, 8)
                    .textSelection(.enabled)
            case .paragraph(let text):
                ZStack(alignment: .topTrailing) {
                    Text(text)
                        .font(.system(size: 14.5, weight: .regular))
                        .lineSpacing(6)
                        .foregroundStyle(self.bui.ink.opacity(0.90))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3.5)
                        .padding(.horizontal, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isHovered ? self.bui.inset.opacity(0.65) : Color.clear)
                        )
                    
                    if isHovered && text.count >= 12 {
                        Button {
                            self.onQuoteToAI(text)
                        } label: {
                            Text(AppLanguage.text("引用", en: "Quote"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(self.bui.ink)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(self.bui.surface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(self.bui.lineStrong, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                        .padding(.top, 3)
                        .padding(.trailing, 6)
                    }
                }
                .padding(.horizontal, -8)
                .onHover { hovering in
                    self.hoveredBlockIndex = hovering ? index : (self.hoveredBlockIndex == index ? nil : self.hoveredBlockIndex)
                }
            case .quote(let text):
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(self.tokens.primaryInk.opacity(self.tokens.isDark ? 0.28 : 0.20))
                        .frame(width: 2.5)
                    Text(text)
                        .font(.system(size: 14.5))
                        .lineSpacing(7)
                        .foregroundStyle(self.secondaryInk)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 4)
            case .code(let text):
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(text)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(self.bui.ink)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            case .list(let items):
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(self.mutedInk.opacity(0.75))
                                .frame(width: 4, height: 4)
                                .padding(.top, 9)
                            Text(text)
                                .font(.system(size: 15))
                                .lineSpacing(7.5)
                                .foregroundStyle(self.bui.ink.opacity(0.90))
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.leading, 2)
        }
    }
    
    
    private var endOfArticleBar: some View {
        VStack(spacing: 12) {
            Rectangle()
                .fill(self.bui.line)
                .frame(height: 0.75)
            
            HStack(spacing: 8) {
                if let url = URL(string: self.story.urlString) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 4) {
                            Text(self.story.displayPublisherLabel.isEmpty ? AppLanguage.text("原文", en: "Original") : self.story.displayPublisherLabel)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .symbolRenderingMode(.hierarchical)
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(self.secondaryInk)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                
                Button(action: self.onToggleBookmark) {
                    HStack(spacing: 4) {
                        Image(systemName: self.isBookmarked ? "bookmark.fill" : "bookmark")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(self.isBookmarked ? AppLanguage.text("已收藏", en: "Saved") : AppLanguage.text("收藏", en: "Save"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(self.isBookmarked ? self.tokens.accentText : self.secondaryInk)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(self.bui.line, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                
                Spacer(minLength: 8)
                
                if self.index > 0 {
                    Button {
                        self.onStep(-1)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text(AppLanguage.text("上一篇", en: "Prev"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(self.secondaryInk)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(self.bui.line, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                
                Button {
                    self.onStep(1)
                } label: {
                    HStack(spacing: 4) {
                        Text(self.index + 1 >= self.totalCount
                             ? AppLanguage.text("换一批", en: "Refresh")
                             : AppLanguage.text("下一篇", en: "Next"))
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: self.index + 1 >= self.totalCount ? "arrow.clockwise" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(self.bui.ink)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(self.bui.lineStrong, lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
    }
}


// MARK: - Isolated Native Editorial Reader Pane

struct NewsEditorialArticlePane: View, Equatable {
    
    let item: AIHotNewsItem
    let cover: NSImage?
    let blocks: [NewsArticleBlock]
    let isLoadingArticle: Bool
    let hasAttemptedFetch: Bool
    let previousItem: AIHotNewsItem?
    let nextItem: AIHotNewsItem?
    let relatedItems: [AIHotNewsItem]
    let bodyFontSize: CGFloat
    let tokens: StudioColorTokens
    let bui: BeautifulUITokens
    let secondaryInk: Color
    let mutedInk: Color
    let onSelectItem: (String) -> Void
    let onQuoteToAI: (String) -> Void
    let onRefetchArticle: () -> Void
    
    @State private var hoveredBlockIndex: Int? = nil
    @State private var hoveredRelatedID: String? = nil
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item.id == rhs.item.id
            && lhs.cover === rhs.cover
            && lhs.blocks == rhs.blocks
            && lhs.isLoadingArticle == rhs.isLoadingArticle
            && lhs.hasAttemptedFetch == rhs.hasAttemptedFetch
            && lhs.previousItem?.id == rhs.previousItem?.id
            && lhs.nextItem?.id == rhs.nextItem?.id
            && lhs.relatedItems.map(\.id) == rhs.relatedItems.map(\.id)
            && lhs.tokens.isDark == rhs.tokens.isDark
    }
    
    
    /// Separates trailing `"来源：..."` / `"Source: ..."` attribution lines from body blocks so they render
    /// inside a dedicated clickable source footer card instead of plain body prose.
    private var parsedContent: (bodyBlocks: [NewsArticleBlock], sourceAttribution: String?, totalChars: Int) {
        var cleaned: [NewsArticleBlock] = []
        var sourceLine: String?
        var charCount = 0
        
        for (idx, block) in self.blocks.enumerated() {
            if case .paragraph(let raw) = block {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = trimmed.lowercased()
                let isSourceMeta = (idx == self.blocks.count - 1 || idx >= self.blocks.count - 2)
                    && (trimmed.hasPrefix("来源：") || trimmed.hasPrefix("来源:") || lower.hasPrefix("source:") || lower.hasPrefix("via:"))
                if isSourceMeta {
                    sourceLine = trimmed
                        .replacingOccurrences(of: #"^(来源[：:]\s*|source:\s*|via:\s*)"#, with: "", options: [.regularExpression, .caseInsensitive])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continue
                }
                charCount += trimmed.count
            } else {
                switch block {
                    case .heading(_, let t), .quote(let t), .code(let t):
                        charCount += t.count
                    case .list(let list):
                        charCount += list.reduce(0) { $0 + $1.count }
                    case .paragraph:
                        break
                }
            }
            cleaned.append(block)
        }
        return (cleaned, sourceLine, charCount)
    }
    
    
    var body: some View {
        let publisher = self.item.displayPublisherLabel
        let summaryText = self.item.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsed = self.parsedContent
        let effectiveSourceText = self.resolveEffectiveSourceText(
            publisher: publisher,
            sourceAttribution: parsed.sourceAttribution
        )
        let isShortBrief = !self.isLoadingArticle && self.cover == nil && parsed.totalChars < 420 && summaryText.count < 420
        
        return ScrollViewReader { readerProxy in
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        self.articleHeaderSection(
                            publisher: publisher,
                            summaryText: summaryText,
                            hasBodyBlocks: !parsed.bodyBlocks.isEmpty,
                            totalChars: parsed.totalChars
                        )
                        
                        if let cover = self.cover {
                            self.articleHeroCover(cover)
                        }
                        
                        self.articleBodyContent(bodyBlocks: parsed.bodyBlocks, summaryText: summaryText)
                        
                        if !self.isLoadingArticle && self.hasAttemptedFetch && parsed.totalChars < 120 {
                            self.incompleteExtractionNoticeCard
                                .padding(.top, 18)
                        }
                        
                        let displaySource = effectiveSourceText ?? self.item.url?.host() ?? ""
                        if !displaySource.isEmpty || self.item.url != nil {
                            self.sourceAttributionCard(
                                sourceText: displaySource.isEmpty ? AppLanguage.text("外部原文链接", en: "External Source") : displaySource,
                                url: self.item.url
                            )
                            .padding(.top, 24)
                        }
                        
                        if isShortBrief, !self.relatedItems.isEmpty {
                            self.relatedReadingSection(items: self.relatedItems) { targetID in
                                self.onSelectItem(targetID)
                                readerProxy.scrollTo("article-top", anchor: .top)
                            }
                            .padding(.top, 28)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 22)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                
                self.pinnedNavigationFooter(readerProxy: readerProxy)
            }
            .background(self.bui.surface)
            .onChange(of: self.item.id) { _, _ in
                self.hoveredBlockIndex = nil
                readerProxy.scrollTo("article-top", anchor: .top)
            }
        }
    }
    
    
    private func resolveEffectiveSourceText(publisher: String, sourceAttribution: String?) -> String? {
        if let attr = sourceAttribution, !attr.isEmpty {
            return attr
        }
        let rawHost = self.item.url?.host()
        let host = rawHost.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        if !publisher.isEmpty, let host, !publisher.localizedCaseInsensitiveContains(host) {
            return "\(publisher) · \(host)"
        }
        if !publisher.isEmpty { return publisher }
        return host
    }
    
    
    @ViewBuilder
    private func articleHeaderSection(
        publisher: String,
        summaryText: String,
        hasBodyBlocks: Bool,
        totalChars: Int
    ) -> some View {
        HStack(alignment: .center, spacing: 7) {
            Text(self.item.resolvedCategory == .xSocial ? "X" : self.item.resolvedCategory.label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(self.bui.accentInk)
            
            if !publisher.isEmpty {
                Text("·")
                    .font(.system(size: 12))
                    .foregroundStyle(self.bui.ink3)
                Text(publisher)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(self.bui.ink2)
                    .lineLimit(1)
            }
            
            if let date = self.item.publishedAt {
                Text("·")
                    .font(.system(size: 12))
                    .foregroundStyle(self.bui.ink3)
                Text(DashboardNewsCenterView.relativeTimeString(from: date))
                    .font(.system(size: 12, design: .monospaced).monospacedDigit())
                    .foregroundStyle(self.bui.ink3)
            }
            
            if totalChars >= 120 {
                let estMinutes = max(1, Int(ceil(Double(totalChars) / 420.0)))
                Text("·")
                    .font(.system(size: 12))
                    .foregroundStyle(self.bui.ink3)
                Text(AppLanguage.text("约 \(estMinutes) 分钟", en: "\(estMinutes) min read"))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(self.bui.ink3)
            }
            
            Spacer(minLength: 0)
        }
        .id("article-top")
        .padding(.bottom, 10)
        
        Text(self.item.title)
            .font(.system(size: 24, weight: .bold))
            .tracking(-0.4)
            .foregroundStyle(self.bui.ink)
            .lineSpacing(6)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, summaryText.isEmpty || !hasBodyBlocks ? 16 : 10)
        
        if !summaryText.isEmpty && hasBodyBlocks {
            Text(summaryText)
                .font(.system(size: 14.5, weight: .regular))
                .foregroundStyle(self.bui.ink2)
                .lineSpacing(6)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 18)
        }
        
        Rectangle()
            .fill(self.bui.line)
            .frame(height: 0.75)
            .padding(.bottom, 20)
    }
    
    
    private func articleHeroCover(_ cover: NSImage) -> some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 288)
            .overlay {
                Image(nsImage: cover)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFill()
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(self.bui.line, lineWidth: 0.6)
            )
            .padding(.bottom, 22)
    }
    
    
    @ViewBuilder
    private func articleBodyContent(bodyBlocks: [NewsArticleBlock], summaryText: String) -> some View {
        if !bodyBlocks.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(bodyBlocks.enumerated()), id: \.offset) { idx, block in
                    self.articleBlockView(block, index: idx)
                }
            }
        } else if !summaryText.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(summaryText)
                    .font(.system(size: self.bodyFontSize, weight: .regular))
                    .foregroundStyle(self.bui.ink.opacity(0.92))
                    .lineSpacing(9)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
                if self.isLoadingArticle {
                    self.loadingPlaceholder
                }
            }
        } else if self.isLoadingArticle {
            self.loadingPlaceholder
        }
    }
    
    
    @ViewBuilder
    private func pinnedNavigationFooter(readerProxy: ScrollViewProxy) -> some View {
        if self.previousItem != nil || self.nextItem != nil {
            Rectangle()
                .fill(self.bui.line)
                .frame(height: 1)
            
            HStack(spacing: 0) {
                if let prev = self.previousItem {
                    self.footerNavButton(prev, isNext: false) {
                        self.onSelectItem(prev.id)
                        readerProxy.scrollTo("article-top", anchor: .top)
                    }
                } else {
                    Color.clear
                        .frame(maxWidth: .infinity)
                }
                
                Rectangle()
                    .fill(self.bui.line)
                    .frame(width: 1, height: 22)
                
                if let next = self.nextItem {
                    self.footerNavButton(next, isNext: true) {
                        self.onSelectItem(next.id)
                        readerProxy.scrollTo("article-top", anchor: .top)
                    }
                } else {
                    Color.clear
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 50)
            .background(self.bui.page)
        }
    }
    
    
    @ViewBuilder
    private var incompleteExtractionNoticeCard: some View {
        HStack(spacing: 12) {
            Text(AppLanguage.text("正文节选", en: "Excerpt"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(self.bui.ink3)
            Spacer()
            Button {
                self.onRefetchArticle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(AppLanguage.text("重试", en: "Retry"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(self.bui.ink2)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(self.bui.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(self.bui.lineStrong, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    
    
    @ViewBuilder
    private func sourceAttributionCard(sourceText: String, url: URL?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AppLanguage.text("内容来源", en: "Source"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(self.bui.ink3)
                Text(sourceText)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(self.bui.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            if let url {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    HStack(spacing: 5) {
                        Text(AppLanguage.text("阅读原文", en: "Read Original"))
                            .font(.system(size: 13, weight: .medium))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(self.bui.accentInk)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(self.bui.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(self.bui.lineStrong, lineWidth: 0.8)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(self.bui.line, lineWidth: 0.8)
        )
    }
    
    
    private func relatedReadingSection(items: [AIHotNewsItem], onPick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AppLanguage.text("延伸阅读", en: "More in Feed"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(self.bui.ink2)
            
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, related in
                    if idx > 0 {
                        Rectangle()
                            .fill(self.bui.line)
                            .frame(height: 0.75)
                            .padding(.horizontal, 12)
                    }
                    let isHovered = (self.hoveredRelatedID == related.id)
                    Button {
                        onPick(related.id)
                    } label: {
                        HStack(spacing: 10) {
                            Text(related.title)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(isHovered ? self.bui.ink : self.bui.ink.opacity(0.86))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            
                            if let date = related.publishedAt {
                                Text(DashboardNewsCenterView.relativeTimeString(from: date))
                                    .font(.system(size: 12.5, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(self.bui.ink3)
                            }
                            
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(self.bui.ink3)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isHovered ? self.bui.inset : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .onHover { hovering in
                        self.hoveredRelatedID = hovering ? related.id : (self.hoveredRelatedID == related.id ? nil : self.hoveredRelatedID)
                    }
                }
            }
            .padding(4)
            .background(self.bui.page, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(self.bui.line, lineWidth: 0.8)
            )
        }
    }
    
    
    @ViewBuilder
    private func articleBlockView(_ block: NewsArticleBlock, index: Int) -> some View {
        let isHovered = (self.hoveredBlockIndex == index)
        switch block {
            case .heading(let level, let text):
                Text(text)
                    .font(.system(size: self.bodyFontSize + (level <= 2 ? 2.5 : 1.0), weight: .semibold))
                    .foregroundStyle(self.bui.ink)
                    .padding(.top, 6)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
            case .paragraph(let text):
                ZStack(alignment: .topTrailing) {
                    Text(text)
                        .font(.system(size: self.bodyFontSize, weight: .regular))
                        .foregroundStyle(self.bui.ink.opacity(0.90))
                        .lineSpacing(8.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isHovered ? self.bui.inset.opacity(0.65) : Color.clear)
                                .padding(.horizontal, -8)
                        )
                    
                    if isHovered && text.count >= 12 {
                        self.quoteToAIButton(text: text)
                            .padding(.top, 5)
                            .padding(.trailing, 8)
                    }
                }
                .padding(.horizontal, -10)
                .onHover { hovering in
                    self.hoveredBlockIndex = hovering ? index : (self.hoveredBlockIndex == index ? nil : self.hoveredBlockIndex)
                }
                
            case .quote(let text):
                ZStack(alignment: .topTrailing) {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(self.bui.accent)
                            .frame(width: 3)
                        
                        Text(text)
                            .font(.system(size: 14.5, weight: .regular))
                            .foregroundStyle(self.bui.ink2)
                            .lineSpacing(7)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    
                    if isHovered && text.count >= 12 {
                        self.quoteToAIButton(text: text)
                            .padding(.top, 8)
                            .padding(.trailing, 8)
                    }
                }
                .onHover { hovering in
                    self.hoveredBlockIndex = hovering ? index : (self.hoveredBlockIndex == index ? nil : self.hoveredBlockIndex)
                }
                
            case .code(let code):
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: 13, weight: .regular, design: .monospaced))
                        .foregroundStyle(self.bui.ink)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(self.bui.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(self.bui.line, lineWidth: 0.8)
                )
                
            case .list(let items):
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(self.bui.ink3)
                                .frame(width: 4.5, height: 4.5)
                                .padding(.top, 9)
                            
                            Text(line)
                                .font(.system(size: self.bodyFontSize, weight: .regular))
                                .foregroundStyle(self.bui.ink.opacity(0.90))
                                .lineSpacing(8)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.leading, 4)
        }
    }
    
    
    private func quoteToAIButton(text: String) -> some View {
        Button {
            self.onQuoteToAI(text)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "text.quote")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 11, weight: .semibold))
                Text(AppLanguage.text("引用提问", en: "Quote"))
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(self.bui.accentInk)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(self.bui.lineStrong, lineWidth: 0.7))
            .shadow(color: Color.black.opacity(0.05), radius: 3, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .transition(.opacity)
    }
    
    
    private var loadingPlaceholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(self.tokens.inset)
                .frame(maxWidth: .infinity)
                .frame(height: 13)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(self.tokens.inset)
                .frame(maxWidth: .infinity)
                .frame(height: 13)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(self.tokens.inset)
                .frame(width: 240, height: 13)
        }
        .padding(.vertical, 6)
    }
    
    
    private func footerNavButton(_ item: AIHotNewsItem, isNext: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !isNext {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(self.bui.ink3)
                }
                
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(self.bui.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: isNext ? .trailing : .leading)
                
                if isNext {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(self.bui.ink3)
                }
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}


