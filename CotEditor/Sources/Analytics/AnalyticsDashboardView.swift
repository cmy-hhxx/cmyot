//
//  AnalyticsDashboardView.swift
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
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import Vision

// MARK: - Window / Settings Entry Points

/// Routes dashboard presentation requests into the active editor window (never opens a standalone window).
@MainActor final class AnalyticsDashboardWindowController {
    
    static let shared = AnalyticsDashboardWindowController()
    
    
    private init() {}
    
    
    func showWindow(_ sender: Any?) {
        
        self.showInWindow(preferredWindow: (sender as? NSWindow) ?? NSApp.mainWindow)
    }
    
    
    func showInWindow(preferredWindow: NSWindow? = nil) {
        
        AnalyticsManager.shared.flushPendingStats()
        AnalyticsManager.shared.reloadFromDatabase()
        
        if let activeWC = self.resolveDocumentWindowController(preferredWindow: preferredWindow),
           let contentVC = activeWC.workspaceContentViewController
        {
            contentVC.showInWindowCenter(.dashboard)
            activeWC.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        
        if let controller = NSDocumentController.shared as? DocumentController {
            _ = try? controller.openUntitledDocumentAndDisplay(true)
            if let activeWC = self.resolveDocumentWindowController(preferredWindow: nil),
               let contentVC = activeWC.workspaceContentViewController
            {
                contentVC.showInWindowCenter(.dashboard)
                activeWC.window?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
    
    
    func openDocument(_ record: StoredDocumentRecord, preferredWindow: NSWindow? = nil) {
        
        if let activeWC = self.resolveDocumentWindowController(preferredWindow: preferredWindow),
           let docVC = activeWC.workspaceContentViewController?.documentViewController
        {
            docVC.openStoredDocumentRecord(record)
            activeWC.workspaceContentViewController?.hideInWindowCenter()
            activeWC.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
    
    
    /// Closes the in-window Analytics Dashboard, cancels all in-flight refresh tasks, and releases decoded hero surfaces.
    func closeInWindow(preferredWindow: NSWindow? = nil) {
        
        AnalyticsManager.shared.cancelInFlightRefreshTasks()
        DashboardHeroCoverStore.shared.releaseDecodedImage()
        if let activeWC = self.resolveDocumentWindowController(preferredWindow: preferredWindow),
           let contentVC = activeWC.workspaceContentViewController,
           contentVC.activeCenter == .dashboard
        {
            contentVC.hideInWindowCenter()
        }
    }
    
    
    private func resolveDocumentWindowController(preferredWindow: NSWindow?) -> DocumentWindowController? {
        
        if let wc = preferredWindow?.windowController as? DocumentWindowController {
            return wc
        }
        if let wc = NSApp.mainWindow?.windowController as? DocumentWindowController {
            return wc
        }
        return NSApp.orderedWindows
            .compactMap { $0.windowController as? DocumentWindowController }
            .first
    }
}


/// Settings pane wrapper matching the unified Settings pane proportions.
struct DashboardSettingsView: View {
    
    var body: some View {
        
        AnalyticsDashboardView(isEmbeddedInSettings: true)
            .frame(width: SettingsPaneLayout.width, height: SettingsPaneLayout.height)
    }
}


// MARK: - Sub-Layer Escape Coordination

private struct WorkspaceCenterEscRegisterKey: EnvironmentKey {
    static let defaultValue: (@MainActor ((() -> Bool)?) -> Void)? = nil
}

extension EnvironmentValues {
    var registerWorkspaceCenterEscPop: (@MainActor ((() -> Bool)?) -> Void)? {
        get { self[WorkspaceCenterEscRegisterKey.self] }
        set { self[WorkspaceCenterEscRegisterKey.self] = newValue }
    }
}


// MARK: - Design Tokens & Snapshot

enum DashMotion {
    
    static var isReducedMotion: Bool { AnimationConstants.isReducedMotionEnabled }
    
    static func resolve(_ animation: Animation) -> Animation? {
        CotMotion.resolve(animation)
    }
    
    static let quick = CotMotion.micro
    static let standard = CotMotion.snappy
    static let travel = CotMotion.snappy
    static let sunburst = CotMotion.smooth
    static let springCard = CotMotion.smooth
    static let press = CotMotion.micro
    static let chartReveal = CotMotion.gentle
    static let staggeredEntrance = CotMotion.snappy
    static let pageTransition: AnyTransition = .opacity
}


/// Apple HIG concentric corner-radius hierarchy (`outerRadius == innerRadius + inset`)
/// ensuring unified, lightweight curvature across the photo backdrop stage and bento cards.
nonisolated enum DashboardCornerMetrics {
    
    static func unifiedOuterRadius(compact: Bool) -> CGFloat {
        compact ? 20 : 24
    }
    
    static func unifiedInset(compact: Bool) -> CGFloat {
        compact ? 8 : 10
    }
    
    static func innerCardRadius(compact: Bool) -> CGFloat {
        Self.unifiedOuterRadius(compact: compact) - Self.unifiedInset(compact: compact)
    }
    
    static func row2CardRadius(compact: Bool) -> CGFloat {
        compact ? 16 : 18
    }
    
    static let nestedWellRadius: CGFloat = 8
    static let newsMiniCardRadius: CGFloat = 10
    static let newsCoverRadius: CGFloat = 7
}


/// Cohesive neutral-graphite & adaptive-ink design system shared across the Dashboard and NEWS reader.
struct DashPalette: Sendable, Equatable {
    
    let tokens: StudioColorTokens
    let editorialSurface: Color
    let chartSeries: [Color]
    let secondaryInk: Color
    let mutedInk: Color
    let statusPositive: Color
    
    init(_ scheme: ColorScheme, imageTone: DashboardImageTone? = nil) {
        let isDark = (scheme == .dark)
        let built = Self.resolvedTokens(isDark: isDark, imageTone: imageTone)
        self.tokens = built.tokens
        self.editorialSurface = built.editorialSurface
        self.chartSeries = built.chartSeries
        if isDark {
            self.secondaryInk = Color(red: 0.604, green: 0.635, blue: 0.706) // #9AA2B4
            self.mutedInk = Color(red: 0.455, green: 0.490, blue: 0.565)     // #747D90
            self.statusPositive = built.tokens.heat3
        } else {
            self.secondaryInk = Color(red: 0.306, green: 0.337, blue: 0.408) // #4E5668
            self.mutedInk = Color(red: 0.451, green: 0.486, blue: 0.561)     // #737C8F
            self.statusPositive = built.tokens.heat3
        }
    }
    
    static func editorialTokens(isDark: Bool) -> StudioColorTokens {
        Self.resolvedTokens(isDark: isDark, imageTone: nil).tokens
    }
    
    static func resolvedTokens(
        isDark: Bool,
        imageTone: DashboardImageTone?
    ) -> (tokens: StudioColorTokens, editorialSurface: Color, chartSeries: [Color]) {
        let avgRGB = imageTone.map { ($0.average.red, $0.average.green, $0.average.blue) }
        return isDark
            ? Self.darkEditorialTokens(avgRGB: avgRGB, imageTone: imageTone)
            : Self.lightEditorialTokens(avgRGB: avgRGB, imageTone: imageTone)
    }
    
    private static func darkEditorialTokens(
        avgRGB: (Double, Double, Double)?,
        imageTone: DashboardImageTone?
    ) -> (tokens: StudioColorTokens, editorialSurface: Color, chartSeries: [Color]) {
        let baseCanvas = (0.0824, 0.0863, 0.1020) // #15161A
        let baseCard = (0.1098, 0.1176, 0.1412)   // #1C1E24
        let baseInset = (0.1333, 0.1451, 0.1765)  // #22252D
        let baseInsetHover = (0.1647, 0.1804, 0.2196) // #2A2E38
        
        let canvasRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseCanvas, $0, t: 0.07) } ?? baseCanvas
        let cardRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseCard, $0, t: 0.04) } ?? baseCard
        let insetRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseInset, $0, t: 0.05) } ?? baseInset
        let insetHoverRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseInsetHover, $0, t: 0.05) } ?? baseInsetHover
        let editorialRGB = DashboardImageColorExtractor.mixRGB(cardRGB, baseCard, t: 0.35)
        
        let canvas = Color(red: canvasRGB.0, green: canvasRGB.1, blue: canvasRGB.2)
        let card = Color(red: cardRGB.0, green: cardRGB.1, blue: cardRGB.2)
        let inset = Color(red: insetRGB.0, green: insetRGB.1, blue: insetRGB.2)
        let insetHover = Color(red: insetHoverRGB.0, green: insetHoverRGB.1, blue: insetHoverRGB.2)
        let editorialSurface = Color(red: editorialRGB.0, green: editorialRGB.1, blue: editorialRGB.2)
        
        let defaultAccentRGB = (0.3176, 0.6039, 0.9922) // #519AFD
        let harmonized = imageTone.flatMap {
            DashboardImageColorExtractor.harmonizedAccentRGB(from: $0.dominant, against: cardRGB, isDark: true)
        }
        let accentRGB = harmonized ?? defaultAccentRGB
        let seriesRGB = DashboardImageColorExtractor.harmonicSeriesRGB(
            from: accentRGB,
            secondary: imageTone?.secondary,
            against: cardRGB,
            isDark: true
        )
        let chartSeries = seriesRGB.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
        let accentTextRGB = DashboardImageColorExtractor.mixRGB(accentRGB, (1.0, 1.0, 1.0), t: 0.24)
        let secondaryAccRGB = seriesRGB.count > 1 ? seriesRGB[1] : DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.24)
        let paleAccRGB = DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.66)
        let emptyDotRGB = DashboardImageColorExtractor.mixRGB(cardRGB, insetHoverRGB, t: 0.55)
        
        let heat1RGB = DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.68)
        let heat2RGB = DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.38)
        let heat3RGB = accentRGB
        let heat4RGB = DashboardImageColorExtractor.mixRGB(accentRGB, (0.96, 0.98, 1.0), t: 0.32)
        
        let accent = Color(red: accentRGB.0, green: accentRGB.1, blue: accentRGB.2)
        let tokens = StudioColorTokens(
            isDark: true,
            canvasTop: canvas,
            canvasBottom: canvas,
            mistAccent: accent.opacity(0.10),
            card: card,
            cardShadow: .clear,
            inset: inset,
            insetHover: insetHover,
            hairline: Color.white.opacity(0.08),
            hairlineStrong: Color.white.opacity(0.17),
            topSpecular: Color.white.opacity(0.07),
            architecturalDot: Color.white.opacity(0.05),
            primaryInk: Color(red: 0.925, green: 0.937, blue: 0.961),
            accent: accent,
            accentText: Color(red: accentTextRGB.0, green: accentTextRGB.1, blue: accentTextRGB.2),
            onAccentInk: .white,
            secondaryAccent: Color(red: secondaryAccRGB.0, green: secondaryAccRGB.1, blue: secondaryAccRGB.2),
            paleAccent: Color(red: paleAccRGB.0, green: paleAccRGB.1, blue: paleAccRGB.2),
            emptyDot: Color(red: emptyDotRGB.0, green: emptyDotRGB.1, blue: emptyDotRGB.2),
            positivePillBg: accent.opacity(0.16),
            neutralPillBg: Color.white.opacity(0.07),
            heat1: Color(red: heat1RGB.0, green: heat1RGB.1, blue: heat1RGB.2),
            heat2: Color(red: heat2RGB.0, green: heat2RGB.1, blue: heat2RGB.2),
            heat3: Color(red: heat3RGB.0, green: heat3RGB.1, blue: heat3RGB.2),
            heat4: Color(red: heat4RGB.0, green: heat4RGB.1, blue: heat4RGB.2)
        )
        return (tokens, editorialSurface, chartSeries)
    }
    
    private static func lightEditorialTokens(
        avgRGB: (Double, Double, Double)?,
        imageTone: DashboardImageTone?
    ) -> (tokens: StudioColorTokens, editorialSurface: Color, chartSeries: [Color]) {
        let baseCanvas = (0.9569, 0.9608, 0.9686)     // #F4F5F7
        let baseCard = (0.9882, 0.9902, 0.9941)       // #FCFCFE
        let baseInset = (0.9490, 0.9569, 0.9686)      // #F2F4F7
        let baseInsetHover = (0.9137, 0.9255, 0.9451) // #E9ECF1
        
        let canvasRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseCanvas, $0, t: 0.04) } ?? baseCanvas
        let cardRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseCard, $0, t: 0.025) } ?? baseCard
        let insetRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseInset, $0, t: 0.04) } ?? baseInset
        let insetHoverRGB = avgRGB.map { DashboardImageColorExtractor.mixRGB(baseInsetHover, $0, t: 0.04) } ?? baseInsetHover
        let editorialRGB = DashboardImageColorExtractor.mixRGB(cardRGB, baseCard, t: 0.35)
        
        let canvas = Color(red: canvasRGB.0, green: canvasRGB.1, blue: canvasRGB.2)
        let card = Color(red: cardRGB.0, green: cardRGB.1, blue: cardRGB.2)
        let inset = Color(red: insetRGB.0, green: insetRGB.1, blue: insetRGB.2)
        let insetHover = Color(red: insetHoverRGB.0, green: insetHoverRGB.1, blue: insetHoverRGB.2)
        let editorialSurface = Color(red: editorialRGB.0, green: editorialRGB.1, blue: editorialRGB.2)
        
        let defaultAccentRGB = (0.1843, 0.4863, 0.9647) // #2F7CF6
        let harmonized = imageTone.flatMap {
            DashboardImageColorExtractor.harmonizedAccentRGB(from: $0.dominant, against: cardRGB, isDark: false)
        }
        let accentRGB = harmonized ?? defaultAccentRGB
        let seriesRGB = DashboardImageColorExtractor.harmonicSeriesRGB(
            from: accentRGB,
            secondary: imageTone?.secondary,
            against: cardRGB,
            isDark: false
        )
        let chartSeries = seriesRGB.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
        let accentTextRGB = DashboardImageColorExtractor.mixRGB(accentRGB, (0.04, 0.07, 0.13), t: 0.18)
        let secondaryAccRGB = seriesRGB.count > 1 ? seriesRGB[1] : DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.24)
        let paleAccRGB = DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.76)
        let emptyDotRGB = DashboardImageColorExtractor.mixRGB(cardRGB, insetHoverRGB, t: 0.65)
        
        let heat1RGB = DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.72)
        let heat2RGB = DashboardImageColorExtractor.mixRGB(accentRGB, cardRGB, t: 0.42)
        let heat3RGB = accentRGB
        let heat4RGB = DashboardImageColorExtractor.mixRGB(accentRGB, (0.03, 0.06, 0.12), t: 0.24)
        
        let accent = Color(red: accentRGB.0, green: accentRGB.1, blue: accentRGB.2)
        let tokens = StudioColorTokens(
            isDark: false,
            canvasTop: canvas,
            canvasBottom: canvas,
            mistAccent: accent.opacity(0.08),
            card: card,
            cardShadow: Color(red: 0.06, green: 0.08, blue: 0.12).opacity(0.035),
            inset: inset,
            insetHover: insetHover,
            hairline: Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.08),
            hairlineStrong: Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.16),
            topSpecular: Color.white.opacity(0.84),
            architecturalDot: Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.05),
            primaryInk: Color(red: 0.082, green: 0.098, blue: 0.133),
            accent: accent,
            accentText: Color(red: accentTextRGB.0, green: accentTextRGB.1, blue: accentTextRGB.2),
            onAccentInk: .white,
            secondaryAccent: Color(red: secondaryAccRGB.0, green: secondaryAccRGB.1, blue: secondaryAccRGB.2),
            paleAccent: Color(red: paleAccRGB.0, green: paleAccRGB.1, blue: paleAccRGB.2),
            emptyDot: Color(red: emptyDotRGB.0, green: emptyDotRGB.1, blue: emptyDotRGB.2),
            positivePillBg: accent.opacity(0.09),
            neutralPillBg: Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.05),
            heat1: Color(red: heat1RGB.0, green: heat1RGB.1, blue: heat1RGB.2),
            heat2: Color(red: heat2RGB.0, green: heat2RGB.1, blue: heat2RGB.2),
            heat3: Color(red: heat3RGB.0, green: heat3RGB.1, blue: heat3RGB.2),
            heat4: Color(red: heat4RGB.0, green: heat4RGB.1, blue: heat4RGB.2)
        )
        return (tokens, editorialSurface, chartSeries)
    }
    
    var canvasTop: Color { self.tokens.canvasTop }
    var canvasBottom: Color { self.tokens.canvasBottom }
    var card: Color { self.tokens.card }
    var cardShadow: Color { self.tokens.cardShadow }
    var inset: Color { self.tokens.inset }
    var insetHover: Color { self.tokens.insetHover }
    var hairline: Color { self.tokens.hairline }
    var hairlineStrong: Color { self.tokens.hairlineStrong }
    
    var pine: Color { self.tokens.primaryInk }
    var emerald: Color { self.tokens.accentText }
    var accentFill: Color { self.tokens.accent }
    var mint: Color { self.tokens.secondaryAccent }
    var paleMint: Color { self.tokens.paleAccent }
    var emptyDot: Color { self.tokens.emptyDot }
    
    
    func heat(_ level: Int) -> Color {
        switch level {
            case 4: self.tokens.heat4
            case 3: self.tokens.heat3
            case 2: self.tokens.heat2
            case 1: self.tokens.heat1
            default: self.emptyDot
        }
    }
    
    
    func toneColor(for tone: PersonalityTagTone) -> Color {
        switch tone {
            case .calm: self.tokens.accent
            case .sharp: self.tokens.secondaryAccent
            case .warm: self.tokens.isDark
                ? Color(red: 0.345, green: 0.620, blue: 0.745)
                : Color(red: 0.212, green: 0.478, blue: 0.612)
            case .playful: self.tokens.heat2
        }
    }
}


