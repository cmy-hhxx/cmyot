//
//  DashboardNewsCenterView.swift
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

/// Editorial magazine visual NEWS workspace with Douyin/Xiaohongshu-style fresh-batch refresh,
/// full-text search, persistent browsing history, reliable article extraction, and fast-summarizing NEWS AI companion.
struct DashboardNewsCenterView: View {
    
    @Bindable var newsService: AIHotNewsService
    let tokens: StudioColorTokens
    var surfaceColor: Color? = nil
    let initialSelectedID: String?
    var isEmbeddedInPane: Bool = false
    var initialCategory: NewsFeedCategory? = nil
    var initialSearchQuery: String? = nil
    var hasCustomBackground: Bool = false
    let onClose: () -> Void
    var onOpenExcerptDocument: ((String, String) -> Void)?
    
    @State private var selectedCategory: NewsFeedCategory
    @State private var searchText: String
    @State private var selectedItemID: String?
    @State private var isShortFeedMode: Bool
    @State private var shortFeedIndex: Int = 0
    @State private var isSideAICollapsed: Bool = false
    @State private var shortFeedTransitionEdge: Edge = .bottom
    @State private var isHistoryPopoverPresented: Bool = false
    @State private var feedScrollResetToken: UInt64 = 0
    @State private var visibleGridBatchLimit: Int = 36
    @FocusState private var isSearchFieldFocused: Bool
    @State private var availableModels: [NewsChatModelOption] = []
    @State private var cachedModelOptions: [AgentModelOption] = []
    @State private var selectedModel: NewsChatModelOption?
    @State private var isModelPopoverOpen: Bool = false
    @State private var copiedMessageID: String?
    @State private var addedWeeklyItemID: String?
    @State private var chatWidthFraction: CGFloat = 0.38
    @State private var dragStartChatFraction: CGFloat?
    @State private var isSplitDividerHovering: Bool = false
    @State private var lastAutoScrollAt: Date = .distantPast
    @State private var newsChatWebController = BeautifulAgentWebController()
    @State private var newsChatStreamListenerID: UUID? = nil
    @State private var newsQuotedExcerpt: String? = nil
    @State private var piKernel = PiKernelManager.shared
    
    init(
        newsService: AIHotNewsService,
        tokens: StudioColorTokens,
        surfaceColor: Color? = nil,
        initialSelectedID: String?,
        isEmbeddedInPane: Bool = false,
        initialCategory: NewsFeedCategory? = nil,
        initialSearchQuery: String? = nil,
        hasCustomBackground: Bool = false,
        onClose: @escaping () -> Void,
        onOpenExcerptDocument: ((String, String) -> Void)? = nil
    ) {
        self.newsService = newsService
        self.tokens = tokens
        self.surfaceColor = surfaceColor
        self.initialSelectedID = initialSelectedID
        self.isEmbeddedInPane = isEmbeddedInPane
        self.initialCategory = initialCategory
        self.initialSearchQuery = initialSearchQuery
        self.hasCustomBackground = hasCustomBackground
        self.onClose = onClose
        self.onOpenExcerptDocument = onOpenExcerptDocument
        self._selectedCategory = State(initialValue: initialCategory ?? (isEmbeddedInPane ? .all : newsService.selectedCategory))
        self._searchText = State(initialValue: initialSearchQuery ?? "")
        self._selectedItemID = State(initialValue: initialSelectedID)
        self._isShortFeedMode = State(initialValue: isEmbeddedInPane && initialSelectedID == nil)
        self._isSideAICollapsed = State(initialValue: isEmbeddedInPane)
    }
    
    private let bodyFontSize: CGFloat = 15.5
    
    private var canvasBackground: Color {
        self.surfaceColor ?? self.tokens.canvasTop
    }
    
    private var secondaryInk: Color {
        self.tokens.primaryInk.opacity(self.tokens.isDark ? 0.68 : 0.62)
    }
    
    private var mutedInk: Color {
        self.tokens.primaryInk.opacity(self.tokens.isDark ? 0.48 : 0.46)
    }
    
    private var displayedItems: [AIHotNewsItem] {
        // In vertical scroll reading mode, always stream the unified feed cleanly without category filter friction.
        let effectiveCategory: NewsFeedCategory = self.isShortFeedMode
            ? (self.initialCategory ?? .all)
            : self.selectedCategory
        return self.newsService.searchItems(in: effectiveCategory, query: self.searchText)
    }
    
    private var crossCategorySearchMatchCount: Int {
        guard !self.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              self.selectedCategory != .all
        else { return 0 }
        return self.newsService.countSearchMatches(in: .all, query: self.searchText)
    }
    
    private var selectedItem: AIHotNewsItem? {
        guard let id = self.selectedItemID else { return nil }
        return self.displayedItems.first(where: { $0.id == id })
            ?? self.newsService.findItem(byID: id)
    }
    
    private var activeShortFeedItem: AIHotNewsItem? {
        let items = self.displayedItems
        guard !items.isEmpty else { return nil }
        let idx = min(max(0, self.shortFeedIndex), items.count - 1)
        return items[idx]
    }
    
    private var activeCompanionItemID: String? {
        self.selectedItem?.id ?? (self.isShortFeedMode ? self.activeShortFeedItem?.id : nil)
    }
    
