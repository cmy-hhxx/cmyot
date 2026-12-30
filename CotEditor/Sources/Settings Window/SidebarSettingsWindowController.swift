//
//  SidebarSettingsWindowController.swift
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
import Defaults
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Sidebar Navigation Model (11 Focused Tabs in 2 Groups)

enum SidebarSettingsItem: String, CaseIterable, Identifiable, Sendable {
    
    case profile
    case general
    case appearance
    case typography
    case editing
    case models
    case bots
    case memory
    case scheduledTasks
    case keyBindings
    case pass
    
    var id: String { self.rawValue }
    
    var title: String {
        switch self {
            case .profile: AppLanguage.text("个人", en: "Profile")
            case .general: AppLanguage.text("通用", en: "General")
            case .appearance: AppLanguage.text("外观", en: "Appearance")
            case .typography: AppLanguage.text("字体", en: "Fonts")
            case .editing: AppLanguage.text("编辑", en: "Editing")
            case .models: AppLanguage.text("API 网关", en: "API Gateway")
            case .bots: AppLanguage.text("智能体", en: "Bots")
            case .memory: AppLanguage.text("记忆", en: "Memory")
            case .scheduledTasks: AppLanguage.text("定时任务", en: "Schedules")
            case .keyBindings: AppLanguage.text("快捷键", en: "Shortcuts")
            case .pass: AppLanguage.text("通行证", en: "Pass")
        }
    }
    
    var symbolName: String {
        switch self {
            case .profile: "person.crop.circle.fill"
            case .general: "gearshape.fill"
            case .appearance: "circle.lefthalf.filled"
            case .typography: "textformat"
            case .editing: "pencil.line"
            case .models: "network"
            case .bots: "bubble.left.and.bubble.right.fill"
            case .memory: "book.closed.fill"
            case .scheduledTasks: "clock.fill"
            case .keyBindings: "command"
            case .pass: "person.badge.key.fill"
        }
    }
    
    var iconGradient: (top: Color, bottom: Color) {
        switch self {
            case .profile: (Color(red: 0.23, green: 0.62, blue: 1.00), Color(red: 0.00, green: 0.48, blue: 1.00))
            case .general: (Color(red: 0.62, green: 0.64, blue: 0.68), Color(red: 0.46, green: 0.48, blue: 0.53))
            case .appearance: (Color(red: 0.24, green: 0.24, blue: 0.26), Color(red: 0.09, green: 0.09, blue: 0.11))
            case .typography: (Color(red: 0.22, green: 0.82, blue: 0.97), Color(red: 0.04, green: 0.61, blue: 0.91))
            case .editing: (Color(red: 0.18, green: 0.58, blue: 1.00), Color(red: 0.00, green: 0.43, blue: 0.90))
            case .models: (Color(red: 0.24, green: 0.85, blue: 0.40), Color(red: 0.13, green: 0.71, blue: 0.29))
            case .bots: (Color(red: 0.31, green: 0.55, blue: 1.00), Color(red: 0.15, green: 0.39, blue: 0.92))
            case .memory: (Color(red: 0.48, green: 0.45, blue: 1.00), Color(red: 0.34, green: 0.31, blue: 0.86))
            case .scheduledTasks: (Color(red: 1.00, green: 0.38, blue: 0.35), Color(red: 0.93, green: 0.21, blue: 0.17))
            case .keyBindings: (Color(red: 0.56, green: 0.58, blue: 0.63), Color(red: 0.41, green: 0.43, blue: 0.48))
            case .pass: (Color(red: 0.13, green: 0.57, blue: 1.00), Color(red: 0.00, green: 0.40, blue: 0.90))
        }
    }
    
    var badgeColor: Color {
        self.iconGradient.bottom
    }
    
    var sidebarDisplayTitle: String {
        switch self {
            case .bots: AppLanguage.text("智能体团队", en: "AI Team")
            default: self.title
        }
    }
    