struct DashboardSnapshot {
    
    struct ChartDay: Identifiable, Sendable, Equatable {
        var id: String
        var date: Date
        var typed: Int
        var ai: Int
    }
    
    var snapshotVersion: Int
    var today: DailyWritingStats
    var days14: [ChartDay]
    var trendCurve14: MathematicalTrendCurveEngine.Result
    var aiTrendCurve14: MathematicalTrendCurveEngine.Result
    var yearlyHeatmap: YearlyHeatmapData
    var currentStreak: Int
    var availableYears: [Int]
    var aiTodayTotals: AIUsageTotals
    var ai30Totals: AIUsageTotals
    var aiModels: [ModelUsageSummary]
    var aiFeatures: [FeatureUsageSummary]
    var sunburstRoot: EvalSunburstLayoutEngine.Node
    var sunburstIndex: [String: EvalSunburstLayoutEngine.Node]
    var busyness: BusynessMetrics
    var mood: MoodMetrics
    var doneTodayPoints: [String]
    var actionPredictions: [DocumentActionPrediction]
    
    
    private static let dayKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    
    
    @MainActor static func build(analytics: AnalyticsManager, selectedYear: Int, version: Int = 1) -> DashboardSnapshot {
        let now = Date()
        let today = analytics.todayStats
        let series14 = analytics.dailySeries(days: 14, referenceDate: now)
        
        let days14: [ChartDay] = series14.map { item in
            ChartDay(
                id: item.dateKey,
                date: Self.dayKeyFormatter.date(from: item.dateKey) ?? Date(),
                typed: item.typedChars,
                ai: item.aiCompletedChars
            )
        }
        let trendCurve14 = MathematicalTrendCurveEngine.compute(
            values: days14.map { Double($0.typed + $0.ai) },
            samplesPerSegment: 8,
            bandwidth: 1.65
        )
        let aiTrendCurve14 = MathematicalTrendCurveEngine.compute(
            values: days14.map { Double($0.ai) },
            samplesPerSegment: 6,
            bandwidth: 1.5
        )
        
        let availableYears = analytics.availableHeatmapYears(referenceDate: now)
        let resolvedYear = availableYears.contains(selectedYear)
            ? selectedYear
            : (availableYears.last ?? Calendar.current.component(.year, from: now))
        let yearly = analytics.yearlyHeatmap(year: resolvedYear, referenceDate: now, trimFutureWeeks: true)
        
        let aiTodayTotals = analytics.aiUsageTotals(forTodayOnly: true, referenceDate: now)
        let breakdown = analytics.aiUsageBreakdown(days: 30, referenceDate: now)
        let sunburstRoot = EvalSunburstLayoutEngine.buildTree(
            windowEvents: breakdown.events,
            models: breakdown.models,
            features: breakdown.features,
            ai30Totals: breakdown.totals
        )
        let sunburstIndex = EvalSunburstLayoutEngine.indexByID(sunburstRoot)
        
        return DashboardSnapshot(
            snapshotVersion: version,
            today: today,
            days14: days14,
            trendCurve14: trendCurve14,
            aiTrendCurve14: aiTrendCurve14,
            yearlyHeatmap: yearly,
            currentStreak: analytics.writingStreak(referenceDate: now),
            availableYears: availableYears,
            aiTodayTotals: aiTodayTotals,
            ai30Totals: breakdown.totals,
            aiModels: breakdown.models,
            aiFeatures: breakdown.features,
            sunburstRoot: sunburstRoot,
            sunburstIndex: sunburstIndex,
            busyness: analytics.busynessMetrics,
            mood: analytics.moodMetrics,
            doneTodayPoints: analytics.doneTodayPoints,
            actionPredictions: analytics.actionPredictions
        )
    }
}


