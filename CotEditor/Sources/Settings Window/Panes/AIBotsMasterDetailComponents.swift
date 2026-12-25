//
//  AIBotsMasterDetailComponents.swift
//
//  CotEditor
//  https://coteditor.com
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SelectedBotTarget: Equatable, Hashable {
    case builtIn(AIBotID)
    case custom(String)
    
    var botIDString: String {
        switch self {
            case .builtIn(let id): id.rawValue
            case .custom(let id): id
        }
    }
}


struct BotsGlobalProactiveCard: View {
    
    @State private var database = CotLocalDatabase.shared
    @State private var proactiveEnabled: Bool = true
    @State private var dndEnabled: Bool = true
    @State private var dndStartHour: Int = 23
    @State private var dndEndHour: Int = 8
    
    var body: some View {
        SettingsGroupCard(title: AppLanguage.text("主动消息", en: "Proactive Messaging")) {
            SettingsItemRow(label: AppLanguage.text("允许 Bot 主动发消息", en: "Allow Proactive DMs")) {
                Toggle("", isOn: self.$proactiveEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: self.proactiveEnabled) { _, next in
                        self.database.set(next ? "true" : "false", forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled)
                    }
            }
            
            Divider().padding(.leading, 14)
            
            HStack(alignment: .center, spacing: 10) {
                Text(AppLanguage.text("免打扰", en: "Quiet Hours"))
                    .font(.system(size: 13))
                
                Spacer(minLength: 8)
                
                if self.dndEnabled {
                    Picker("", selection: self.$dndStartHour) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(Self.hourLabel(hour))
                                .font(.system(size: 12).monospacedDigit())
                                .tag(hour)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 76)
                    .onChange(of: self.dndStartHour) { _, next in
                        self.database.set("\(next)", forKey: CotLocalDatabase.ConfigKey.proactiveDndStartHour)
                    }
                    
                    Text("→")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    
                    Picker("", selection: self.$dndEndHour) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(Self.hourLabel(hour))
                                .font(.system(size: 12).monospacedDigit())
                                .tag(hour)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 76)
                    .onChange(of: self.dndEndHour) { _, next in
                        self.database.set("\(next)", forKey: CotLocalDatabase.ConfigKey.proactiveDndEndHour)
                    }
                }
                
                Toggle("", isOn: self.$dndEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: self.dndEnabled) { _, next in
                        self.database.set(next ? "true" : "false", forKey: CotLocalDatabase.ConfigKey.proactiveDndEnabled)
                    }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .onAppear {
            self.loadSettings()
        }
    }
    
    
    private func loadSettings() {
        let enabledRaw = self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveMessagingEnabled, default: "true")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let dndRaw = self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndEnabled, default: "true")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self.proactiveEnabled = (enabledRaw != "false" && enabledRaw != "0")
        self.dndEnabled = (dndRaw != "false" && dndRaw != "0")
        self.dndStartHour = Int(self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndStartHour, default: "23")) ?? 23
        self.dndEndHour = Int(self.database.string(forKey: CotLocalDatabase.ConfigKey.proactiveDndEndHour, default: "8")) ?? 8
    }
    
    
    private static func hourLabel(_ hour: Int) -> String {
        let h = ((hour % 24) + 24) % 24
        return String(format: "%02d:00", h)
    }
}


struct BotMasterListSidebar: View {
    
    @Binding var selectedTarget: SelectedBotTarget
    let builtInBots: [AIBotID]
    let customBots: [CustomBotProfile]
    let botStore: AIBotStore
    let cardSurface: Color
    let cardBorder: Color
    let onCreateBot: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    self.sectionHeader(AppLanguage.text("总管", en: "Butler"))
                    self.builtInRow(.butler)
                    
                    self.sectionHeader(AppLanguage.text("内置", en: "Built-in"))
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(self.builtInBots.filter { $0 != .butler }) { botID in
                            self.builtInRow(botID)
                        }
                    }
                    
                    if !self.customBots.isEmpty {
                        self.sectionHeader(AppLanguage.text("自定义", en: "Custom"))
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(self.customBots) { custom in
                                BotMasterRow(
                                    title: custom.name,
                                    accentHex: custom.accentHex,
                                    avatarImage: self.botStore.resolvedAvatarImage(forBotID: custom.id, pointSize: 128),
                                    isSelected: self.selectedTarget == .custom(custom.id),
                                    isEnabled: custom.isEnabled,
                                    onSelect: { self.selectedTarget = .custom(custom.id) }
                                )
                            }
                        }
                    }
                }
                .padding(8)
            }
            
            Divider()
            
            Button(action: self.onCreateBot) {
                Label(AppLanguage.text("新建 Bot", en: "New Bot"), systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
        .frame(width: 172)
        .background(self.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(self.cardBorder, lineWidth: 1))
    }
    
    
    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 2)
    }
    
    
    @ViewBuilder
    private func builtInRow(_ botID: AIBotID) -> some View {
        let cfg = self.botStore.config(for: botID)
        BotMasterRow(
            title: self.botStore.resolvedName(for: botID),
            accentHex: botID.accentHex,
            avatarImage: self.botStore.resolvedAvatarImage(for: botID, pointSize: 128),
            isSelected: self.selectedTarget == .builtIn(botID),
            isEnabled: cfg.isEnabled,
            onSelect: { self.selectedTarget = .builtIn(botID) }
        )
    }
}


