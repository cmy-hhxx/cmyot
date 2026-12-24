//
//  NewsEditorialCardView.swift
//
//  CotEditor
//  https://coteditor.com
//

import AppKit
import SwiftUI

/// Apple News-inspired editorial grid card supporting both full-bleed photo cards
/// and clean text-first typographic cards with progressive-disclosure hover actions.
struct NewsEditorialCardView: View, Equatable {
    
    let item: AIHotNewsItem
    let cover: NSImage?
    let coverHeight: CGFloat
    let showCategoryBadge: Bool
    let isRead: Bool
    let isBookmarked: Bool
    let hasAIBrief: Bool
    let tokens: StudioColorTokens
    let secondaryInk: Color
    let mutedInk: Color
    let onAppearLoadCover: () -> Void
    let onToggleBookmark: () -> Void
    let onOpenAsNote: () -> Void
    let onAddToWeeklyReport: () -> Void
    let onTap: () -> Void
    
    @State private var isHovered = false
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item.id == rhs.item.id
            && lhs.item.title == rhs.item.title
            && lhs.item.summary == rhs.item.summary
            && lhs.cover === rhs.cover
            && abs(lhs.coverHeight - rhs.coverHeight) < 0.5
            && lhs.showCategoryBadge == rhs.showCategoryBadge
            && lhs.isRead == rhs.isRead
            && lhs.isBookmarked == rhs.isBookmarked
            && lhs.hasAIBrief == rhs.hasAIBrief
            && lhs.tokens.isDark == rhs.tokens.isDark
    }
    
    
    private var accentColor: Color {
        switch self.item.resolvedCategory {
            case .finance:
                return self.tokens.heat3
            case .xSocial:
                return self.tokens.secondaryAccent
            case .ai, .all:
                return self.tokens.accent
        }
    }
    
    
    var body: some View {
        let publisher = self.item.displayPublisherLabel
        let sourceLabel = publisher.isEmpty ? self.item.resolvedCategory.label : publisher
        let summarySnippet = self.item.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let totalCardHeight = self.coverHeight + 124
        
        Group {
            if let cover = self.cover {
                self.photoEditorialCard(
                    cover: cover,
                    sourceLabel: sourceLabel,
                    summarySnippet: summarySnippet,
                    totalCardHeight: totalCardHeight
                )
            } else {
                self.typographicEditorialCard(
                    sourceLabel: sourceLabel,
                    summarySnippet: summarySnippet,
                    totalCardHeight: totalCardHeight
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: totalCardHeight, alignment: .topLeading)
        .background(
            self.isHovered
                ? (self.tokens.isDark ? self.tokens.insetHover : self.tokens.card)
                : self.tokens.card,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    self.isHovered ? self.tokens.hairlineStrong : (self.tokens.isDark ? self.tokens.topSpecular.opacity(0.55) : self.tokens.hairline),
                    lineWidth: self.isHovered ? 1.0 : 0.75
                )
        )
        .shadow(
            color: self.tokens.isDark ? .clear : self.tokens.cardShadow.opacity(self.isHovered ? 0.75 : 0.40),
            radius: self.isHovered ? 6 : 2.5,
            x: 0,
            y: self.isHovered ? 2 : 1
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            self.onTap()
        }
        .contextMenu {
            Button {
                self.onTap()
            } label: {
                Label(AppLanguage.text("打开阅读", en: "Read Article"), systemImage: "doc.plaintext")
            }
            Button {
                self.onToggleBookmark()
            } label: {
                Label(
                    self.isBookmarked ? AppLanguage.text("取消收藏", en: "Remove Bookmark") : AppLanguage.text("收藏", en: "Bookmark"),
                    systemImage: self.isBookmarked ? "bookmark.slash" : "bookmark"
                )
            }
            Button {
                self.onOpenAsNote()
            } label: {
                Label(AppLanguage.text("存为 Markdown 笔记", en: "Save as Markdown Note"), systemImage: "square.and.pencil")
            }
            Button {
                self.onAddToWeeklyReport()
            } label: {
                Label(AppLanguage.text("加入周报素材", en: "Add to Weekly Report"), systemImage: "calendar.badge.plus")
            }
            if let url = self.item.url {
                Divider()
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(AppLanguage.text("在浏览器打开原文", en: "Open Original in Browser"), systemImage: "arrow.up.right")
                }
            }
        }
        .pointerStyle(.link)
        .onAppear {
            self.onAppearLoadCover()
        }
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
    
    
    private func photoEditorialCard(
        cover: NSImage,
        sourceLabel: String,
        summarySnippet: String,
        totalCardHeight: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .frame(height: self.coverHeight)
                    .overlay {
                        Image(nsImage: cover)
                            .resizable()
                            .interpolation(.high)
                            .antialiased(true)
                            .scaledToFill()
                    }
                    .clipped()
                
                if self.isHovered || self.isBookmarked {
                    HStack(spacing: 5) {
                        if self.isHovered {
                            self.noteQuickButton(onPhoto: true)
                        }
                        self.bookmarkBadgeButton(onPhoto: true)
                    }
                    .padding(10)
                }
            }
            .frame(maxWidth: .infinity)
            .clipped()
            
            VStack(alignment: .leading, spacing: 6) {
                self.cardEyebrowRow(sourceLabel: sourceLabel, showBookmark: false)
                
                Text(self.item.title)
                    .font(.system(size: 13.5, weight: self.isRead ? .medium : .semibold))
                    .tracking(-0.15)
                    .foregroundStyle(self.isRead ? self.secondaryInk : self.tokens.primaryInk)
                    .lineLimit(2)
                    .lineSpacing(2.5)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                
                if !summarySnippet.isEmpty {
                    Text(summarySnippet)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(self.mutedInk)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 4)
                
                self.cardFooterRow(sourceLabel: sourceLabel)
            }
            .padding(.horizontal, 13)
            .padding(.top, 10)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    
    
    private func typographicEditorialCard(
        sourceLabel: String,
        summarySnippet: String,
        totalCardHeight: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(self.accentColor.opacity(self.tokens.isDark ? 0.55 : 0.42))
                .frame(height: 2)
            
            VStack(alignment: .leading, spacing: 9) {
                self.cardEyebrowRow(sourceLabel: sourceLabel, showBookmark: true)
                
                Text(self.item.title)
                    .font(.system(size: 15, weight: self.isRead ? .medium : .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(self.isRead ? self.secondaryInk : self.tokens.primaryInk)
                    .lineLimit(3)
                    .lineSpacing(3.5)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                
                if !summarySnippet.isEmpty {
                    Text(summarySnippet)
                        .font(.system(size: 12.2, weight: .regular))
                        .foregroundStyle(self.secondaryInk)
                        .lineLimit(5)
                        .lineSpacing(3.5)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 6)
                
                Rectangle()
                    .fill(self.tokens.hairline.opacity(0.75))
                    .frame(height: 0.5)
                
                self.cardFooterRow(sourceLabel: sourceLabel)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    
    
    private func cardEyebrowRow(sourceLabel: String, showBookmark: Bool) -> some View {
        HStack(spacing: 6) {
            if !self.isRead {
                Circle()
                    .fill(self.accentColor)
                    .frame(width: 5.5, height: 5.5)
            }
            
            if self.showCategoryBadge {
                Text(self.item.resolvedCategory == .xSocial ? "X" : self.item.resolvedCategory.badgeLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(self.accentColor)
            }
            
            if self.hasAIBrief {
                HStack(spacing: 3) {
                    Image(systemName: "doc.text")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 9.5, weight: .medium))
                    Text(AppLanguage.text("摘要", en: "Brief"))
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(self.tokens.accentText)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(self.tokens.accent.opacity(self.tokens.isDark ? 0.18 : 0.10), in: Capsule())
            }
            
            Spacer(minLength: 4)
            
            if showBookmark && (self.isHovered || self.isBookmarked) {
                HStack(spacing: 5) {
                    if self.isHovered {
                        self.noteQuickButton(onPhoto: false)
                    }
                    self.bookmarkBadgeButton(onPhoto: false)
                }
            }
        }
        .frame(height: 18)
    }
    
    
    private func cardFooterRow(sourceLabel: String) -> some View {
        HStack(spacing: 6) {
            Text(sourceLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(self.secondaryInk)
                .lineLimit(1)
            
            Spacer(minLength: 4)
            
            if let date = self.item.publishedAt {
                Text(DashboardNewsCenterView.relativeTimeString(from: date))
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced).monospacedDigit())
                    .foregroundStyle(self.mutedInk)
            }
        }
        .frame(height: 16)
    }
    
    
    private func noteQuickButton(onPhoto: Bool) -> some View {
        Button {
            self.onOpenAsNote()
        } label: {
            Image(systemName: "square.and.pencil")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(self.tokens.primaryInk)
                .frame(width: 22, height: 22)
                .background(
                    onPhoto ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(self.tokens.inset),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(AppLanguage.text("存为 Markdown 笔记", en: "Save as Markdown Note"))
    }
    
    
    private func bookmarkBadgeButton(onPhoto: Bool) -> some View {
        Button {
            self.onToggleBookmark()
        } label: {
            Image(systemName: self.isBookmarked ? "bookmark.fill" : "bookmark")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(self.isBookmarked ? self.tokens.accent : self.tokens.primaryInk)
                .frame(width: 22, height: 22)
                .background(
                    onPhoto ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(self.tokens.inset),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}