// MARK: - Responsive Single-Page Viewport Layout Solver

/// Pure deterministic single-page layout solver for `AnalyticsDashboardView`.
/// Fits Hero + Row 1 + Row 2 cleanly inside standard macOS windows without vertical scrolling,
/// preserving balanced editorial proportions and falling back to scrolling only on very short windows.
nonisolated struct DashboardViewportLayout: Equatable, Sendable {
    let outerPadH: CGFloat
    let outerPadV: CGFloat
    let vSpacing: CGFloat
    let hSpacing: CGFloat
    let unifiedInnerGap: CGFloat
    let unifiedBottomPad: CGFloat
    let heroHeight: CGFloat
    let row1Height: CGFloat
    let row2Height: CGFloat
    let leftColumnRatio: CGFloat
    let maxContentWidth: CGFloat
    let isTight: Bool
    let needsVerticalScroll: Bool
    
    var unifiedTopStageHeight: CGFloat {
        self.heroHeight + self.unifiedInnerGap + self.row1Height + self.unifiedBottomPad
    }
    
    var unifiedFullStageHeight: CGFloat {
        self.heroHeight + self.unifiedInnerGap + self.row1Height + self.vSpacing + self.row2Height + self.unifiedBottomPad
    }
    
    var totalContentHeight: CGFloat {
        self.outerPadV * 2 + self.unifiedFullStageHeight
    }
    
    static func resolve(
        viewportSize: CGSize,
        isEmbeddedInSettings: Bool,
        hasHeroPhoto: Bool
    ) -> DashboardViewportLayout {
        let vpH = max(480, viewportSize.height)
        let vpW = max(680, viewportSize.width)
        let isTight = isEmbeddedInSettings || vpH < 760
        
        let outerPadH: CGFloat = isEmbeddedInSettings ? 10 : (vpW >= 1280 ? 14 : 12)
        let outerPadV: CGFloat = isEmbeddedInSettings ? 6 : (vpH >= 840 ? 9 : 7)
        let vSpacing: CGFloat = isEmbeddedInSettings ? 8 : (vpH >= 840 ? 10 : 8)
        let hSpacing: CGFloat = isEmbeddedInSettings ? 8 : 10
        let unifiedInnerGap: CGFloat = isTight ? 6 : 8
        let unifiedBottomPad: CGFloat = DashboardCornerMetrics.unifiedInset(compact: isEmbeddedInSettings)
        
        let minHero: CGFloat = isEmbeddedInSettings ? (hasHeroPhoto ? 102 : 90) : (hasHeroPhoto ? 110 : 96)
        let maxHero: CGFloat = isEmbeddedInSettings ? (hasHeroPhoto ? 124 : 108) : (hasHeroPhoto ? 144 : 122)
        let minRow1: CGFloat = isEmbeddedInSettings ? 196 : 216
        let maxRow1: CGFloat = isEmbeddedInSettings ? 310 : 456
        let minRow2: CGFloat = isEmbeddedInSettings ? 168 : 196
        let maxRow2: CGFloat = isEmbeddedInSettings ? 236 : 324
        
        let chromeV = outerPadV * 2 + vSpacing + unifiedInnerGap + unifiedBottomPad
        let minTotal = chromeV + minHero + minRow1 + minRow2
        let needsScroll = vpH < minTotal
        let usableH = max(minHero + minRow1 + minRow2, vpH - chromeV)
        
        let heroWeight: CGFloat = hasHeroPhoto ? 0.168 : 0.140
        let heroH = min(maxHero, max(minHero, floor(usableH * heroWeight)))
        
        let remainingAfterHero = usableH - heroH
        // Fill viewport down to bottom margin cleanly (~60% Row 1 telemetry, ~40% Row 2 editorial + NEWS).
        let desiredRow2 = min(maxRow2, max(minRow2, floor(remainingAfterHero * 0.40)))
        let row1H = min(maxRow1, max(minRow1, floor(remainingAfterHero - desiredRow2)))
        let row2H = min(maxRow2, max(minRow2, floor(remainingAfterHero - row1H)))
        
        return DashboardViewportLayout(
            outerPadH: outerPadH,
            outerPadV: outerPadV,
            vSpacing: vSpacing,
            hSpacing: hSpacing,
            unifiedInnerGap: unifiedInnerGap,
            unifiedBottomPad: unifiedBottomPad,
            heroHeight: heroH,
            row1Height: row1H,
            row2Height: row2H,
            leftColumnRatio: isEmbeddedInSettings ? 0.51 : 0.535,
            maxContentWidth: isEmbeddedInSettings ? 1160 : 1480,
            isTight: isTight,
            needsVerticalScroll: needsScroll
        )
    }
}