    var searchKeywords: [String] {
        switch self {
            case .profile: ["个人", "账户", "头像", "备份", "导出", "导入", "清除", "profile", "account", "backup"]
            case .general: ["通用", "语言", "启动", "文档库", "版本", "自动保存", "general", "language"]
            case .appearance: ["外观", "配色", "主题", "壁纸", "图标", "素材", "动效", "appearance", "theme", "wallpaper"]
            case .typography: ["字体", "字号", "行高", "排版", "font", "typography"]
            case .editing: ["编辑", "缩进", "补全", "换行", "vim", "editing", "indent"]
            case .models: ["api", "网关", "模型", "密钥", "订阅", "gateway", "model", "key"]
            case .bots: ["智能体", "团队", "总管", "bot", "bots", "butler", "agent"]
            case .memory: ["记忆", "星图", "画像", "kyc", "memory", "starmap"]
            case .scheduledTasks: ["定时", "任务", "周报", "整理", "巡检", "schedule", "cron"]
            case .keyBindings: ["快捷键", "键盘", "热键", "shortcut", "keybinding"]
            case .pass: ["通行证", "授权", "许可", "pass", "license"]
        }
    }
    
    
    init(legacyPane: SettingsPane) {
        switch legacyPane {
            case .general, .dashboard: self = .general
            case .appearance, .window: self = .appearance
            case .edit, .format: self = .editing
            case .keyBindings: self = .keyBindings
            case .ai: self = .models
            case .aiPersona: self = .bots
        }
    }
}


@MainActor @Observable
final class SidebarSettingsState {
    
    var selectedItem: SidebarSettingsItem = .profile
    var pendingAppearanceSubTab: AppearanceSubTab? = nil
    var pendingBotID: AIBotID? = nil
    var pendingCustomBotID: String? = nil
    var pendingCreateCustomBot: Bool = false
}


// MARK: - Window & Controller

private final class SidebarSettingsWindow: NSWindow {
    
    override var canBecomeMain: Bool { true }
    
    override func cancelOperation(_ sender: Any?) {
        self.close()
    }
}


@MainActor
final class SidebarSettingsWindowController: NSWindowController, NSWindowDelegate {
    
    /// Optimal macOS System Settings–proportioned fixed window size (non-resizable).
    static let fixedContentSize = NSSize(width: 820, height: SettingsDesignTokens.windowHeight)
    
    private let state = SidebarSettingsState()
    private var hasMountedSwiftUIContent = false
    
    var isSwiftUIContentMounted: Bool { self.hasMountedSwiftUIContent }
    var settingsState: SidebarSettingsState { self.state }
    
    
    init() {
        let placeholderVC = Self.makePlaceholderViewController()
        let window = SidebarSettingsWindow(contentViewController: placeholderVC)
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenNone)
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.setContentSize(Self.fixedContentSize)
        window.contentMinSize = Self.fixedContentSize
        window.contentMaxSize = Self.fixedContentSize
        let lockedFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: Self.fixedContentSize)).size
        window.minSize = lockedFrameSize
        window.maxSize = lockedFrameSize
        window.center()
        
        super.init(window: window)
        window.delegate = self
    }
    
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    override func showWindow(_ sender: Any?) {
        self.ensureSwiftUIContentMounted()
        super.showWindow(sender)
    }
    
    
    func windowWillClose(_ notification: Notification) {
        // Tear down the hosted SwiftUI view tree when closed so Settings retains zero IOSurfaces/AttributeGraph memory.
        self.state.pendingAppearanceSubTab = nil
        self.state.pendingBotID = nil
        self.state.pendingCustomBotID = nil
        self.state.pendingCreateCustomBot = false
        guard self.hasMountedSwiftUIContent, let window = self.window else { return }
        self.hasMountedSwiftUIContent = false
        let currentFrame = window.frame
        window.contentViewController = Self.makePlaceholderViewController()
        window.setFrame(currentFrame, display: false)
    }
    
    
    private func ensureSwiftUIContentMounted() {
        guard !self.hasMountedSwiftUIContent, let window = self.window else { return }
        let currentFrame = window.frame
        let rootView = SidebarSettingsRootView(state: self.state)
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []
        hostingController.safeAreaRegions = []
        window.contentViewController = hostingController
        window.setFrame(currentFrame, display: false)
        self.hasMountedSwiftUIContent = true
    }
    
    
    private static func makePlaceholderViewController() -> NSViewController {
        let vc = NSViewController()
        vc.view = NSView(frame: NSRect(origin: .zero, size: Self.fixedContentSize))
        return vc
    }
    
    
    func openPane(_ pane: SettingsPane) {
        if pane == .dashboard {
            AnalyticsDashboardWindowController.shared.showWindow(nil)
            return
        }
        self.openItem(SidebarSettingsItem(legacyPane: pane))
    }
    
    
    func openItem(_ item: SidebarSettingsItem) {
        self.state.selectedItem = item
        self.showWindow(nil)
        self.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    
    func openAppearanceSubTab(_ subTab: AppearanceSubTab) {
        self.state.pendingAppearanceSubTab = subTab
        self.openItem(.appearance)
    }
    
    
    func openBot(_ botID: AIBotID?) {
        self.state.pendingCustomBotID = nil
        self.state.pendingBotID = botID
        self.openItem(.bots)
    }
    
    
    func openBot(idString: String) {
        if let builtIn = AIBotID(rawValue: idString) {
            self.openBot(builtIn)
        } else {
            self.state.pendingBotID = nil
            self.state.pendingCustomBotID = idString
            self.openItem(.bots)
        }
    }
    
    
    func openUserProfileSettings() {
        self.openItem(.profile)
    }
    
    
    func openCreateCustomBot() {
        self.state.pendingCreateCustomBot = true
        self.openItem(.bots)
    }
}