private struct BotMasterRow: View {
    
    let title: String
    let accentHex: String
    let avatarImage: NSImage?
    let isSelected: Bool
    let isEnabled: Bool
    let onSelect: () -> Void
    
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    
    var body: some View {
        let isDark = (self.colorScheme == .dark)
        let accent = Color(hexString: self.accentHex)
        let fillColor: Color = if self.isSelected {
            Color.primary.opacity(isDark ? 0.12 : 0.08)
        } else if self.isHovered {
            Color.primary.opacity(isDark ? 0.06 : 0.04)
        } else {
            .clear
        }
        
        Button(action: self.onSelect) {
            HStack(spacing: 8) {
                ZStack {
                    if let avatarImage {
                        Image(nsImage: avatarImage)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(accent.opacity(0.16))
                        Text(String(self.title.prefix(1)))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .opacity(self.isEnabled ? 1.0 : 0.45)
                
                Text(self.title)
                    .font(.system(size: 12.5, weight: self.isSelected ? .semibold : .regular))
                    .foregroundStyle(self.isEnabled ? .primary : .secondary)
                    .lineLimit(1)
                
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 30)
            .background(fillColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { self.isHovered = $0 }
    }
}


struct BotProactiveLevelRow: View {
    
    @Binding var proactiveLevel: BotProactiveLevel
    let onProactiveChanged: (BotProactiveLevel) -> Void
    
    var body: some View {
        HStack(spacing: 8) {
            Text(AppLanguage.text("主动频率", en: "Proactive"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            
            Picker("", selection: self.$proactiveLevel) {
                ForEach(BotProactiveLevel.allCases, id: \.self) { level in
                    Text(level.displayName).tag(level)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .onChange(of: self.proactiveLevel) { _, next in
                self.onProactiveChanged(next)
            }
        }
    }
}


struct BotModelOverrideMenuRow: View {
    
    @Binding var endpointID: UUID?
    @Binding var modelOverride: String
    let gatewayGroups: [AIBotStore.SelectableGatewayGroup]
    let cardBorder: Color
    let isRefreshingModels: Bool
    let onChanged: () -> Void
    let onRefreshModels: () -> Void
    
    private var activeGatewayGroup: AIBotStore.SelectableGatewayGroup? {
        self.gatewayGroups.first(where: \.isActive) ?? self.gatewayGroups.first
    }
    
    private var selectedModelLabel: String {
        let defaultModel = self.activeGatewayGroup?.profile.displayModel ?? AIProvider.openCodeGo.defaultModel
        let trimmedOverride = self.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedOverride.isEmpty {
            return AppLanguage.text("默认 (\(defaultModel))", en: "Default (\(defaultModel))")
        }
        return trimmedOverride
    }
    
    var body: some View {
        let activeGatewayTitle = self.activeGatewayGroup?.title ?? "API 网关"
        let defaultModel = self.activeGatewayGroup?.profile.displayModel ?? AIProvider.openCodeGo.defaultModel
        HStack(spacing: 8) {
            Text(AppLanguage.text("模型", en: "Model"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            
            Menu {
                let isFollowingDefault = (self.endpointID == nil && self.modelOverride.isEmpty)
                Button {
                    self.endpointID = nil
                    self.modelOverride = ""
                    self.onChanged()
                } label: {
                    Text(isFollowingDefault
                         ? "✓  跟随 \(activeGatewayTitle) 默认 (\(defaultModel))"
                         : "跟随 \(activeGatewayTitle) 默认 (\(defaultModel))")
                }
                
                ForEach(self.gatewayGroups) { group in
                    if !group.models.isEmpty {
                        Divider()
                        Section(group.title) {
                            ForEach(group.models, id: \.self) { modelID in
                                let picked = (self.modelOverride == modelID
                                              && (self.endpointID == group.profile.id || (self.endpointID == nil && group.isActive)))
                                Button(picked ? "✓  \(modelID)" : modelID) {
                                    self.endpointID = group.profile.id
                                    self.modelOverride = modelID
                                    self.onChanged()
                                }
                            }
                        }
                    }
                }
                
                Divider()
                Button(self.isRefreshingModels ? "正在刷新模型…" : "刷新模型列表") {
                    self.onRefreshModels()
                }
                .disabled(self.isRefreshingModels)
            } label: {
                HStack(spacing: 6) {
                    Text(self.selectedModelLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(self.cardBorder, lineWidth: 0.75)
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            
            Button(action: self.onRefreshModels) {
                Text(self.isRefreshingModels
                     ? AppLanguage.text("刷新中", en: "Fetching")
                     : AppLanguage.text("刷新", en: "Refresh"))
                    .font(.system(size: 12))
            }
            .controlSize(.small)
            .disabled(self.isRefreshingModels)
        }
    }
}


struct CustomBotInspectorView: View {
    
    let customBot: CustomBotProfile
    let cardSurface: Color
    let cardBorder: Color
    
    @State private var botStore = AIBotStore.shared
    @State private var nameDraft: String = ""
    @State private var personaDraft: String = ""
    @State private var proactiveLevel: BotProactiveLevel = .off
    @State private var isEnabled: Bool = true
    @State private var endpointID: UUID? = nil
    @State private var modelOverride: String = ""
    @State private var avatarAssetID: String? = nil
    @State private var avatarArtworkID: String? = nil
    @State private var pendingAvatarData: Data? = nil
    @State private var previewImage: NSImage? = nil
    @State private var gatewayGroups: [AIBotStore.SelectableGatewayGroup] = []
    @State private var isShowingAvatarPicker = false
    @State private var isMoreExpanded = false
    @State private var isRefreshingModels = false
    @State private var savedBannerVisible = false
    
    private var displayedName: String {
        let clean = self.nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? self.customBot.name : clean
    }
    
    private var displayedPortrait: NSImage? {
        self.previewImage ?? self.botStore.resolvedAvatarImage(forBotID: self.customBot.id, pointSize: 128)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsGroupCard(title: AppLanguage.text("基本设置", en: "Profile")) {
                VStack(alignment: .leading, spacing: 12) {
                    self.avatarHeaderRow
                    Divider()
                    self.nameRow
                    self.personaRow
                    BotProactiveLevelRow(proactiveLevel: self.$proactiveLevel) { _ in
                        self.savedBannerVisible = false
                    }
                    Divider()
                    self.saveBar
                }
                .padding(12)
            }
            
            SettingsGroupCard(title: nil) {
                DisclosureGroup(AppLanguage.text("更多设置", en: "More"), isExpanded: self.$isMoreExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        BotModelOverrideMenuRow(
                            endpointID: self.$endpointID,
                            modelOverride: self.$modelOverride,
                            gatewayGroups: self.gatewayGroups,
                            cardBorder: self.cardBorder,
                            isRefreshingModels: self.isRefreshingModels,
                            onChanged: { self.savedBannerVisible = false },
                            onRefreshModels: { Task { await self.refreshModels() } }
                        )
                        
                        Divider()
                        
                        HStack {
                            Button(AppLanguage.text("删除此智能体", en: "Delete Bot"), role: .destructive) {
                                self.botStore.deleteCustomBot(id: self.customBot.id)
                            }
                            .controlSize(.small)
                            Spacer()
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 12.5, weight: .medium))
                .padding(12)
            }
        }
        .task(id: self.customBot.id) {
            self.loadInitialState()
        }
    }
    
    
    private var avatarHeaderRow: some View {
        let accent = Color(hexString: self.customBot.accentHex)
        let shownName = self.displayedName
        return HStack(spacing: 12) {
            ZStack {
                if let portrait = self.displayedPortrait {
                    Image(nsImage: portrait)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else {
                    accent.opacity(0.16)
                    Text(String(shownName.prefix(1)))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(self.cardBorder, lineWidth: 0.75)
            )
            
            VStack(alignment: .leading, spacing: 6) {
                Text(shownName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    Button(AppLanguage.text("上传头像", en: "Upload")) {
                        self.pickLocalAvatar()
                    }
                    .controlSize(.small)
                    
                    Button(AppLanguage.text("头像库", en: "Library")) {
                        self.isShowingAvatarPicker.toggle()
                    }
                    .controlSize(.small)
                    .popover(isPresented: self.$isShowingAvatarPicker, arrowEdge: .bottom) {
                        AvatarLibraryPickerPopover { asset in
                            self.avatarAssetID = asset.id
                            self.avatarArtworkID = nil
                            self.pendingAvatarData = nil
                            self.previewImage = UserMediaLibraryStore.shared.thumbnailImage(for: asset, maxPixelSize: 320)
                            self.savedBannerVisible = false
                            self.isShowingAvatarPicker = false
                        }
                    }
                }
            }
            
            Spacer(minLength: 6)
            
            Toggle("", isOn: self.$isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: self.isEnabled) { _, next in
                    var updated = self.customBot
                    updated.isEnabled = next
                    self.botStore.updateCustomBot(updated)
                }
        }
    }
    
    
    private var nameRow: some View {
        HStack(spacing: 8) {
            Text(AppLanguage.text("名称", en: "Name"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            
            TextField(AppLanguage.text("智能体名称", en: "Bot Name"), text: self.$nameDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .onChange(of: self.nameDraft) { _, _ in
                    self.savedBannerVisible = false
                }
        }
    }
    
    
    private var personaRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AppLanguage.text("人设", en: "Persona"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            
            ZStack(alignment: .topLeading) {
                TextEditor(text: self.$personaDraft)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .onChange(of: self.personaDraft) { _, _ in
                        self.savedBannerVisible = false
                    }
                if self.personaDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(AppLanguage.text("性格、语气与边界", en: "Personality and tone"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 88)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(self.cardBorder, lineWidth: 0.8))
        }
    }
    
    
    private var saveBar: some View {
        HStack(spacing: 10) {
            Spacer()
            if self.savedBannerVisible {
                Text(AppLanguage.text("已保存", en: "Saved"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            Button(AppLanguage.text("保存", en: "Save")) {
                self.commitChanges()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(self.nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
    
    
    private func loadInitialState() {
        let preferred = self.customBot.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        self.nameDraft = preferred.isEmpty ? self.customBot.name : preferred
        self.personaDraft = self.customBot.personaPrompt
        self.proactiveLevel = self.customBot.proactiveLevel
        self.isEnabled = self.customBot.isEnabled
        self.endpointID = self.customBot.endpointID
        self.modelOverride = self.customBot.modelOverride
        self.avatarAssetID = self.customBot.avatarAssetID
        self.avatarArtworkID = self.customBot.avatarArtworkID
        self.pendingAvatarData = nil
        self.previewImage = nil
        self.savedBannerVisible = false
        self.gatewayGroups = self.botStore.selectableGatewayGroups()
    }
    
    
    private func pickLocalAvatar() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                let loaded: (data: Data, preview: NSImage)? = await Task.detached(priority: .userInitiated) {
                    guard let preview = ImageDownsamplingCache.downsample(from: url, maxPointSize: 192, scale: 2.0),
                          let png = UserProfileManager.processedAvatarPNGData(from: preview)
                    else { return nil }
                    return (png, preview)
                }.value
                guard let loaded else { return }
                await MainActor.run {
                    self.pendingAvatarData = loaded.data
                    self.avatarAssetID = nil
                    self.avatarArtworkID = nil
                    self.previewImage = loaded.preview
                    self.savedBannerVisible = false
                }
            }
        }
    }
    
    
    private func commitChanges() {
        let cleanName = self.nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        var updated = self.customBot
        updated.name = cleanName
        updated.nickname = cleanName
        updated.personaPrompt = self.personaDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.proactiveLevel = self.proactiveLevel
        updated.isEnabled = self.isEnabled
        updated.endpointID = self.endpointID
        updated.modelOverride = self.modelOverride
        updated.avatarAssetID = self.avatarAssetID
        updated.avatarArtworkID = self.avatarArtworkID
        if let pendingAvatarData,
           let rawImg = ImageDownsamplingCache.downsample(from: pendingAvatarData, maxPointSize: 256, scale: 2.0),
           let png = UserProfileManager.processedAvatarPNGData(from: rawImg)
        {
            updated.avatarBase64 = png.base64EncodedString()
        }
        self.botStore.updateCustomBot(updated)
        self.pendingAvatarData = nil
        self.previewImage = nil
        withAnimation(CotMotion.resolve(CotMotion.micro)) {
            self.savedBannerVisible = true
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            await MainActor.run {
                withAnimation(CotMotion.resolve(CotMotion.snappy)) {
                    self.savedBannerVisible = false
                }
            }
        }
    }
    
    
    private func refreshModels() async {
        self.isRefreshingModels = true
        defer { self.isRefreshingModels = false }
        let target = self.gatewayGroups.first(where: { $0.profile.id == self.endpointID })?.profile
            ?? self.gatewayGroups.first(where: \.isActive)?.profile
        _ = try? await self.botStore.refreshGatewayModels(for: target)
        self.gatewayGroups = self.botStore.selectableGatewayGroups()
    }
}