// MARK: - Two-Row Bento Dashboard + Interactive NEWS Workspace

struct AnalyticsDashboardView: View {
    
    let isEmbeddedInSettings: Bool
    var onDismiss: (() -> Void)?
    var onOpenDocument: ((StoredDocumentRecord) -> Void)?
    var onOpenWeeklyReport: ((StoredWeeklyReport) -> Void)?
    
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.registerWorkspaceCenterEscPop) private var registerEscPop
    
    @State private var analytics = AnalyticsManager.shared
    @State private var studioPalette = StudioPaletteManager.shared
    @State private var heroCoverStore = DashboardHeroCoverStore.shared
    
    @State private var snapshot: DashboardSnapshot?
    @State private var snapshotVersion: Int = 0
    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var row1CollapseToken: Int = 0
    @State private var row1ExpandedFlag = Row1ExpandedBox()
    @State private var isNewsWorkspaceOpen = false
    @State private var activeNewsID: String?
    @State private var hasAppeared = false
    @State private var pendingRebuildTask: Task<Void, Never>?
    
    
    init(
        isEmbeddedInSettings: Bool,
        onDismiss: (() -> Void)? = nil,
        onOpenDocument: ((StoredDocumentRecord) -> Void)? = nil,
        onOpenWeeklyReport: ((StoredWeeklyReport) -> Void)? = nil
    ) {
        self.isEmbeddedInSettings = isEmbeddedInSettings
        self.onDismiss = onDismiss
        self.onOpenDocument = onOpenDocument
        self.onOpenWeeklyReport = onOpenWeeklyReport
    }
    
    
    private var palette: DashPalette {
        _ = self.studioPalette.revision
        return DashPalette(self.colorScheme, imageTone: self.heroCoverStore.imageTone)
    }
    
    var body: some View {
        let hasHeroPhoto = (self.heroCoverStore.coverImage != nil)
        GeometryReader { rootGeo in
            let layout = DashboardViewportLayout.resolve(
                viewportSize: rootGeo.size,
                isEmbeddedInSettings: self.isEmbeddedInSettings,
                hasHeroPhoto: hasHeroPhoto
            )
            
            ZStack {
                DashboardHeroStageModule.makeBackdropLayer(
                    heroScrimHeight: layout.heroHeight + layout.outerPadV,
                    isReadingMode: self.isNewsWorkspaceOpen,
                    palette: self.palette
                )
                .ignoresSafeArea()
                
                if self.isNewsWorkspaceOpen {
                    DashboardNewsCenterView(
                        newsService: AIHotNewsService.shared,
                        tokens: self.palette.tokens,
                        initialSelectedID: self.activeNewsID,
                        hasCustomBackground: true,
                        onClose: {
                            self.isNewsWorkspaceOpen = false
                        }
                    )
                } else {
                    let contentStack = Group {
                        if let snapshot = self.snapshot {
                            DashboardHeroStageModule.makeHeroContainer(
                                snapshot: snapshot,
                                layout: layout,
                                viewportSize: rootGeo.size,
                                compact: self.isEmbeddedInSettings,
                                palette: self.palette,
                                onBack: self.isEmbeddedInSettings ? nil : self.onDismiss
                            ) {
                                VStack(alignment: .leading, spacing: layout.vSpacing) {
                                    self.row1Section(snapshot, layout: layout, overPhoto: hasHeroPhoto)
                                    self.row2Section(snapshot, layout: layout)
                                }
                            }
                            .frame(maxWidth: layout.maxContentWidth, alignment: .top)
                            .frame(
                                minHeight: max(rootGeo.size.height, layout.totalContentHeight),
                                maxHeight: max(rootGeo.size.height, layout.totalContentHeight),
                                alignment: .top
                            )
                            .animation(DashMotion.resolve(DashMotion.standard), value: hasHeroPhoto)
                            .opacity(self.hasAppeared ? 1 : 0)
                            .animation(DashMotion.resolve(DashMotion.staggeredEntrance), value: self.hasAppeared)
                            .frame(maxWidth: .infinity, minHeight: rootGeo.size.height, alignment: .top)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: rootGeo.size.height)
                        }
                    }
                    
                    if layout.needsVerticalScroll {
                        ScrollView(.vertical, showsIndicators: true) {
                            contentStack
                        }
                        .transition(.opacity)
                    } else {
                        contentStack
                            .frame(width: rootGeo.size.width, height: rootGeo.size.height, alignment: .top)
                            .clipped()
                            .transition(.opacity)
                    }
                }
            }
        }
        .onKeyPress(.escape) {
            if self.handleEscapePop() {
                return .handled
            }
            if let onDismiss = self.onDismiss {
                onDismiss()
                return .handled
            }
            return .ignored
        }
        .onAppear {
            self.registerEscPop? {
                self.handleEscapePop()
            }
        }
        .onDisappear {
            self.pendingRebuildTask?.cancel()
            self.pendingRebuildTask = nil
            self.snapshot = nil
            self.analytics.cancelInFlightRefreshTasks()
            self.registerEscPop?(nil)
        }
        .task {
            self.rebuildSnapshot()
            withAnimation(DashMotion.standard) {
                self.hasAppeared = true
            }
            let predTask = self.analytics.scheduleActionPredictionsRefresh(force: false)
            let doneTask = self.analytics.scheduleDoneTodayRefresh(force: false)
            await AIHotNewsService.shared.refreshIfNeeded()
            await predTask.value
            await doneTask.value
        }
        .onChange(of: self.analytics.revision) { _, _ in
            self.scheduleCoalescedRebuild()
        }
        .onChange(of: self.analytics.actionPredictions) { _, _ in
            self.scheduleCoalescedRebuild()
        }
        .onChange(of: self.analytics.doneTodayCommentary) { _, _ in
            self.scheduleCoalescedRebuild()
        }
        .onChange(of: self.selectedYear) { _, _ in
            self.rebuildSnapshot()
        }
    }
    
    
    private func handleEscapePop() -> Bool {
        if self.isNewsWorkspaceOpen {
            withAnimation(DashMotion.standard) {
                self.isNewsWorkspaceOpen = false
            }
            return true
        }
        if self.row1ExpandedFlag.hasExpanded {
            self.row1ExpandedFlag.hasExpanded = false
            self.row1CollapseToken &+= 1
            return true
        }
        return false
    }
    
    
    // MARK: Row 1 — Unified Heatmap + Mathematical Wave Card & AI Usage / Busyness Rose / Mood Flow
    
    private final class Row1ExpandedBox {
        var hasExpanded: Bool = false
    }
    
    
    private func row1Section(
        _ snapshot: DashboardSnapshot,
        layout: DashboardViewportLayout,
        overPhoto: Bool
    ) -> some View {
        DashboardChartsAndTelemetryModule.makeRow1Stage(
            snapshot: snapshot,
            layout: layout,
            isEmbeddedInSettings: self.isEmbeddedInSettings,
            overPhoto: overPhoto,
            palette: self.palette,
            selectedYear: self.$selectedYear,
            collapseToken: self.row1CollapseToken,
            onHasExpandedQuadChange: { [row1ExpandedFlag] isExpanded in
                row1ExpandedFlag.hasExpanded = isExpanded
            }
        )
    }
    
    
    // MARK: Row 2 — Balanced Editorial + Magazine NEWS Strip (29% 干了啥 / 29% 要干啥 / 42% NEWS)
    
    private func row2Section(_ snapshot: DashboardSnapshot, layout: DashboardViewportLayout) -> some View {
        let height = layout.row2Height
        let spacing = layout.hSpacing
        let row2Radius = DashboardCornerMetrics.row2CardRadius(compact: self.isEmbeddedInSettings)
        let hasHeroPhoto = (self.heroCoverStore.coverImage != nil)
        return GeometryReader { proxy in
            let usableW = max(360, proxy.size.width - spacing * 2)
            let useAsymmetric = (!self.isEmbeddedInSettings && usableW >= 720)
            let newsW = useAsymmetric ? floor(usableW * 0.42) : floor(usableW / 3.0)
            let editorialW = max(140, floor((usableW - newsW) * 0.5))
            let resolvedNewsW = max(180, usableW - editorialW * 2)
            
            HStack(alignment: .top, spacing: spacing) {
                self.doneTodayColumn(points: snapshot.doneTodayPoints, compact: layout.isTight, cornerRadius: row2Radius, overPhoto: hasHeroPhoto)
                    .frame(width: editorialW, height: height, alignment: .topLeading)
                
                self.predictedActionsColumn(predictions: snapshot.actionPredictions, compact: layout.isTight, cornerRadius: row2Radius, overPhoto: hasHeroPhoto)
                    .frame(width: editorialW, height: height, alignment: .topLeading)
                
                DashboardNewsColumnCard(
                    compact: self.isEmbeddedInSettings,
                    tightPadding: layout.isTight,
                    cornerRadius: row2Radius,
                    overPhoto: hasHeroPhoto,
                    cardHeight: height,
                    palette: self.palette,
                    onOpenWorkspace: { selectedID in
                        self.openNewsWorkspace(selecting: selectedID)
                    }
                )
                .frame(width: resolvedNewsW, height: height, alignment: .topLeading)
            }
        }
        .frame(height: height)
    }
    
    
    private func doneTodayColumn(points: [String], compact: Bool, cornerRadius: CGFloat, overPhoto: Bool) -> some View {
        DoneTodayEditorialCard(
            points: points,
            compact: compact,
            cornerRadius: cornerRadius,
            overPhoto: overPhoto,
            palette: self.palette
        )
    }
    
    
    private func predictedActionsColumn(predictions: [DocumentActionPrediction], compact: Bool, cornerRadius: CGFloat, overPhoto: Bool) -> some View {
        NextActionsEditorialCard(
            predictions: predictions,
            compact: compact,
            cornerRadius: cornerRadius,
            overPhoto: overPhoto,
            palette: self.palette
        )
    }
    
    
    // MARK: Actions
    
    private func openNewsWorkspace(selecting id: String?) {
        self.activeNewsID = id
        withAnimation(DashMotion.standard) {
            self.isNewsWorkspaceOpen = true
        }
    }
    
    
    private func scheduleCoalescedRebuild() {
        self.pendingRebuildTask?.cancel()
        self.pendingRebuildTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self.rebuildSnapshot()
        }
    }
    
    
    private func rebuildSnapshot() {
        self.snapshotVersion &+= 1
        self.snapshot = DashboardSnapshot.build(
            analytics: self.analytics,
            selectedYear: self.selectedYear,
            version: self.snapshotVersion
        )
    }
}