// MARK: - Root Split Scaffold

private struct SidebarSettingsRootView: View {
    
    @Bindable var state: SidebarSettingsState
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(.documentAppearance) private var documentAppearance
    @State private var studioPalette = StudioPaletteManager.shared
    @State private var userProfile = UserProfileManager.shared
    @State private var dbStatusMessage: String?
    @State private var isMigratingDatabase: Bool = false
    @State private var databaseRefreshRevision: Int = 0
    @State private var hoveredItem: SidebarSettingsItem?
    @State private var searchQuery: String = ""
    @State private var navigationDirection: CGFloat = 1
    @Namespace private var sidebarSelectionNamespace
    
    
    private var resolvedColorScheme: ColorScheme? {
        switch self.documentAppearance {
            case .default: nil
            case .light: .light
            case .dark: .dark
        }
    }
    
    private var contentBackground: Color {
        let isDark = (self.resolvedColorScheme ?? self.colorScheme) == .dark
        return isDark
            ? Color(red: 0.141, green: 0.141, blue: 0.149)
            : Color(red: 0.961, green: 0.961, blue: 0.969)
    }
    
    private var filteredSearchItems: [SidebarSettingsItem] {
        let needle = self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return SidebarSettingsItem.allCases.filter { item in
            item.title.lowercased().contains(needle)
            || item.sidebarDisplayTitle.lowercased().contains(needle)
            || item.searchKeywords.contains(where: { $0.lowercased().contains(needle) })
        }
    }
    