    private var adjacentItems: (previous: AIHotNewsItem?, next: AIHotNewsItem?) {
        let list = self.displayedItems
        guard let curID = self.selectedItem?.id,
              let idx = list.firstIndex(where: { $0.id == curID })
        else { return (nil, nil) }
        let prev = idx > 0 ? list[idx - 1] : nil
        let next = (idx + 1) < list.count ? list[idx + 1] : nil
        return (prev, next)
    }
    
    
    var body: some View {
        VStack(spacing: 0) {
            self.topBar
            
            Rectangle()
                .fill(self.tokens.hairline)
                .frame(height: 1)
            
            if let item = self.selectedItem {
                self.detailAndChatStage(for: item)
                    .transition(.opacity)
            } else if self.isShortFeedMode {
                self.shortVideoFeedWithCompanionStage
                    .transition(.opacity)
            } else {
                self.editorialFeedStage
                    .transition(.opacity)
            }
        }
        .background(alignment: .topLeading) {
            ZStack {
                Button("") {
                    if self.selectedItemID == nil {
                        self.isSearchFieldFocused = true
                    }
                }
                .keyboardShortcut("f", modifiers: .command)
                
                Button("") {
                    if self.selectedItemID != nil || self.isShortFeedMode {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.90, blendDuration: 0)) {
                            self.isSideAICollapsed.toggle()
                        }
                    }
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
            .opacity(0.001)
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(self.hasCustomBackground ? Color.clear : self.canvasBackground)
        .onAppear {
            self.reloadAvailableModels()
            self.syncSelectionSideEffects()
            self.syncShortFeedStorySideEffects()
            if self.newsChatStreamListenerID == nil {
                let webCtrl = self.newsChatWebController
                self.newsChatStreamListenerID = self.newsService.addChatStreamPatchListener { itemID, patch in
                    if (self.selectedItemID ?? self.activeCompanionItemID) == itemID {
                        webCtrl.pushStreamPatch(patch)
                    }
                }
            }
            Task {
                await self.newsService.refreshIfNeeded()
                self.syncShortFeedStorySideEffects()
            }
        }
        .onDisappear {
            if let id = self.newsChatStreamListenerID {
                self.newsService.removeChatStreamPatchListener(id)
                self.newsChatStreamListenerID = nil
            }
        }
        .onChange(of: self.selectedCategory) { _, _ in
            self.shortFeedIndex = 0
            self.visibleGridBatchLimit = 36
            self.feedScrollResetToken &+= 1
            self.syncShortFeedStorySideEffects()
        }
        .onChange(of: self.shortFeedIndex) { _, _ in
            self.newsQuotedExcerpt = nil
            self.syncShortFeedStorySideEffects()
        }
        .onChange(of: self.searchText) { _, _ in
            self.shortFeedIndex = 0
        }
        .onKeyPress(.upArrow) {
            guard self.selectedItemID == nil, self.isShortFeedMode, !self.isSearchFieldFocused else { return .ignored }
            self.stepShortFeed(delta: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard self.selectedItemID == nil, self.isShortFeedMode, !self.isSearchFieldFocused else { return .ignored }
            self.stepShortFeed(delta: 1)
            return .handled
        }
        .onChange(of: self.selectedItemID) { _, _ in
            self.isModelPopoverOpen = false
            self.isHistoryPopoverPresented = false
            self.newsQuotedExcerpt = nil
            self.reloadAvailableModels()
            self.syncSelectionSideEffects()
        }
        .onKeyPress(.escape) {
            if self.isHistoryPopoverPresented {
                self.isHistoryPopoverPresented = false
                return .handled
            }
            if self.isModelPopoverOpen {
                withAnimation(DashMotion.quick) {
                    self.isModelPopoverOpen = false
                }
                return .handled
            }
            if self.selectedItemID != nil {
                withAnimation(DashMotion.travel) {
                    self.selectedItemID = nil
                }
                return .handled
            }
            if !self.searchText.isEmpty {
                self.searchText = ""
                return .handled
            }
            self.onClose()
            return .handled
        }
    }
    
    
    // MARK: - Top Bar
    
    @ViewBuilder
    private var topBar: some View {
        if self.selectedItemID != nil {
            self.detailTopBar
        } else if self.isShortFeedMode {
            self.shortFeedTopBar
        } else {
            self.gridTopBar
        }
    }
    
    
    private func toolbarChromeLabel(
        icon: String? = nil,
        title: String,
        isActive: Bool = false
    ) -> some View {
        HStack(spacing: 4.5) {
            if let icon {
                Image(systemName: icon)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 10.5, weight: .semibold))
            }
            Text(title)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
        }
        .foregroundStyle(isActive ? self.tokens.accentText : self.secondaryInk)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isActive ? self.tokens.accent.opacity(self.tokens.isDark ? 0.18 : 0.10) : self.tokens.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    isActive ? self.tokens.accent.opacity(0.28) : self.tokens.hairline.opacity(0.65),
                    lineWidth: 0.5
                )
        )
    }
    
    
    /// Ultra-clean top bar for vertical scrolling News mode.
    private var shortFeedTopBar: some View {
        let items = self.displayedItems
        let currentIdx = items.isEmpty ? 0 : min(max(0, self.shortFeedIndex), items.count - 1) + 1
        
        return HStack(spacing: 8) {
            if !self.isEmbeddedInPane {
                Button(action: self.onClose) {
                    self.toolbarChromeLabel(icon: "chevron.left", title: AppLanguage.text("返回", en: "Back"))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            
            Text("NEWS")
                .font(.system(size: 12.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(self.tokens.primaryInk)
            
            if !items.isEmpty {
                Text("\(currentIdx) / \(items.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(self.mutedInk)
            }
            
            Spacer(minLength: 8)
            
            Button {
                self.isSideAICollapsed.toggle()
            } label: {
                self.toolbarChromeLabel(
                    icon: "sidebar.right",
                    title: self.isSideAICollapsed ? AppLanguage.text("伴读", en: "Companion") : AppLanguage.text("收起", en: "Hide"),
                    isActive: !self.isSideAICollapsed
                )
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            Button {
                self.isShortFeedMode = false
            } label: {
                self.toolbarChromeLabel(icon: "square.grid.2x2", title: AppLanguage.text("网格", en: "Grid"))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            Button {
                self.triggerFeedRefresh()
            } label: {
                self.toolbarChromeLabel(
                    icon: "arrow.clockwise",
                    title: self.newsService.isLoading ? AppLanguage.text("刷新中", en: "Loading") : AppLanguage.text("换一批", en: "Refresh")
                )
            }
            .buttonStyle(.plain)
            .disabled(self.newsService.isLoading)
            .pointerStyle(.link)
            
            if self.isEmbeddedInPane {
                Button(action: self.onClose) {
                    self.toolbarChromeLabel(icon: "doc.text", title: AppLanguage.text("文档", en: "Doc"))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(self.hasCustomBackground ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(self.canvasBackground.opacity(0.96)))
    }
    
    
    private var gridTopBar: some View {
        HStack(spacing: 8) {
            if !self.isEmbeddedInPane {
                Button(action: self.onClose) {
                    self.toolbarChromeLabel(icon: "chevron.left", title: AppLanguage.text("返回", en: "Back"))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            
            HStack(spacing: 2) {
                ForEach(NewsFeedCategory.allCases) { category in
                    let isActive = (self.selectedCategory == category)
                    Button {
                        self.selectedCategory = category
                        self.newsService.selectedCategory = category
                        self.newsService.prefetchCovers(for: category, limit: 16)
                        if self.newsService.feedItems(for: category).isEmpty {
                            Task {
                                await self.newsService.refreshFeed(for: category, visibleCount: 12, forceNetwork: true)
                            }
                        }
                    } label: {
                        Text(category == .xSocial ? "X" : category.label)
                            .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                            .foregroundStyle(isActive ? self.tokens.primaryInk : self.secondaryInk)
                            .padding(.horizontal, 10)
                            .frame(height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(isActive ? self.tokens.card : Color.clear)
                            )
                            .shadow(color: isActive ? Color.black.opacity(self.tokens.isDark ? 0.22 : 0.06) : .clear, radius: 1.5, x: 0, y: 0.5)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
            }
            .padding(2)
            .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(self.tokens.hairline.opacity(0.6), lineWidth: 0.5)
            )
            
            Spacer(minLength: 8)
            
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(self.mutedInk)
                TextField(AppLanguage.text("搜索", en: "Search"), text: self.$searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(self.tokens.primaryInk)
                    .focused(self.$isSearchFieldFocused)
                    .frame(minWidth: 110, maxWidth: 180)
                if !self.searchText.isEmpty {
                    Button {
                        self.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 11.5))
                            .foregroundStyle(self.mutedInk)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(self.tokens.hairline.opacity(0.65), lineWidth: 0.5)
            )
            
            Button {
                self.isHistoryPopoverPresented.toggle()
            } label: {
                self.toolbarChromeLabel(
                    icon: "clock.arrow.circlepath",
                    title: AppLanguage.text("历史", en: "History"),
                    isActive: self.isHistoryPopoverPresented
                )
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .popover(isPresented: self.$isHistoryPopoverPresented, arrowEdge: .bottom) {
                self.browsingHistoryPopover
            }
            
            Button {
                self.isShortFeedMode = true
                self.syncShortFeedStorySideEffects()
            } label: {
                self.toolbarChromeLabel(icon: "rectangle.stack", title: AppLanguage.text("精读", en: "Read"))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            Button {
                self.triggerFeedRefresh()
            } label: {
                self.toolbarChromeLabel(
                    icon: "arrow.clockwise",
                    title: self.newsService.isLoading ? AppLanguage.text("刷新中", en: "Loading") : AppLanguage.text("换一批", en: "Refresh")
                )
            }
            .buttonStyle(.plain)
            .disabled(self.newsService.isLoading)
            .pointerStyle(.link)
            
            if self.isEmbeddedInPane {
                Button(action: self.onClose) {
                    self.toolbarChromeLabel(icon: "doc.text", title: AppLanguage.text("文档", en: "Doc"))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(self.hasCustomBackground ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(self.canvasBackground.opacity(0.96)))
    }
    
    
    private var detailTopBar: some View {
        let neighbors = self.adjacentItems
        return HStack(spacing: 8) {
            Button {
                self.selectedItemID = nil
            } label: {
                self.toolbarChromeLabel(icon: "chevron.left", title: AppLanguage.text("全部", en: "All"))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            if let item = self.selectedItem {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            
            Spacer(minLength: 8)
            
            HStack(spacing: 1) {
                Button {
                    if let prev = neighbors.previous { self.selectedItemID = prev.id }
                } label: {
                    Image(systemName: "chevron.left")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(neighbors.previous != nil ? self.secondaryInk : self.mutedInk.opacity(0.32))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .disabled(neighbors.previous == nil)
                .pointerStyle(neighbors.previous != nil ? .link : .default)
                
                Rectangle()
                    .fill(self.tokens.hairline.opacity(0.7))
                    .frame(width: 0.5, height: 14)
                
                Button {
                    if let next = neighbors.next { self.selectedItemID = next.id }
                } label: {
                    Image(systemName: "chevron.right")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(neighbors.next != nil ? self.secondaryInk : self.mutedInk.opacity(0.32))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .disabled(neighbors.next == nil)
                .pointerStyle(neighbors.next != nil ? .link : .default)
            }
            .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(self.tokens.hairline.opacity(0.65), lineWidth: 0.5)
            )
            
            if let item = self.selectedItem {
                let saved = self.newsService.isBookmarked(item)
                Button {
                    self.newsService.toggleBookmark(item)
                } label: {
                    self.toolbarChromeLabel(
                        icon: saved ? "bookmark.fill" : "bookmark",
                        title: saved ? AppLanguage.text("已收藏", en: "Saved") : AppLanguage.text("收藏", en: "Save"),
                        isActive: saved
                    )
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                
                let isAddedWeekly = (self.addedWeeklyItemID == item.id)
                Button {
                    self.newsService.appendToWeeklyReport(item)
                    self.addedWeeklyItemID = item.id
                } label: {
                    self.toolbarChromeLabel(
                        icon: isAddedWeekly ? "checkmark" : "calendar.badge.plus",
                        title: isAddedWeekly ? AppLanguage.text("已入周报", en: "Added") : AppLanguage.text("入周报", en: "Weekly"),
                        isActive: isAddedWeekly
                    )
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                
                Button {
                    self.openArticleAsStudyNote(item)
                } label: {
                    self.toolbarChromeLabel(icon: "square.and.pencil", title: AppLanguage.text("存为笔记", en: "Note"))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                
                if let url = item.url {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        self.toolbarChromeLabel(icon: "arrow.up.right", title: AppLanguage.text("原文", en: "Original"))
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.90, blendDuration: 0)) {
                        self.isSideAICollapsed.toggle()
                    }
                } label: {
                    self.toolbarChromeLabel(
                        icon: "sidebar.right",
                        title: AppLanguage.text("伴读", en: "Companion"),
                        isActive: !self.isSideAICollapsed
                    )
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(self.hasCustomBackground ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(self.canvasBackground.opacity(0.96)))
    }
    
    
    // MARK: - Browsing History Popover
    
    private var browsingHistoryPopover: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(self.tokens.accent)
                    Text(AppLanguage.text("浏览历史", en: "Browsing History"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk)
                }
                Spacer()
                if !self.newsService.browsingHistory.isEmpty {
                    Button {
                        self.newsService.clearBrowsingHistory()
                    } label: {
                        Text(AppLanguage.text("清空", en: "Clear"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(self.mutedInk)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            
            Rectangle()
                .fill(self.tokens.hairline)
                .frame(height: 0.75)
            
            if self.newsService.browsingHistory.isEmpty {
                VStack(spacing: 6) {
                    Text(AppLanguage.text("暂无浏览记录", en: "No browsing history"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(self.mutedInk)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(self.newsService.browsingHistory.enumerated()), id: \.element.id) { idx, entry in
                            if idx > 0 {
                                Rectangle()
                                    .fill(self.tokens.hairline.opacity(0.65))
                                    .frame(height: 0.65)
                                    .padding(.horizontal, 14)
                            }
                            HStack(alignment: .top, spacing: 8) {
                                Button {
                                    self.isHistoryPopoverPresented = false
                                    withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.18)) {
                                        self.selectedItemID = entry.item.id
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.item.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(self.tokens.primaryInk)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        
                                        HStack(spacing: 5) {
                                            Text(entry.item.resolvedCategory == .xSocial ? "X" : entry.item.resolvedCategory.badgeLabel)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(self.tokens.accentText)
                                            
                                            let pub = entry.item.displayPublisherLabel
                                            if !pub.isEmpty {
                                                Text("·")
                                                    .foregroundStyle(self.mutedInk)
                                                Text(pub)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(self.secondaryInk)
                                                    .lineLimit(1)
                                            }
                                            
                                            Spacer(minLength: 4)
                                            
                                            Text(Self.relativeTimeString(from: entry.visitedAt))
                                                .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
                                                .foregroundStyle(self.mutedInk)
                                            
                                            if entry.visitCount > 1 {
                                                Text("· \(entry.visitCount)次")
                                                    .font(.system(size: 10).monospacedDigit())
                                                    .foregroundStyle(self.mutedInk)
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointerStyle(.link)
                                
                                Button {
                                    self.newsService.removeBrowsingHistory(id: entry.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .symbolRenderingMode(.hierarchical)
                                        .font(.system(size: 12))
                                        .foregroundStyle(self.mutedInk)
                                        .frame(width: 20, height: 20)
                                }
                                .buttonStyle(.plain)
                                .pointerStyle(.link)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                }
            }
        }
        .frame(width: 360, height: 420)
        .background(self.tokens.card)
    }
    
    
    // MARK: - Douyin / Xiaohongshu-Style Editorial Feed (Zero Pagination)
    
    fileprivate static func stableSeed(for id: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }
    
    static func columnsForWidth(_ innerW: CGFloat) -> Int {
        if innerW >= 1220 { return 5 }
        if innerW >= 880 { return 4 }
        if innerW >= 600 { return 3 }
        return 2
    }
    
    private func openArticleAsStudyNote(_ item: AIHotNewsItem) {
        let noteContent = self.newsService.buildMarkdownStudyNote(for: item)
        if let handler = self.onOpenExcerptDocument {
            handler(String(item.title.prefix(28)), noteContent)
        } else {
            CotAgentCoordinator.shared.openNewMarkdownDocument(
                title: String(item.title.prefix(28)),
                content: noteContent,
                splitRight: true
            )
        }
    }
    
    
    private func triggerFeedRefresh() {
        self.shortFeedIndex = 0
        self.feedScrollResetToken &+= 1
        let targetCategory: NewsFeedCategory = self.isShortFeedMode ? (self.initialCategory ?? .all) : self.selectedCategory
        Task {
            await self.newsService.refreshFeed(
                for: targetCategory,
                visibleCount: 10,
                forceNetwork: true
            )
            self.syncShortFeedStorySideEffects()
        }
    }
    
    
    // MARK: - Immersive Editorial Reading Stage + Quiet AI Companion
    
    private func stepShortFeed(delta: Int) {
        let items = self.displayedItems
        guard !items.isEmpty else { return }
        let clampedCurrent = min(max(0, self.shortFeedIndex), items.count - 1)
        let next = clampedCurrent + delta
        if next >= items.count {
            self.shortFeedTransitionEdge = .bottom
            self.triggerFeedRefresh()
            return
        }
        guard next >= 0 else { return }
        self.shortFeedTransitionEdge = delta > 0 ? .bottom : .top
        withAnimation(.spring(response: 0.30, dampingFraction: 0.90, blendDuration: 0)) {
            self.shortFeedIndex = next
        }
    }
    
    
    private func syncShortFeedStorySideEffects() {
        guard self.selectedItemID == nil, self.isShortFeedMode else { return }
        let items = self.displayedItems
        guard !items.isEmpty else { return }
        let idx = min(max(0, self.shortFeedIndex), items.count - 1)
        let active = items[idx]
        self.newsService.recordBrowsingHistory(active)
        self.newsService.requestCoverLoad(for: active)
        Task {
            await self.newsService.fetchArticleExcerptIfNeeded(for: active)
        }
        // Pre-warm next 2 stories so stepping is instantaneous
        for lookAhead in 1...2 where idx + lookAhead < items.count {
            let nextItem = items[idx + lookAhead]
            self.newsService.requestCoverLoad(for: nextItem)
            Task {
                await self.newsService.fetchArticleExcerptIfNeeded(for: nextItem)
            }
        }
    }
    
    
    private var shortVideoFeedWithCompanionStage: some View {
        let items = self.displayedItems
        let bui = BeautifulUITokens.resolve(isDark: self.tokens.isDark)
        
        return GeometryReader { geo in
            if let story = self.activeShortFeedItem {
                let idx = min(max(0, self.shortFeedIndex), max(0, items.count - 1))
                let isWide = geo.size.width >= 720
                let showCompanion = !self.isSideAICollapsed
                let chatWidth = isWide ? min(460, max(330, geo.size.width * self.chatWidthFraction)) : geo.size.width
                let quoteHandler: (String) -> Void = { snippet in
                    let clean = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    if self.isSideAICollapsed {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.90, blendDuration: 0)) {
                            self.isSideAICollapsed = false
                        }
                    }
                    self.newsQuotedExcerpt = String(clean.prefix(500))
                    self.newsChatWebController.injectDraft("", quote: self.newsQuotedExcerpt)
                    self.newsChatWebController.focusComposer()
                }
                
                if isWide {
                    HStack(spacing: 0) {
                        self.immersiveReelHost(
                            story: story,
                            index: idx,
                            totalCount: items.count,
                            bui: bui,
                            onQuoteToAI: quoteHandler
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        
                        if showCompanion {
                            self.newsSplitDivider(totalWidth: geo.size.width, bui: bui)
                            self.aiChatPane(for: story, isCenteredCard: false)
                                .frame(width: chatWidth)
                                .frame(maxHeight: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .coordinateSpace(name: "newsSplitStage")
                    .transaction { tx in
                        if self.dragStartChatFraction != nil {
                            tx.animation = nil
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        self.immersiveReelHost(
                            story: story,
                            index: idx,
                            totalCount: items.count,
                            bui: bui,
                            onQuoteToAI: quoteHandler
                        )
                        .frame(height: showCompanion ? max(260, geo.size.height * 0.56) : geo.size.height)
                        
                        if showCompanion {
                            Rectangle().fill(bui.line).frame(height: 1)
                            self.aiChatPane(for: story, isCenteredCard: false)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Text(self.newsService.isLoading
                         ? AppLanguage.text("加载中…", en: "Loading…")
                         : AppLanguage.text("暂无内容", en: "No stories"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(self.secondaryInk)
                    Button {
                        self.triggerFeedRefresh()
                    } label: {
                        Label(AppLanguage.text("换一批", en: "Refresh"), systemImage: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(self.tokens.primaryInk)
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(self.tokens.inset, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(self.hasCustomBackground ? bui.surface.opacity(0.78) : bui.surface)
            }
        }
    }
    
    
    private func immersiveReelHost(
        story: AIHotNewsItem,
        index: Int,
        totalCount: Int,
        bui: BeautifulUITokens,
        onQuoteToAI: @escaping (String) -> Void
    ) -> some View {
        let blocks = self.newsService.resolvedArticleBlocks(for: story)
        let isLoadingArticle = self.newsService.loadingArticleIDs.contains(story.id)
        let cover: NSImage? = AIHotNewsService.isSyntheticOGCardURL(story.coverURLString)
            ? nil
            : self.newsService.cachedCoverImage(for: story)
        let isSaved = self.newsService.isBookmarked(story)
        
        return NewsImmersiveReelPane(
            story: story,
            cover: cover,
            blocks: blocks,
            isLoadingArticle: isLoadingArticle,
            index: index,
            totalCount: totalCount,
            isBookmarked: isSaved,
            transitionEdge: self.shortFeedTransitionEdge,
            hasCustomBackground: self.hasCustomBackground,
            tokens: self.tokens,
            bui: bui,
            secondaryInk: self.secondaryInk,
            mutedInk: self.mutedInk,
            onStep: { delta in self.stepShortFeed(delta: delta) },
            onToggleBookmark: { self.newsService.toggleBookmark(story) },
            onRefetch: {
                Task { await self.newsService.refetchArticleExcerpt(for: story) }
            },
            onQuoteToAI: onQuoteToAI
        )
    }
    
    private var editorialFeedStage: some View {
        let items = self.displayedItems
        let refreshToken = self.newsService.feedRefreshToken
        return GeometryReader { geo in
            let horizontalPad: CGFloat = 18
            let innerW = min(1480, max(320, geo.size.width - horizontalPad * 2))
            let colCount = Self.columnsForWidth(innerW)
            let colSpacing: CGFloat = 14
            let cardWidth = max(160, (innerW - CGFloat(colCount - 1) * colSpacing) / CGFloat(colCount))
            let coverHeight = max(108, min(142, (cardWidth * 0.50).rounded()))
            
            if items.isEmpty {
                VStack(spacing: 10) {
                    Text(self.newsService.isLoading
                         ? AppLanguage.text("正在加载最新资讯…", en: "Loading articles…")
                         : (self.searchText.isEmpty
                            ? AppLanguage.text("该分类暂无资讯", en: "No articles in this category")
                            : AppLanguage.text("未找到匹配“\(self.searchText)”的资讯", en: "No matching articles")))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(self.secondaryInk)
                    
                    HStack(spacing: 8) {
                        if !self.searchText.isEmpty && self.crossCategorySearchMatchCount > 0 {
                            Button {
                                self.selectedCategory = .all
                                self.newsService.selectedCategory = .all
                            } label: {
                                Text(AppLanguage.text("在「全部」中查看 \(self.crossCategorySearchMatchCount) 条结果", en: "Search All (\(self.crossCategorySearchMatchCount))"))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(self.tokens.onAccentInk)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(self.tokens.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .pointerStyle(.link)
                        } else if !self.newsService.isLoading {
                            Button {
                                self.triggerFeedRefresh()
                            } label: {
                                Text(AppLanguage.text("刷新拉取", en: "Refresh Feed"))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(self.tokens.primaryInk)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(self.tokens.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(self.tokens.hairline, lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                            .pointerStyle(.link)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 14) {
                            let visibleItems = Array(items.prefix(self.visibleGridBatchLimit))
                            let gridColumns = Array(repeating: GridItem(.flexible(), spacing: colSpacing, alignment: .top), count: colCount)
                            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 14) {
                                ForEach(visibleItems) { item in
                                    NewsEditorialCardView(
                                        item: item,
                                        cover: self.newsService.cachedCoverImage(for: item),
                                        coverHeight: coverHeight,
                                        showCategoryBadge: self.selectedCategory == .all,
                                        isRead: self.newsService.isRead(item),
                                        isBookmarked: self.newsService.isBookmarked(item),
                                        hasAIBrief: !(self.newsService.aiBriefs[item.id] ?? "").isEmpty,
                                        tokens: self.tokens,
                                        secondaryInk: self.secondaryInk,
                                        mutedInk: self.mutedInk,
                                        onAppearLoadCover: {
                                            self.newsService.requestCoverLoad(for: item)
                                        },
                                        onToggleBookmark: {
                                            self.newsService.toggleBookmark(item)
                                        },
                                        onOpenAsNote: {
                                            self.openArticleAsStudyNote(item)
                                        },
                                        onAddToWeeklyReport: {
                                            self.newsService.appendToWeeklyReport(item)
                                        }
                                    ) {
                                        self.selectedItemID = item.id
                                    }
                                    .equatable()
                                }
                            }
                            .id("news-feed-top")
                            .transition(.opacity)
                            .animation(DashMotion.quick, value: refreshToken)
                            
                            if visibleItems.count < items.count {
                                Color.clear
                                    .frame(height: 1)
                                    .onAppear {
                                        self.visibleGridBatchLimit = min(items.count, self.visibleGridBatchLimit + 36)
                                    }
                            }
                        }
                        .padding(.horizontal, horizontalPad)
                        .padding(.top, 14)
                        .padding(.bottom, 18)
                        .frame(maxWidth: innerW + horizontalPad * 2, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .onChange(of: self.feedScrollResetToken) { _, _ in
                        withAnimation(DashMotion.quick) {
                            scrollProxy.scrollTo("news-feed-top", anchor: .top)
                        }
                    }
                }
            }
        }
    }
    
    
    // MARK: - Balanced Native Editorial Reader + Polished AI Chat Split
    
    private func detailAndChatStage(for item: AIHotNewsItem) -> some View {
        let blocks = self.newsService.resolvedArticleBlocks(for: item)
        let summaryText = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isLoadingArticle = self.newsService.loadingArticleIDs.contains(item.id)
            || (blocks.isEmpty && summaryText.isEmpty && !self.newsService.hasFinishedDetailFetch(for: item.id))
        let neighbors = self.adjacentItems
        let relatedItems: [AIHotNewsItem] = {
            let excludeIDs: Set<String> = [item.id]
            let sameCategory = self.displayedItems.filter { !excludeIDs.contains($0.id) && $0.resolvedCategory == item.resolvedCategory }
            let fallback = self.displayedItems.filter { !excludeIDs.contains($0.id) }
            let pool = sameCategory.count >= 3 ? sameCategory : fallback
            return Array(pool.prefix(4))
        }()
        // Suppress synthetic auto-generated OG score-card banners (e.g. aihot.news dark headline cards) inside detail reader
        let readerCover: NSImage? = AIHotNewsService.isSyntheticOGCardURL(item.coverURLString)
            ? nil
            : self.newsService.coverImage(for: item)
        let bui = BeautifulUITokens.resolve(isDark: self.tokens.isDark)
        let quoteHandler: (String) -> Void = { snippet in
            let clean = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            self.newsQuotedExcerpt = String(clean.prefix(500))
            self.newsChatWebController.injectDraft("", quote: self.newsQuotedExcerpt)
            self.newsChatWebController.focusComposer()
        }
        let refetchHandler: () -> Void = {
            Task {
                await self.newsService.refetchArticleExcerpt(for: item)
            }
        }
        
        return GeometryReader { geo in
            let isCompact = geo.size.width < 840
            if isCompact {
                VStack(spacing: 0) {
                    NewsEditorialArticlePane(
                        item: item,
                        cover: readerCover,
                        blocks: blocks,
                        isLoadingArticle: isLoadingArticle,
                        hasAttemptedFetch: self.newsService.hasFinishedDetailFetch(for: item.id),
                        previousItem: neighbors.previous,
                        nextItem: neighbors.next,
                        relatedItems: relatedItems,
                        bodyFontSize: self.bodyFontSize,
                        tokens: self.tokens,
                        bui: bui,
                        secondaryInk: self.secondaryInk,
                        mutedInk: self.mutedInk,
                        onSelectItem: { nextID in
                            withAnimation(DashMotion.quick) {
                                self.selectedItemID = nextID
                            }
                        },
                        onQuoteToAI: quoteHandler,
                        onRefetchArticle: refetchHandler
                    )
                    .equatable()
                    .frame(height: max(240, geo.size.height * 0.52))
                    
                    Rectangle()
                        .fill(bui.line)
                        .frame(height: 1)
                    
                    self.aiChatPane(for: item, isCenteredCard: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                // Harmonized full-bleed editorial split stage (~58 / 42)
                let useCenteredCard = !self.isEmbeddedInPane && geo.size.width >= 960
                let stageWidth = useCenteredCard ? min(1400, geo.size.width - 28) : geo.size.width
                let minChatWidth: CGFloat = 360
                let maxChatWidth: CGFloat = max(minChatWidth, min(stageWidth * 0.48, stageWidth - 460))
                let proposedChatWidth = stageWidth * self.chatWidthFraction
                let chatWidth = min(maxChatWidth, max(minChatWidth, proposedChatWidth))
                
                let splitContent = HStack(spacing: 0) {
                    NewsEditorialArticlePane(
                        item: item,
                        cover: readerCover,
                        blocks: blocks,
                        isLoadingArticle: isLoadingArticle,
                        hasAttemptedFetch: self.newsService.hasFinishedDetailFetch(for: item.id),
                        previousItem: neighbors.previous,
                        nextItem: neighbors.next,
                        relatedItems: relatedItems,
                        bodyFontSize: self.bodyFontSize,
                        tokens: self.tokens,
                        bui: bui,
                        secondaryInk: self.secondaryInk,
                        mutedInk: self.mutedInk,
                        onSelectItem: { nextID in
                            withAnimation(DashMotion.quick) {
                                self.selectedItemID = nextID
                            }
                        },
                        onQuoteToAI: quoteHandler,
                        onRefetchArticle: refetchHandler
                    )
                    .equatable()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    
                    if !self.isSideAICollapsed {
                        self.newsSplitDivider(totalWidth: stageWidth, bui: bui)
                        
                        self.aiChatPane(for: item, isCenteredCard: useCenteredCard)
                            .frame(width: chatWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
                .transaction { tx in
                    if self.dragStartChatFraction != nil {
                        tx.animation = nil
                    }
                }
                .coordinateSpace(name: "newsSplitStage")
                
                if useCenteredCard {
                    splitContent
                        .frame(width: stageWidth)
                        .frame(maxHeight: .infinity)
                        .background(bui.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(bui.line, lineWidth: 1)
                        )
                        .shadow(
                            color: Color.black.opacity(self.tokens.isDark ? 0.34 : 0.05),
                            radius: 16,
                            x: 0,
                            y: 6
                        )
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    splitContent
                }
            }
        }
    }
    
    private func newsSplitDivider(totalWidth: CGFloat, bui: BeautifulUITokens) -> some View {
        let isActive = self.isSplitDividerHovering || self.dragStartChatFraction != nil
        return ZStack {
            Rectangle()
                .fill(isActive ? self.tokens.primaryInk.opacity(0.24) : bui.line)
                .frame(width: isActive ? 1.5 : 0.75)
        }
        .frame(width: 6)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !self.isSplitDividerHovering {
                NSCursor.resizeLeftRight.push()
            } else if !hovering && self.isSplitDividerHovering {
                NSCursor.pop()
            }
            self.isSplitDividerHovering = hovering
        }
        .onDisappear {
            if self.isSplitDividerHovering {
                NSCursor.pop()
                self.isSplitDividerHovering = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("newsSplitStage"))
                .onChanged { value in
                    if self.dragStartChatFraction == nil {
                        self.dragStartChatFraction = self.chatWidthFraction
                    }
                    let startFraction = self.dragStartChatFraction ?? self.chatWidthFraction
                    let deltaFraction = -value.translation.width / max(totalWidth, 1)
                    self.chatWidthFraction = min(0.46, max(0.30, startFraction + deltaFraction))
                }
                .onEnded { _ in
                    self.dragStartChatFraction = nil
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.90, blendDuration: 0)) {
                self.chatWidthFraction = 0.38
            }
        }
    }
    
    
    // MARK: - Right Unified Beautiful UI NEWS AI Companion (Pi 1.6+ RPC Kernel)
    
    private func aiChatPane(for item: AIHotNewsItem, isCenteredCard: Bool = false) -> some View {
        let bui = BeautifulUITokens.resolve(isDark: self.tokens.isDark)
        let hostState = self.buildNewsAgentHostState(for: item)
        let callbacks = self.buildNewsAgentCallbacks(for: item)
        let bg = isCenteredCard ? bui.surface : (self.hasCustomBackground ? bui.surface.opacity(0.88) : bui.page)
        
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "text.bubble")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(bui.accentInk)
                
                Text(hostState.botNickname.isEmpty ? hostState.botName : hostState.botNickname)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(bui.ink)
                    .lineLimit(1)
                
                Spacer(minLength: 6)
                
                if !hostState.selectedModelTitle.isEmpty {
                    Text(hostState.selectedModelTitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(bui.ink3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(bui.inset, in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(bg)
            
            Rectangle()
                .fill(bui.line)
                .frame(height: 0.75)
            
            BeautifulAgentWebView(
                state: hostState,
                controller: self.newsChatWebController,
                callbacks: callbacks
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(bg)
    }
    
    
    private func buildNewsAgentHostState(for item: AIHotNewsItem) -> BeautifulAgentHostStatePayload {
        let messages = self.newsService.chatMessages(for: item)
        let isStreaming = (self.newsService.streamingChatItemID == item.id)
        let streamingMsgID = isStreaming ? self.newsService.streamingChatMessageID : nil
        let botStore = AIBotStore.shared
        let botName = botStore.resolvedName(for: .readingCompanion)
        let botNick = botStore.resolvedNickname(for: .readingCompanion)
        let botAvatar = botStore.resolvedAvatarImage(for: .readingCompanion, pointSize: 72)
        let avatarDataURL = BeautifulAgentUIBundle.avatarDataURL(from: botAvatar)
        let modelOptions = self.cachedModelOptions.isEmpty ? self.unifiedModelOptions() : self.cachedModelOptions
        let selectedTitle = self.selectedModel?.displayName
            ?? self.availableModels.first?.displayName
            ?? AIProvider.openCodeGo.defaultModel
        
        let mappedMessages: [BeautifulAgentMessagePayload] = messages.map { msg in
            let isActiveStream = (msg.id == streamingMsgID)
            let chips = msg.toolChips?.map {
                BeautifulAgentToolReceipt(id: "nc-\(msg.id)-\($0)", label: $0, detail: nil, status: "done")
            }
            return BeautifulAgentMessagePayload(
                id: msg.id,
                role: msg.role == .user ? "user" : "assistant",
                text: msg.text,
                thinking: msg.thinking,
                thinkingDurationMs: msg.thinkingDurationMs,
                steps: msg.steps,
                toolChips: chips,
                followUps: nil,
                isStreaming: isActiveStream,
                isError: msg.isError,
                quoteContext: msg.quoteContext,
                createdAt: msg.createdAt.timeIntervalSince1970 * 1000
            )
        }
        
        let mappedModels: [BeautifulAgentModelPayload] = modelOptions.map { opt in
            let lower = opt.modelID.lowercased()
            let isFlagship = lower.contains("opus") || lower.contains("gpt-5") || lower.contains("glm-5") || lower.contains("deepseek-v4") || lower.contains("gemini-2.5-pro")
            let tag: String? = if lower.contains("flash") || lower.contains("haiku") || lower.contains("mini") {
                AppLanguage.text("快推", en: "Fast")
            } else if lower.contains("opus") || lower.contains("pro") || lower.contains("reasoner") {
                AppLanguage.text("深度", en: "Deep")
            } else {
                nil
            }
            return BeautifulAgentModelPayload(
                id: opt.id,
                modelID: opt.modelID,
                title: opt.title,
                endpointID: opt.endpointID?.uuidString,
                tag: tag,
                isFlagship: isFlagship
            )
        }
        
        let isChinese = (AppLanguage.current == .simplifiedChinese)
        let activeEditorTitle = CotAgentCoordinator.shared.openEditorDocuments(maxContentChars: 64).first?.title
        let hasMemory = !(CotMemoryStore.shared.memoryPrompt(.readingCompanion)?.isEmpty ?? true)
        
        let slashCommands: [BeautifulAgentSlashCommandPayload] = [
            .init(key: "tldr", name: "/tldr", desc: AppLanguage.text("快速提炼核心事实与关键数字", en: "Quick key takeaways"), insertText: AppLanguage.text("请快速用 3-5 条要点提炼这篇文章最核心的事实与关键数字", en: "Quickly summarize the core facts in 3-5 bullets")),
            .init(key: "stock", name: "/stock", desc: AppLanguage.text("查文中涉及公司的实时股价", en: "Lookup related stock quotes"), insertText: AppLanguage.text("查一下文中涉及公司的最新股价和近期走势，并分析市场影响", en: "Lookup live quotes for companies mentioned")),
            .init(key: "note", name: "/note", desc: AppLanguage.text("生成结构化阅读笔记并新建文档", en: "Create structured study note"), insertText: AppLanguage.text("请把这篇文章和核心观点整理成结构化 Markdown 阅读笔记，并直接新建一篇文档保存", en: "Create a structured Markdown note for this article")),
            .init(key: "weekly", name: "/weekly", desc: AppLanguage.text("浓缩为周报素材条目", en: "Distill into weekly report bullet"), insertText: AppLanguage.text("把这篇文章浓缩成 2 句高密度周报素材，突出数据与结论", en: "Distill this article into 2 concise weekly-report bullets with key figures")),
            .init(key: "compare", name: "/compare", desc: AppLanguage.text("对照当前编辑器文档", en: "Compare with active editor doc"), insertText: AppLanguage.text("对照我当前打开的文档，指出这篇文章能补充或修正哪些论点", en: "Compare this article with my active editor document and list concrete additions")),
        ]
        
        let contextSources = CotAIContextBus.buildWebContextSources(
            item: item,
            quotedExcerpt: self.newsQuotedExcerpt,
            activeEditorTitle: activeEditorTitle,
            hasMemory: hasMemory,
            isChinese: isChinese
        )
        let suggestions = CotAIContextBus.buildNewsSuggestions(
            item: item,
            hasActiveEditorDoc: activeEditorTitle != nil,
            isChinese: isChinese
        )
        
        let sourceNote = item.displayPublisherLabel.isEmpty ? item.resolvedCategory.label : item.displayPublisherLabel
        
        return BeautifulAgentHostStatePayload(
            mode: "news",
            isDark: self.tokens.isDark,
            locale: isChinese ? "zh" : "en",
            botName: botName,
            botNickname: botNick,
            botAvatarDataURL: avatarDataURL,
            piAvailable: self.piKernel.canRunRPC,
            piStatusLabel: self.piKernel.statusSummary,
            isPinnedPanel: false,
            isDockedPane: true,
            showSidebar: false,
            sessions: [],
            activeSessionID: item.id,
            messages: mappedMessages,
            isStreaming: isStreaming,
            streamingStatusLabel: isStreaming && !self.newsService.streamingChatStatusLabel.isEmpty
                ? self.newsService.streamingChatStatusLabel
                : nil,
            errorMessage: self.newsService.chatErrorMessage,
            placeholder: AppLanguage.text("提问", en: "Ask"),
            greetingName: nil,
            greetingSubtitle: nil,
            articleTitle: item.title,
            articleSource: sourceNote,
            quotedExcerpt: self.newsQuotedExcerpt,
            availableModels: mappedModels,
            selectedModelID: selectedTitle,
            selectedModelTitle: selectedTitle,
            effort: nil,
            suggestions: suggestions,
            contextSources: contextSources,
            slashCommands: slashCommands
        )
    }
    
    
    private func buildNewsAgentCallbacks(for item: AIHotNewsItem) -> BeautifulAgentWebActionCallbacks {
        let botStore = AIBotStore.shared
        var cb = BeautifulAgentWebActionCallbacks()
        cb.onSend = { prompt, quote in
            guard self.newsService.streamingChatItemID != item.id else { return }
            let effectiveQuote = quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? self.newsQuotedExcerpt
                : quote
            self.newsQuotedExcerpt = nil
            Task {
                await self.newsService.sendChatFollowUp(
                    prompt,
                    for: item,
                    quote: effectiveQuote,
                    effort: .simple,
                    selectedModel: self.selectedModel
                )
            }
        }
        cb.onAbort = {
            self.newsService.abortChat()
        }
        cb.onRetry = {
            self.newsService.retryLastChat(
                for: item,
                effort: .simple,
                selectedModel: self.selectedModel
            )
        }
        cb.onClearChat = {
            self.newsService.clearChat(for: item.id)
        }
        cb.onClearQuote = {
            self.newsQuotedExcerpt = nil
        }
        cb.onSelectModel = { model in
            let epUUID = model.endpointID.flatMap(UUID.init(uuidString:))
            if let matched = self.availableModels.first(where: { $0.modelID == model.modelID && ($0.endpointID == epUUID || epUUID == nil) }) {
                self.selectedModel = matched
            } else if let epUUID {
                self.selectedModel = NewsChatModelOption(endpointID: epUUID, endpointName: "Gateway", modelID: model.modelID)
            }
            var cfg = botStore.config(for: .readingCompanion)
            cfg.endpointID = epUUID
            cfg.modelOverride = model.modelID
            botStore.updateConfig(cfg, for: .readingCompanion)
            _ = try? PiKernelManager.shared.syncWorkspace()
        }
        cb.onInsertToEditor = { text in
            CotAgentCoordinator.shared.insertTextIntoActiveEditor(text)
        }
        cb.onOpenNewDocument = { text in
            let title = String(item.title.prefix(24))
            let publisher = item.displayPublisherLabel.isEmpty ? item.resolvedCategory.label : item.displayPublisherLabel
            let docContent = "# \(item.title)\n\n> \(publisher) · [\(AppLanguage.text("原文", en: "Source"))](\(item.urlString))\n\n\(text)"
            self.newsService.saveInsightToMemory(item, insight: text)
            if let handler = self.onOpenExcerptDocument {
                handler(title, docContent)
            } else {
                CotAgentCoordinator.shared.openNewMarkdownDocument(title: title, content: docContent, splitRight: true)
            }
        }
        cb.onOpenSettings = { target in
            if target == "ai" {
                (NSApp.delegate as? AppDelegate)?.showAIPreferences(nil)
            } else {
                (NSApp.delegate as? AppDelegate)?.openBotSettings(selecting: .readingCompanion)
            }
        }
        return cb
    }
    
    
    private func unifiedModelOptions() -> [AgentModelOption] {
        var seen: Set<String> = []
        var list: [AgentModelOption] = []
        for item in self.availableModels {
            guard seen.insert(item.modelID).inserted else { continue }
            list.append(AgentModelOption(
                id: item.id,
                title: item.modelID,
                endpointID: item.endpointID,
                modelID: item.modelID
            ))
        }
        let openCode = AIBotStore.shared.openCodeGoSelectableModels()
        for modelID in openCode.models where seen.insert(modelID).inserted {
            list.append(AgentModelOption(
                endpointID: openCode.profile?.id,
                modelID: modelID
            ))
        }
        return list
    }
    
    
    private func reloadAvailableModels() {
        let models = AIHotNewsService.availableChatModels()
        self.availableModels = models
        self.cachedModelOptions = self.unifiedModelOptions()
        let botOverride = AIBotStore.shared.config(for: .readingCompanion)
            .modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !botOverride.isEmpty,
           let matched = models.first(where: { $0.modelID == botOverride })
        {
            self.selectedModel = matched
            return
        }
        if let current = self.selectedModel, models.contains(current) {
            return
        }
        self.selectedModel = models.first
    }
    
    
    private func syncSelectionSideEffects() {
        guard let item = self.selectedItem else { return }
        self.newsService.recordBrowsingHistory(item)
        Task {
            await self.newsService.fetchArticleExcerptIfNeeded(for: item)
        }
    }
    
    
    static func relativeTimeString(from date: Date) -> String {
        let interval = max(0, Date().timeIntervalSince(date))
        if interval < 3600 {
            let mins = max(1, Int(interval / 60))
            return "\(mins)m"
        }
        if interval < 86_400 {
            let hours = Int(interval / 3600)
            return "\(hours)h"
        }
        let days = Int(interval / 86_400)
        return "\(days)d"
    }
}