/// Shared Swiss indexed-ledger row used by both "干了啥" and "要干啥" editorial cards.
private struct EditorialLedgerRow: View {
    
    let index: Int
    let text: String
    var subtitle: String? = nil
    let isEmphasized: Bool
    let isHovered: Bool
    let fontSize: CGFloat
    let fontWeight: Font.Weight
    let lineSpacing: CGFloat
    let horizontalInset: CGFloat
    let verticalPad: CGFloat
    let palette: DashPalette
    let onHoverChange: (Bool) -> Void
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(String(format: "%02d", self.index + 1))
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced).monospacedDigit())
                .foregroundStyle(self.index == 0 ? self.palette.emerald : self.palette.mutedInk.opacity(0.75))
                .frame(width: 18, alignment: .leading)
            
            VStack(alignment: .leading, spacing: 2.5) {
                Text(self.text)
                    .font(.system(size: self.fontSize, weight: self.fontWeight))
                    .foregroundStyle(self.palette.pine.opacity(self.isEmphasized || self.isHovered ? 0.96 : 0.86))
                    .lineSpacing(self.lineSpacing)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
                if let subtitle = self.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(self.palette.mutedInk.opacity(0.84))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, self.horizontalInset)
        .padding(.vertical, self.verticalPad)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(self.isHovered ? self.palette.inset.opacity(0.72) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hovering in
            self.onHoverChange(hovering)
        }
    }
}