    private func selectItem(_ item: SidebarSettingsItem) {
        let all = SidebarSettingsItem.allCases
        let oldIdx = all.firstIndex(of: self.state.selectedItem) ?? 0
        let newIdx = all.firstIndex(of: item) ?? 0
        self.navigationDirection = (newIdx >= oldIdx) ? 1 : -1
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            self.state.selectedItem = item
        }
    }
    
    
    var body: some View {
        let isDark = (self.resolvedColorScheme ?? self.colorScheme) == .dark
        let accent = self.studioPalette.tokens(isDark: isDark).accent
        let onAccent = self.studioPalette.tokens(isDark: isDark).onAccentInk
        
        HStack(spacing: 0) {
            self.sidebarPane(isDark: isDark, accent: accent, onAccent: onAccent)
            
            Rectangle()
                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                .frame(width: 1)
                .ignoresSafeArea()
            
            self.detailPane(isDark: isDark)
        }
        .frame(
            width: SidebarSettingsWindowController.fixedContentSize.width,
            height: SidebarSettingsWindowController.fixedContentSize.height
        )
        .ignoresSafeArea()
        .preferredColorScheme(self.resolvedColorScheme)
        .tint(accent)
        .environment(\.locale, AppLanguage.current.locale)
    }
    
    
    private func sidebarPane(isDark: Bool, accent: Color, onAccent: Color) -> some View {
        ZStack(alignment: .topLeading) {
            SidebarVisualEffectBackdrop()
                .ignoresSafeArea()
            
            VStack(alignment: .leading, spacing: 0) {
                Spacer().frame(height: 36)
                
                self.sidebarSearchField(isDark: isDark)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        if self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                self.profileHeroRow(isDark: isDark, accent: accent, onAccent: onAccent)
                                self.teamQuickRow(isDark: isDark, accent: accent, onAccent: onAccent)
                            }
                            
                            ForEach(Array(SettingsDesignTokens.sidebarClusters.enumerated()), id: \.offset) { _, cluster in
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(cluster) { item in
                                        self.sidebarRow(item, isDark: isDark, accent: accent, onAccent: onAccent)
                                    }
                                }
                            }
                        } else {
                            let matches = self.filteredSearchItems
                            if matches.isEmpty {
                                Text(AppLanguage.text("无匹配设置", en: "No Matching Settings"))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.top, 28)
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(matches) { item in
                                        self.sidebarRow(item, isDark: isDark, accent: accent, onAccent: onAccent)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 16)
                    .animation(.spring(response: 0.25, dampingFraction: 0.86), value: self.searchQuery)
                }
            }
        }
        .frame(width: SettingsDesignTokens.sidebarWidth)
    }
    
    
    private func sidebarSearchField(isDark: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            
            TextField(AppLanguage.text("搜索", en: "Search"), text: self.$searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit {
                    if let first = self.filteredSearchItems.first {
                        self.selectItem(first)
                    }
                }
            
            if !self.searchQuery.isEmpty {
                Button {
                    self.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(isDark ? 0.08 : 0.06))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(isDark ? 0.10 : 0.06), lineWidth: 0.5)
                )
        )
    }
    
    
    private func profileHeroRow(isDark: Bool, accent: Color, onAccent: Color) -> some View {
        let item = SidebarSettingsItem.profile
        let isSelected = (self.state.selectedItem == item)
        let isHovered = (self.hoveredItem == item)
        let profile = self.userProfile.activeProfile
        
        return Button {
            self.selectItem(item)
        } label: {
            HStack(spacing: 10) {
                UserAvatarCircleView(profile: profile, size: 38)
                
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(profile.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isSelected ? onAccent : Color.primary)
                        .lineLimit(1)
                    Text(AppLanguage.text("本地账户", en: "Local Account"))
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? onAccent.opacity(0.85) : Color.secondary)
                        .lineLimit(1)
                }
                
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                self.sidebarSelectionPill(isSelected: isSelected, isHovered: isHovered, isDark: isDark, accent: accent, cornerRadius: 10)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressButtonStyle())
        .onHover { hovering in
            self.hoveredItem = hovering ? item : (self.hoveredItem == item ? nil : self.hoveredItem)
        }
    }
    
    
    private func teamQuickRow(isDark: Bool, accent: Color, onAccent: Color) -> some View {
        let item = SidebarSettingsItem.bots
        let isSelected = (self.state.selectedItem == item)
        let isHovered = (self.hoveredItem == item)
        
        return Button {
            self.selectItem(item)
        } label: {
            HStack(spacing: 9) {
                SettingsSidebarTeamAvatarsView(isSelected: isSelected)
                
                Text(item.sidebarDisplayTitle)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? onAccent : Color.primary)
                    .lineLimit(1)
                
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .background {
                self.sidebarSelectionPill(isSelected: isSelected, isHovered: isHovered, isDark: isDark, accent: accent, cornerRadius: 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressButtonStyle())
        .onHover { hovering in
            self.hoveredItem = hovering ? item : (self.hoveredItem == item ? nil : self.hoveredItem)
        }
    }
    
    
    @ViewBuilder
    private func sidebarSelectionPill(
        isSelected: Bool,
        isHovered: Bool,
        isDark: Bool,
        accent: Color,
        cornerRadius: CGFloat
    ) -> some View {
        if isSelected {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(isDark ? 0.90 : 0.96),
                            accent.opacity(isDark ? 0.78 : 0.86),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(isDark ? 0.25 : 0.08), radius: 2, y: 1)
                .matchedGeometryEffect(id: "sidebarActiveTab", in: self.sidebarSelectionNamespace)
        } else if isHovered {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.045))
        }
    }
    
    
    private func detailPane(isDark: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            self.contentBackground.ignoresSafeArea()
            
            VStack(alignment: .leading, spacing: 0) {
                self.detailHeader(isDark: isDark)
                
                Rectangle()
                    .fill(isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.07))
                    .frame(height: 0.5)
                
                Group {
                    switch self.state.selectedItem {
                        case .keyBindings:
                            KeyBindingsSettingsView(usesFlexibleFrame: true)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        case .appearance:
                            SidebarAppearanceContainerPane(settingsState: self.state)
                        case .memory:
                            MemoryStarMapSettingsView()
                                .frame(width: SettingsDesignTokens.detailWidth)
                                .frame(maxHeight: .infinity)
                        default:
                            ScrollView {
                                self.detailContent
                                    .padding(.horizontal, SettingsDesignTokens.contentPadding)
                                    .padding(.top, 20)
                                    .padding(.bottom, 28)
                                    .frame(width: SettingsDesignTokens.detailWidth, alignment: .topLeading)
                            }
                            .frame(width: SettingsDesignTokens.detailWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
                .id(self.state.selectedItem)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: self.navigationDirection * 10)),
                    removal: .opacity.combined(with: .offset(y: -self.navigationDirection * 6))
                ))
                .clipped()
            }
        }
        .frame(width: SettingsDesignTokens.detailWidth)
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: self.state.selectedItem)
    }
    
    
    private func detailHeader(isDark: Bool) -> some View {
        let gradient = self.state.selectedItem.iconGradient
        return HStack(spacing: 10) {
            SettingsSquircleBadge(
                symbolName: self.state.selectedItem.symbolName,
                topColor: gradient.top,
                bottomColor: gradient.bottom,
                size: 24,
                isSelected: true
            )
            .symbolEffect(.bounce.byLayer, value: self.state.selectedItem)
            
            Text(self.state.selectedItem.title)
                .font(.system(size: 16, weight: .semibold))
                .contentTransition(.interpolate)
            
            Spacer()
            
            if let dbStatusMessage = self.dbStatusMessage {
                Text(dbStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(isDark ? 0.08 : 0.05), in: Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .padding(.horizontal, SettingsDesignTokens.contentPadding + SettingsDesignTokens.cardHorizontalInset)
        .frame(height: 54)
        .background(.ultraThinMaterial)
        .background(self.contentBackground.opacity(0.65))
    }
    
    
    @ViewBuilder
    private func sidebarRow(_ item: SidebarSettingsItem, isDark: Bool, accent: Color, onAccent: Color) -> some View {
        let isSelected = (self.state.selectedItem == item)
        let isHovered = (self.hoveredItem == item)
        let gradient = item.iconGradient
        
        Button {
            self.selectItem(item)
        } label: {
            HStack(spacing: 9) {
                SettingsSquircleBadge(
                    symbolName: item.symbolName,
                    topColor: gradient.top,
                    bottomColor: gradient.bottom,
                    size: 22,
                    isSelected: isSelected
                )
                
                Text(item.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? onAccent : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 30)
            .background {
                self.sidebarSelectionPill(isSelected: isSelected, isHovered: isHovered, isDark: isDark, accent: accent, cornerRadius: 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressButtonStyle())
        .onHover { hovering in
            self.hoveredItem = hovering ? item : (self.hoveredItem == item ? nil : self.hoveredItem)
        }
    }
    
    
    @ViewBuilder
    private var detailContent: some View {
        switch self.state.selectedItem {
            case .profile:
                SidebarProfileSettingsPane(
                    onExportDatabase: { self.exportLocalDatabase() },
                    onImportDatabase: { self.importLocalDatabase() },
                    onResetAllConfiguration: { self.confirmResetAllLocalConfiguration() },
                    refreshRevision: self.databaseRefreshRevision,
                    isMigrating: self.isMigratingDatabase,
                    migrationStatus: self.dbStatusMessage
                )
            case .general:
                SidebarGeneralSettingsPane()
            case .appearance:
                EmptyView()
            case .typography:
                SidebarTypographySettingsPane()
            case .editing:
                SidebarEditingSettingsPane()
            case .models:
                AIModelsSettingsView()
            case .bots:
                AIBotsSettingsView(settingsState: self.state)
            case .memory:
                EmptyView()
            case .scheduledTasks:
                ScheduledAIOrganizeSettingsCard()
            case .keyBindings:
                EmptyView()
            case .pass:
                CotPassSettingsView()
        }
    }
    
    
    private static let archiveByteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter
    }()
    
    
    private func exportLocalDatabase() {
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = "cot-backup-\(AnalyticsManager.dateKey()).\(MigrationArchiveService.archiveExtension)"
        if let backupType = UTType(filenameExtension: MigrationArchiveService.archiveExtension) {
            savePanel.allowedContentTypes = [backupType]
        }
        savePanel.canCreateDirectories = true
        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            Task { @MainActor in
                self.isMigratingDatabase = true
                defer { self.isMigratingDatabase = false }
                do {
                    let result = try await MigrationArchiveService.exportArchive(from: .shared, to: url)
                    let sizeText = Self.archiveByteFormatter.string(fromByteCount: result.archiveBytes)
                    self.setTemporaryStatus(AppLanguage.text("已导出 \(sizeText)", en: "Exported \(sizeText)"))
                } catch {
                    self.setTemporaryStatus(AppLanguage.text("导出失败：\(error.localizedDescription)", en: "Export failed: \(error.localizedDescription)"))
                }
            }
        }
    }
    
    
    private func importLocalDatabase() {
        let openPanel = NSOpenPanel()
        openPanel.allowsMultipleSelection = false
        var allowed: [UTType] = []
        for ext in [MigrationArchiveService.archiveExtension, "sqlite3", "sqlite", "db"] {
            if let type = UTType(filenameExtension: ext) {
                allowed.append(type)
            }
        }
        if !allowed.isEmpty {
            openPanel.allowedContentTypes = allowed
        }
        openPanel.begin { response in
            guard response == .OK, let url = openPanel.url else { return }
            Task { @MainActor in
                self.isMigratingDatabase = true
                defer { self.isMigratingDatabase = false }
                do {
                    _ = try await MigrationArchiveService.importArchive(from: url, into: .shared)
                    self.databaseRefreshRevision &+= 1
                    self.setTemporaryStatus(AppLanguage.text("已还原本地数据", en: "Restored backup"))
                } catch {
                    self.setTemporaryStatus(AppLanguage.text("导入失败：\(error.localizedDescription)", en: "Import failed: \(error.localizedDescription)"))
                }
            }
        }
    }
    
    
    private func confirmResetAllLocalConfiguration() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = AppLanguage.text("清除所有本地配置与数据？", en: "Reset All Local Data?")
        alert.informativeText = AppLanguage.text(
            "将清空本地文档、记忆、API 网关、Bot 配置、素材库、主题与壁纸设置（系统会自动留存一份安全快照），便于随后直接原样导入其他设备的迁移包。",
            en: "This wipes all local documents, memories, API gateways, bots, media, themes, and wallpapers after saving a safety snapshot."
        )
        alert.addButton(withTitle: AppLanguage.text("清除所有配置", en: "Reset All"))
        alert.addButton(withTitle: AppLanguage.text("取消", en: "Cancel"))
        
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor in
            self.isMigratingDatabase = true
            defer { self.isMigratingDatabase = false }
            do {
                _ = try await MigrationArchiveService.resetAllLocalData(database: .shared)
                self.databaseRefreshRevision &+= 1
                self.setTemporaryStatus(AppLanguage.text("已清除全部本地配置", en: "Reset complete"))
            } catch {
                self.setTemporaryStatus(AppLanguage.text("清除失败：\(error.localizedDescription)", en: "Reset failed: \(error.localizedDescription)"))
            }
        }
    }
    
    
    private func setTemporaryStatus(_ msg: String) {
        withAnimation(CotMotion.resolve(CotMotion.micro)) {
            self.dbStatusMessage = msg
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            await MainActor.run {
                if self.dbStatusMessage == msg {
                    withAnimation(CotMotion.resolve(CotMotion.snappy)) {
                        self.dbStatusMessage = nil
                    }
                }
            }
        }
    }
}