/// Clean Swiss-grid editorial "干了啥" card (tight, balanced rhythm with zero cavernous bottom void).
private struct DoneTodayEditorialCard: View {
    
    let points: [String]
    let compact: Bool
    var cornerRadius: CGFloat = 18
    var overPhoto: Bool = false
    let palette: DashPalette
    
    @State private var hoveredRow: Int?
    
    
    var body: some View {
        let outerH: CGFloat = self.compact ? 12 : 15
        let outerV: CGFloat = self.compact ? 10 : 12
        let scrollOuterH: CGFloat = self.compact ? 6 : 8
        let rowInsetH: CGFloat = outerH - scrollOuterH
        let rowPadV: CGFloat = self.compact ? 6.5 : (self.points.count <= 3 ? 9 : 7)
        
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text("干了啥")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(self.palette.pine)
                Spacer(minLength: 4)
                if !self.points.isEmpty {
                    Text("\(self.points.count) 条")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(self.palette.mutedInk.opacity(0.78))
                }
            }
            .frame(height: 20)
            .padding(.horizontal, outerH)
            
            Rectangle()
                .fill(self.palette.hairline)
                .frame(height: 0.75)
                .padding(.horizontal, outerH)
                .padding(.top, 6)
                .padding(.bottom, 3)
            
            ScrollView(.vertical, showsIndicators: false) {
                if self.points.isEmpty {
                    Text(AppLanguage.text("今天还没开张", en: "Quiet desk so far"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(self.palette.mutedInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, rowInsetH)
                        .padding(.vertical, 10)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(self.points.enumerated()), id: \.offset) { offset, point in
                            if offset > 0 {
                                Rectangle()
                                    .fill(self.palette.hairline.opacity(0.75))
                                    .frame(height: 0.65)
                                    .padding(.leading, rowInsetH + 27)
                                    .padding(.trailing, rowInsetH)
                            }
                            EditorialLedgerRow(
                                index: offset,
                                text: point,
                                isEmphasized: offset == 0,
                                isHovered: self.hoveredRow == offset,
                                fontSize: 12.8,
                                fontWeight: .regular,
                                lineSpacing: 3.5,
                                horizontalInset: rowInsetH,
                                verticalPad: rowPadV,
                                palette: self.palette
                            ) { hovering in
                                if hovering {
                                    self.hoveredRow = offset
                                } else if self.hoveredRow == offset {
                                    self.hoveredRow = nil
                                }
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
            }
            .padding(.horizontal, scrollOuterH)
        }
        .padding(.vertical, outerV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCardSurface(
            palette: self.palette,
            cornerRadius: self.cornerRadius,
            showsShadow: false,
            overPhoto: self.overPhoto,
            surfaceColor: self.palette.editorialSurface
        )
    }
}


/// Clean Swiss-grid editorial "要干啥" card aligned 1:1 with "干了啥" (pure focus list without doc jumps).
private struct NextActionsEditorialCard: View {
    
    let predictions: [DocumentActionPrediction]
    let compact: Bool
    var cornerRadius: CGFloat = 18
    var overPhoto: Bool = false
    let palette: DashPalette
    
    @State private var hoveredID: String?
    
    
    var body: some View {
        let outerH: CGFloat = self.compact ? 12 : 15
        let outerV: CGFloat = self.compact ? 10 : 12
        let scrollOuterH: CGFloat = self.compact ? 6 : 8
        let rowInsetH: CGFloat = outerH - scrollOuterH
        let rowPadV: CGFloat = self.compact ? 6.5 : (self.predictions.count <= 4 ? 9 : 7)
        
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text("要干啥")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(self.palette.pine)
                Spacer(minLength: 4)
                if !self.predictions.isEmpty {
                    Text("\(self.predictions.count) 项")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(self.palette.mutedInk.opacity(0.78))
                }
            }
            .frame(height: 20)
            .padding(.horizontal, outerH)
            
            Rectangle()
                .fill(self.palette.hairline)
                .frame(height: 0.75)
                .padding(.horizontal, outerH)
                .padding(.top, 6)
                .padding(.bottom, 3)
            
            ScrollView(.vertical, showsIndicators: false) {
                if self.predictions.isEmpty {
                    Text(AppLanguage.text("暂无待推进事项", en: "All clear for now"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(self.palette.mutedInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, rowInsetH)
                        .padding(.vertical, 10)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(self.predictions.enumerated()), id: \.element.id) { idx, pred in
                            if idx > 0 {
                                Rectangle()
                                    .fill(self.palette.hairline.opacity(0.75))
                                    .frame(height: 0.65)
                                    .padding(.leading, rowInsetH + 27)
                                    .padding(.trailing, rowInsetH)
                            }
                            EditorialLedgerRow(
                                index: idx,
                                text: pred.action,
                                subtitle: nil,
                                isEmphasized: idx == 0,
                                isHovered: self.hoveredID == pred.id,
                                fontSize: 12.8,
                                fontWeight: .regular,
                                lineSpacing: 3.5,
                                horizontalInset: rowInsetH,
                                verticalPad: rowPadV,
                                palette: self.palette
                            ) { hovering in
                                if hovering {
                                    self.hoveredID = pred.id
                                } else if self.hoveredID == pred.id {
                                    self.hoveredID = nil
                                }
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
            }
            .padding(.horizontal, scrollOuterH)
        }
        .padding(.vertical, outerV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCardSurface(
            palette: self.palette,
            cornerRadius: self.cornerRadius,
            showsShadow: false,
            overPhoto: self.overPhoto,
            surfaceColor: self.palette.editorialSurface
        )
    }
}


/// Isolated NEWS column card with uniform equal-height rows and neutral placeholder tiles.
private struct DashboardNewsColumnCard: View {
    
    let compact: Bool
    var tightPadding: Bool = false
    var cornerRadius: CGFloat = 18
    var overPhoto: Bool = false
    let cardHeight: CGFloat
    let palette: DashPalette
    let onOpenWorkspace: (String?) -> Void
    
    @State private var newsService = AIHotNewsService.shared
    @State private var activeFeedRefreshTask: Task<Void, Never>?
    
    
    var body: some View {
        let items = self.newsService.feedItems(for: self.newsService.selectedCategory)
        let outerH: CGFloat = (self.compact || self.tightPadding) ? 12 : 15
        let outerV: CGFloat = (self.compact || self.tightPadding) ? 10 : 12
        
        VStack(alignment: .leading, spacing: 8) {
            self.newsColumnHeader
            
            GeometryReader { geo in
                let gap: CGFloat = 8
                let cols = 2
                let rows = (self.compact || geo.size.height < 156) ? 1 : 2
                let count = cols * rows
                let cellW = max(90, floor((geo.size.width - gap * CGFloat(cols - 1)) / CGFloat(cols)))
                let cellH = max(68, floor((geo.size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)))
                let activeItems = Array(items.prefix(count))
                
                if activeItems.isEmpty {
                    self.emptyNewsPlaceholder(rows: rows, cols: cols, gap: gap, cellW: cellW, cellH: cellH, count: count)
                } else {
                    self.populatedNewsGrid(activeItems: activeItems, rows: rows, cols: cols, gap: gap, cellW: cellW, cellH: cellH, count: count)
                }
            }
            .clipped()
        }
        .padding(.horizontal, outerH)
        .padding(.vertical, outerV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCardSurface(
            palette: self.palette,
            cornerRadius: self.cornerRadius,
            showsShadow: false,
            overPhoto: self.overPhoto,
            surfaceColor: self.palette.editorialSurface
        )
        .onDisappear {
            self.activeFeedRefreshTask?.cancel()
            self.activeFeedRefreshTask = nil
        }
    }
    
    
    private func scheduleFeedRefresh(for category: NewsFeedCategory, visibleCount: Int) {
        self.activeFeedRefreshTask?.cancel()
        self.activeFeedRefreshTask = Task { @MainActor in
            defer { self.activeFeedRefreshTask = nil }
            guard !Task.isCancelled else { return }
            await self.newsService.refreshFeed(
                for: category,
                visibleCount: visibleCount,
                forceNetwork: true
            )
        }
    }
    
    
    private var newsColumnHeader: some View {
        HStack(spacing: 8) {
            Button {
                self.onOpenWorkspace(nil)
            } label: {
                HStack(spacing: 5) {
                    Text("NEWS")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(self.palette.pine)
                    
                    Image(systemName: "chevron.right")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(self.palette.mutedInk)
                }
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            
            Spacer(minLength: 4)
            
            if !self.compact {
                HStack(spacing: 2) {
                    ForEach(NewsFeedCategory.allCases) { cat in
                        let active = (self.newsService.selectedCategory == cat)
                        Button {
                            self.newsService.selectedCategory = cat
                            self.newsService.prefetchCovers(for: cat, limit: 8)
                            if self.newsService.feedItems(for: cat).isEmpty {
                                self.scheduleFeedRefresh(for: cat, visibleCount: 4)
                            }
                        } label: {
                            Text(cat == .xSocial ? "X" : cat.label)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? self.palette.pine : self.palette.secondaryInk)
                                .padding(.horizontal, 8)
                                .frame(height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(active ? self.palette.tokens.card : Color.clear)
                                )
                                .shadow(color: active ? Color.black.opacity(self.palette.tokens.isDark ? 0.20 : 0.06) : .clear, radius: 1, x: 0, y: 0.5)
                                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                    }
                }
                .padding(2)
                .background(self.palette.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            
            DashboardRefreshIconButton(
                isRefreshing: self.newsService.isLoading,
                palette: self.palette
            ) {
                let visibleSlots = self.compact ? 2 : 4
                self.scheduleFeedRefresh(for: self.newsService.selectedCategory, visibleCount: visibleSlots)
            }
        }
        .frame(height: 22)
    }
    
    
    @ViewBuilder
    private func emptyNewsPlaceholder(rows: Int, cols: Int, gap: CGFloat, cellW: CGFloat, cellH: CGFloat, count: Int) -> some View {
        if self.newsService.isLoading {
            VStack(spacing: gap) {
                ForEach(0..<rows, id: \.self) { _ in
                    HStack(spacing: gap) {
                        ForEach(0..<cols, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: DashboardCornerMetrics.newsMiniCardRadius, style: .continuous)
                                .fill(self.palette.inset)
                                .frame(width: cellW, height: cellH)
                        }
                    }
                }
            }
        } else {
            Button {
                self.scheduleFeedRefresh(for: self.newsService.selectedCategory, visibleCount: count)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                    Text(AppLanguage.text("刷新获取最新内容", en: "Refresh News"))
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(self.palette.secondaryInk)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(self.palette.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(DashboardCardButtonStyle(pressedScale: 0.99))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    
    
    private func populatedNewsGrid(activeItems: [AIHotNewsItem], rows: Int, cols: Int, gap: CGFloat, cellW: CGFloat, cellH: CGFloat, count: Int) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(0..<rows, id: \.self) { rowIdx in
                HStack(spacing: gap) {
                    ForEach(0..<cols, id: \.self) { colIdx in
                        let slotIndex = rowIdx * cols + colIdx
                        if slotIndex < activeItems.count {
                            let item = activeItems[slotIndex]
                            NewsCompactGridCard(
                                item: item,
                                cover: self.newsService.cachedCoverImage(for: item),
                                isRead: self.newsService.isRead(item),
                                cardWidth: cellW,
                                cardHeight: cellH,
                                palette: self.palette,
                                onAppearLoadCover: {
                                    self.newsService.requestCoverLoad(for: item)
                                }
                            ) {
                                self.onOpenWorkspace(item.id)
                            }
                        } else {
                            RoundedRectangle(cornerRadius: DashboardCornerMetrics.newsMiniCardRadius, style: .continuous)
                                .fill(self.palette.inset.opacity(0.55))
                                .frame(width: cellW, height: cellH)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .id("dash-news-\(self.newsService.selectedCategory.rawValue)-\(self.newsService.feedRefreshToken)")
        .transition(.opacity)
        .animation(DashMotion.resolve(DashMotion.quick), value: self.newsService.feedRefreshToken)
        .onAppear {
            self.newsService.prefetchCovers(for: self.newsService.selectedCategory, limit: count * 2)
        }
        .onChange(of: self.newsService.selectedCategory) { _, nextCat in
            self.newsService.prefetchCovers(for: nextCat, limit: count * 2)
        }
    }
}


/// Pure aspect-balanced layout solver for dashboard NEWS mini-cards so cover artwork never collapses into narrow slits.
nonisolated enum NewsCompactCardMetrics {
    
    struct Layout: Equatable, Sendable {
        let showsThumbnail: Bool
        let thumbnailWidth: CGFloat
        let thumbnailHeight: CGFloat
        let titleLineLimit: Int
    }
    
    static func resolve(cardWidth: CGFloat, cardHeight: CGFloat) -> Layout {
        let lineLimit = cardHeight >= 96 ? 3 : 2
        guard cardWidth >= 165, cardHeight >= 66 else {
            return Layout(showsThumbnail: false, thumbnailWidth: 0, thumbnailHeight: 0, titleLineLimit: cardHeight >= 90 ? 3 : 2)
        }
        let innerH = max(48, cardHeight - 16)
        var thumbH = min(74, floor(innerH))
        let maxThumbW = floor(cardWidth * 0.36)
        let idealThumbW = floor(thumbH * 1.24)
        var thumbW = min(maxThumbW, idealThumbW)
        if thumbW < thumbH * 0.95 {
            thumbH = min(thumbH, floor(thumbW / 0.95))
        }
        thumbW = max(48, thumbW)
        thumbH = max(46, min(thumbH, floor(thumbW / 0.95)))
        if thumbW / thumbH > 1.32 {
            thumbW = floor(thumbH * 1.32)
        }
        return Layout(
            showsThumbnail: true,
            thumbnailWidth: thumbW,
            thumbnailHeight: thumbH,
            titleLineLimit: lineLimit
        )
    }
}


/// Compact uniform 2x2 editorial NEWS card with balanced horizontal proportions and face-safe thumbnail framing.
private struct NewsCompactGridCard: View {
    
    let item: AIHotNewsItem
    let cover: NSImage?
    let isRead: Bool
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let palette: DashPalette
    let onAppearLoadCover: () -> Void
    let onTap: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        let publisher = self.item.displayPublisherLabel
        let category = self.item.resolvedCategory
        let metrics = NewsCompactCardMetrics.resolve(cardWidth: self.cardWidth, cardHeight: self.cardHeight)
        let tint: Color = switch category {
            case .finance: self.palette.chartSeries[1 % max(1, self.palette.chartSeries.count)]
            case .xSocial: self.palette.chartSeries[2 % max(1, self.palette.chartSeries.count)]
            case .ai, .all: self.palette.accentFill
        }
        
        let hasCover = (self.cover != nil)
        let showThumb = hasCover && metrics.showsThumbnail
        let summarySnippet = hasCover ? "" : (self.item.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        
        Button(action: self.onTap) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(self.item.title)
                        .font(.system(size: 12, weight: self.isRead ? .regular : .semibold))
                        .foregroundStyle(self.isRead ? self.palette.secondaryInk : self.palette.pine)
                        .lineLimit(showThumb ? metrics.titleLineLimit : (self.cardHeight >= 96 ? 2 : 2))
                        .lineSpacing(1.8)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    
                    if !summarySnippet.isEmpty && self.cardHeight >= 86 {
                        Text(summarySnippet)
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(self.palette.mutedInk)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    
                    Spacer(minLength: 2)
                    
                    HStack(spacing: 4) {
                        if !self.isRead {
                            Circle()
                                .fill(tint)
                                .frame(width: 4.5, height: 4.5)
                        }
                        Text(category == .xSocial ? "X" : category.badgeLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(tint)
                        
                        if !publisher.isEmpty {
                            Text("· \(publisher)")
                                .font(.system(size: 10))
                                .foregroundStyle(self.palette.mutedInk)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        
                        Spacer(minLength: 2)
                        
                        if let published = self.item.publishedAt {
                            Text(Self.shortAge(from: published))
                                .font(.system(size: 10, design: .monospaced).monospacedDigit())
                                .foregroundStyle(self.palette.mutedInk.opacity(0.85))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                
                if showThumb, let cover = self.cover {
                    self.thumbnailView(cover: cover, width: metrics.thumbnailWidth, height: metrics.thumbnailHeight)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: self.cardWidth, height: self.cardHeight, alignment: .topLeading)
            .background(self.isHovered ? self.palette.insetHover : self.palette.inset)
            .clipShape(RoundedRectangle(cornerRadius: DashboardCornerMetrics.newsMiniCardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DashboardCornerMetrics.newsMiniCardRadius, style: .continuous)
                    .strokeBorder(self.isHovered ? self.palette.hairlineStrong : self.palette.hairline.opacity(0.45), lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: DashboardCornerMetrics.newsMiniCardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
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
    
    
    @ViewBuilder
    private func thumbnailView(cover: NSImage, width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: DashboardCornerMetrics.newsCoverRadius, style: .continuous)
        let sz = cover.size
        let imgAspect = sz.height > 0 ? (sz.width / sz.height) : 1.5
        Color.clear
            .overlay(alignment: imgAspect < 0.95 ? .top : .center) {
                Image(nsImage: cover)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            }
            .clipped()
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(self.palette.hairline.opacity(0.75), lineWidth: 0.5)
            )
    }
    
    
    private static func shortAge(from date: Date) -> String {
        let sec = max(60, Int(Date().timeIntervalSince(date)))
        if sec < 3600 { return "\(sec / 60)m" }
        if sec < 86_400 { return "\(sec / 3600)h" }
        return "\(sec / 86_400)d"
    }
}


// MARK: - Supporting Components (Card Surface, Press Style & Refresh Motion)

struct DashboardCardButtonStyle: ButtonStyle {
    
    var pressedScale: CGFloat = 0.995
    
    func makeBody(configuration: Configuration) -> some View {
        let clampedScale = max(0.985, self.pressedScale)
        configuration.label
            .scaleEffect(configuration.isPressed && !DashMotion.isReducedMotion ? clampedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(DashMotion.resolve(DashMotion.press), value: configuration.isPressed)
    }
}


struct DashboardRefreshIconButton: View {
    
    let isRefreshing: Bool
    let palette: DashPalette
    let action: () -> Void
    
    @State private var isHovered = false
    @State private var spinAngle: Double = 0
    
    
    var body: some View {
        Button(action: self.action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(
                    self.isRefreshing || self.isHovered
                        ? self.palette.accentFill
                        : self.palette.secondaryInk
                )
                .rotationEffect(.degrees(self.spinAngle))
                .frame(width: 24, height: 24)
                .background(
                    (self.isHovered && !self.isRefreshing ? self.palette.insetHover : self.palette.inset),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(DashboardCardButtonStyle(pressedScale: 0.92))
        .pointerStyle(.link)
        .disabled(self.isRefreshing)
        .onHover { hovering in
            guard hovering != self.isHovered else { return }
            withAnimation(DashMotion.resolve(DashMotion.quick)) {
                self.isHovered = hovering
            }
        }
        .onAppear {
            self.syncSpinState(self.isRefreshing)
        }
        .onChange(of: self.isRefreshing) { _, refreshing in
            self.syncSpinState(refreshing)
        }
    }
    
    
    private func syncSpinState(_ refreshing: Bool) {
        if refreshing {
            guard !DashMotion.isReducedMotion else { return }
            self.spinAngle = 0
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                self.spinAngle = 360
            }
        } else {
            withAnimation(DashMotion.resolve(DashMotion.quick)) {
                self.spinAngle = 0
            }
        }
    }
}


extension View {
    
    func dashboardCardSurface(
        palette: DashPalette,
        cornerRadius: CGFloat = 16,
        isHighlighted: Bool = false,
        showsShadow: Bool = true,
        overPhoto: Bool = false,
        surfaceColor: Color? = nil
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = palette.tokens.isDark
        let resolvedFill = surfaceColor ?? palette.card
        let shadowColor = showsShadow && !overPhoto
            ? Color.black.opacity(isDark ? 0.18 : 0.032)
            : .clear
        return self
            .background(
                ZStack {
                    if overPhoto {
                        shape
                            .fill(.regularMaterial)
                            .shadow(
                                color: Color.black.opacity(isDark ? 0.22 : 0.07),
                                radius: 10,
                                x: 0,
                                y: 3
                            )
                        shape.fill(resolvedFill.opacity(isDark ? (isHighlighted ? 0.50 : 0.40) : (isHighlighted ? 0.76 : 0.66)))
                    } else {
                        shape
                            .fill(resolvedFill)
                            .shadow(
                                color: shadowColor,
                                radius: showsShadow ? 8 : 0,
                                x: 0,
                                y: showsShadow ? 2 : 0
                            )
                        if isHighlighted {
                            shape.fill(isDark ? Color.white.opacity(0.035) : Color.black.opacity(0.018))
                        }
                    }
                }
            )
            .overlay {
                if overPhoto {
                    // Authentic Apple frosted-glass luminous specular rim fusing cleanly with the photo backdrop
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? (isHighlighted ? 0.26 : 0.16) : (isHighlighted ? 0.78 : 0.64)),
                                Color.white.opacity(isDark ? 0.04 : 0.16),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                } else {
                    shape.strokeBorder(
                        isDark
                            ? Color.white.opacity(isHighlighted ? 0.10 : 0.055)
                            : Color.black.opacity(isHighlighted ? 0.075 : 0.04),
                        lineWidth: 0.5
                    )
                }
            }
            .animation(DashMotion.resolve(DashMotion.quick), value: isHighlighted)
    }
}
