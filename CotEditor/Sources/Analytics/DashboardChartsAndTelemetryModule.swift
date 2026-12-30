//
//  DashboardChartsAndTelemetryModule.swift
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
import Foundation
import SwiftUI

// MARK: - Deep Module Seam (<= 3 Entry Points + Leaf Observation Isolation)

enum DashboardChartsAndTelemetryModule {
    
    /// Entry Point 1: Pure deterministic Fritsch–Carlson C¹ monotone Hermite spline + Gaussian ±0.65σ band solver.
    nonisolated static func computeTrendCurve(
        values: [Double],
        samplesPerSegment: Int = 8,
        bandwidth: Double = 1.65
    ) -> MathematicalTrendCurveEngine.Result {
        MathematicalTrendCurveEngine.compute(
            values: values,
            samplesPerSegment: samplesPerSegment,
            bandwidth: bandwidth
        )
    }
    
    
    /// Entry Point 2: Pure deterministic 2-week heatmap sliding window + dual total/AI spline slice solver.
    nonisolated static func evaluateWindowSlice(
        weeks: [[HeatmapDayCell]],
        requestedEndWeek: Int?
    ) -> HeatmapTrendWindowEngine.Slice {
        HeatmapTrendWindowEngine.slice(weeks: weeks, requestedEndWeek: requestedEndWeek)
    }
    
    
    /// Entry Point 3: Isolated Row 1 Bento Stage View keeping quad expansion, hover, and drill-down state
    /// strictly local to the Row 1 leaf so interacting with charts never invalidates the parent dashboard body.
    @MainActor
    static func makeRow1Stage(
        snapshot: DashboardSnapshot,
        layout: DashboardViewportLayout,
        isEmbeddedInSettings: Bool,
        overPhoto: Bool,
        palette: DashPalette,
        selectedYear: Binding<Int>,
        collapseToken: Int,
        onHasExpandedQuadChange: @escaping (Bool) -> Void
    ) -> some View {
        DashboardRow1TelemetryStageView(
            snapshot: snapshot,
            layout: layout,
            isEmbeddedInSettings: isEmbeddedInSettings,
            overPhoto: overPhoto,
            palette: palette,
            selectedYear: selectedYear,
            collapseToken: collapseToken,
            onHasExpandedQuadChange: onHasExpandedQuadChange
        )
    }
}


private enum DashboardQuadMetric: String, CaseIterable, Identifiable {
    
    case typed
    case aiUsage
    case busyness
    case mood
    
    var id: String { self.rawValue }
    
    var title: String {
        switch self {
            case .typed: "今日码字"
            case .aiUsage: "Token 用量"
            case .busyness: "忙碌指数"
            case .mood: "心境流向"
        }
    }
}


private struct DashboardRow1TelemetryStageView: View {
    
    let snapshot: DashboardSnapshot
    let layout: DashboardViewportLayout
    let isEmbeddedInSettings: Bool
    let overPhoto: Bool
    let palette: DashPalette
    @Binding var selectedYear: Int
    let collapseToken: Int
    let onHasExpandedQuadChange: (Bool) -> Void
    
    @State private var expandedQuad: DashboardQuadMetric?
    
    
    var body: some View {
        let height = self.layout.row1Height
        let spacing = self.layout.hSpacing
        GeometryReader { proxy in
            let usableW = max(320, proxy.size.width - spacing)
            let leftWidth = floor(usableW * self.layout.leftColumnRatio)
            let rightWidth = max(160, usableW - leftWidth)
            
            HStack(alignment: .top, spacing: spacing) {
                DashboardHeatmapCard(
                    yearlyHeatmap: self.snapshot.yearlyHeatmap,
                    today: self.snapshot.today,
                    days14: self.snapshot.days14,
                    trendCurve14: self.snapshot.trendCurve14,
                    aiTrendCurve14: self.snapshot.aiTrendCurve14,
                    currentStreak: self.snapshot.currentStreak,
                    availableYears: self.snapshot.availableYears,
                    selectedYear: self.$selectedYear,
                    compact: self.layout.isTight,
                    cornerRadius: DashboardCornerMetrics.innerCardRadius(compact: self.isEmbeddedInSettings),
                    overPhoto: self.overPhoto,
                    palette: self.palette
                )
                .frame(width: leftWidth, height: height)
                
                self.flippableQuadSection(height: height, gap: spacing)
                    .frame(width: rightWidth, height: height)
            }
        }
        .frame(height: height)
        .onChange(of: self.expandedQuad) { _, next in
            self.onHasExpandedQuadChange(next != nil)
        }
        .onChange(of: self.collapseToken) { _, _ in
            if self.expandedQuad != nil {
                withAnimation(DashMotion.resolve(DashMotion.springCard)) {
                    self.expandedQuad = nil
                }
            }
        }
    }
    
    
    private func flippableQuadSection(height: CGFloat, gap: CGFloat) -> some View {
        let cardRadius = DashboardCornerMetrics.innerCardRadius(compact: self.isEmbeddedInSettings)
        return ZStack {
            if let expanded = self.expandedQuad {
                DashboardExpandedQuadCard(
                    metric: expanded,
                    snapshot: self.snapshot,
                    cornerRadius: cardRadius,
                    overPhoto: self.overPhoto,
                    palette: self.palette
                ) {
                    withAnimation(DashMotion.resolve(DashMotion.springCard)) {
                        self.expandedQuad = nil
                    }
                }
                .id("expanded-\(expanded.rawValue)")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else {
                let topH = max(84, floor((height - gap) * 0.49))
                let botH = max(80, height - gap - topH)
                
                VStack(spacing: gap) {
                    DashboardAIUsageWideCard(
                        snapshot: self.snapshot,
                        cornerRadius: cardRadius,
                        overPhoto: self.overPhoto,
                        palette: self.palette
                    ) {
                        withAnimation(DashMotion.resolve(DashMotion.springCard)) {
                            self.expandedQuad = .aiUsage
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: topH, maxHeight: topH)
                    
                    HStack(spacing: gap) {
                        self.quadCard(metric: .busyness, cornerRadius: cardRadius)
                            .frame(maxWidth: .infinity, minHeight: botH, maxHeight: botH)
                        self.quadCard(metric: .mood, cornerRadius: cardRadius)
                            .frame(maxWidth: .infinity, minHeight: botH, maxHeight: botH)
                    }
                }
                .id("compact-bento-grid")
                .transition(.opacity)
            }
        }
        .animation(DashMotion.resolve(DashMotion.springCard), value: self.expandedQuad)
    }
    
    
    private func quadCard(metric: DashboardQuadMetric, cornerRadius: CGFloat) -> some View {
        DashboardCompactQuadCard(
            metric: metric,
            snapshot: self.snapshot,
            cornerRadius: cornerRadius,
            overPhoto: self.overPhoto,
            palette: self.palette
        ) {
            withAnimation(DashMotion.resolve(DashMotion.springCard)) {
                self.expandedQuad = metric
            }
        }
    }
}


// MARK: - Mathematical Trend Curve Engine (Fritsch–Carlson C¹ Hermite Spline + Gaussian μ ± σ Band)

nonisolated enum MathematicalTrendCurveEngine {
    
    struct SamplePoint: Sendable, Equatable {
        let t: Double        // Normalized x in [0, 1]
        let value: Double    // Interpolated value >= 0
        let mu: Double       // Gaussian kernel regression mean
        let sigma: Double    // Local Gaussian-weighted std dev
        
        var upper: Double { self.mu + 0.65 * self.sigma }
        var lower: Double { max(0, self.mu - 0.65 * self.sigma) }
    }
    
    struct Result: Sendable {
        let rawValues: [Double]
        let samples: [SamplePoint]
        let maxScale: Double
        let peakIndex: Int?
        let peakValue: Double
        let averageValue: Double
    }
    
    
    /// Evaluates a C¹ monotone cubic Hermite spline (Fritsch–Carlson) alongside a Gaussian kernel
    /// regression curve μ(t) and local ±0.65σ volatility corridor over `values`.
    static func compute(values: [Double], samplesPerSegment: Int = 8, bandwidth: Double = 1.65) -> Result {
        let clean = values.map { max(0, $0.isFinite ? $0 : 0) }
        guard !clean.isEmpty else {
            return Result(rawValues: [], samples: [], maxScale: 100, peakIndex: nil, peakValue: 0, averageValue: 0)
        }
        
        let n = clean.count
        let average = clean.reduce(0, +) / Double(n)
        let peakPair = clean.enumerated().max(by: { $0.element < $1.element })
        let peakIdx = (peakPair?.element ?? 0) > 0 ? peakPair?.offset : nil
        let peakVal = peakPair?.element ?? 0
        
        if n == 1 {
            let v = clean[0]
            let s = SamplePoint(t: 0.5, value: v, mu: v, sigma: 0)
            return Result(
                rawValues: clean,
                samples: [s],
                maxScale: max(100, v * 1.15),
                peakIndex: peakIdx,
                peakValue: peakVal,
                averageValue: average
            )
        }
        
        // 1. Fritsch–Carlson monotone cubic Hermite tangents (unit step h = 1)
        var secants = [Double](repeating: 0, count: n - 1)
        for k in 0..<(n - 1) {
            secants[k] = clean[k + 1] - clean[k]
        }
        var tangents = [Double](repeating: 0, count: n)
        tangents[0] = secants[0]
        tangents[n - 1] = secants[n - 2]
        for k in 1..<(n - 1) {
            if secants[k - 1] * secants[k] > 0 {
                tangents[k] = 0.5 * (secants[k - 1] + secants[k])
            } else {
                tangents[k] = 0
            }
        }
        for k in 0..<(n - 1) {
            let dk = secants[k]
            if abs(dk) < 1e-9 {
                tangents[k] = 0
                tangents[k + 1] = 0
            } else {
                let alpha = tangents[k] / dk
                let beta = tangents[k + 1] / dk
                let sq = alpha * alpha + beta * beta
                if sq > 9.0 {
                    let tau = 3.0 / sqrt(sq)
                    tangents[k] = tau * alpha * dk
                    tangents[k + 1] = tau * beta * dk
                }
            }
        }
        
        // 2. Dense curve evaluation + Gaussian kernel regression μ(x) and local σ(x)
        let segSteps = max(2, samplesPerSegment)
        let totalSteps = (n - 1) * segSteps
        var samples: [SamplePoint] = []
        samples.reserveCapacity(totalSteps + 1)
        let twoB2 = max(0.2, 2.0 * bandwidth * bandwidth)
        
        var globalMax: Double = max(100, peakVal)
        for step in 0...totalSteps {
            let x = Double(step) / Double(segSteps)
            let k = min(n - 2, Int(floor(x)))
            let u = max(0, min(1, x - Double(k)))
            let u2 = u * u
            let u3 = u2 * u
            
            let h00 = 2 * u3 - 3 * u2 + 1
            let h10 = u3 - 2 * u2 + u
            let h01 = -2 * u3 + 3 * u2
            let h11 = u3 - u2
            
            let splineY = max(0, h00 * clean[k] + h10 * tangents[k] + h01 * clean[k + 1] + h11 * tangents[k + 1])
            
            var wSum = 0.0
            var wySum = 0.0
            for i in 0..<n {
                let d = x - Double(i)
                let w = exp(-(d * d) / twoB2)
                wSum += w
                wySum += w * clean[i]
            }
            let mu = wSum > 0 ? (wySum / wSum) : splineY
            
            var wVarSum = 0.0
            for i in 0..<n {
                let d = x - Double(i)
                let w = exp(-(d * d) / twoB2)
                let diff = clean[i] - mu
                wVarSum += w * diff * diff
            }
            let sigma = wSum > 0 ? sqrt(wVarSum / wSum) : 0
            
            let t = x / Double(n - 1)
            let point = SamplePoint(t: t, value: splineY, mu: mu, sigma: sigma)
            globalMax = max(globalMax, point.upper, point.value)
            samples.append(point)
        }
        
        return Result(
            rawValues: clean,
            samples: samples,
            maxScale: max(100, globalMax * 1.10),
            peakIndex: peakIdx,
            peakValue: peakVal,
            averageValue: average
        )
    }
}


// MARK: - Reference-Faithful Drill-Down Sunburst Layout Engine (from eval_data_server/sunburst.js)

nonisolated enum EvalSunburstLayoutEngine {
    
    static let innerRatioRange: ClosedRange<CGFloat> = (64.0 / 110.0)...(84.0 / 110.0)
    static let outerRatioRange: ClosedRange<CGFloat> = (89.0 / 110.0)...(101.0 / 110.0)
    static let maxKeptChildren = 7
    
    final class Node: Identifiable {
        let id: String
        let name: String
        let value: Double
        let outputValue: Double
        let requests: Int
        let isOther: Bool
        weak var parent: Node?
        var children: [Node]
        
        init(
            id: String,
            name: String,
            value: Double,
            outputValue: Double = 0,
            requests: Int = 0,
            isOther: Bool = false,
            children: [Node] = []
        ) {
            self.id = id
            self.name = name
            self.value = value
            self.outputValue = outputValue
            self.requests = requests
            self.isOther = isOther
            self.children = children
        }
    }
    
    enum Ring: Sendable {
        case inner
        case outer
    }
    
    struct ArcItem: Identifiable {
        enum ToneKind {
            case openActive
            case sibling
            case otherInner
            case outerIndexed(index: Int, count: Int)
            case otherOuter
            case outputMark
        }
        
        let key: String
        let node: Node
        let ring: Ring
        let isMark: Bool
        let a0: Double        // Radians clockwise from 12 o'clock (-π/2 in CG)
        let a1: Double
        let r0Ratio: CGFloat
        let r1Ratio: CGFloat
        let tone: ToneKind
        
        var id: String { self.key }
    }
    
    struct LedgerRow: Identifiable {
        let node: Node
        let ring: Ring
        let isOpenHeader: Bool
        let isSubRow: Bool
        let fraction: Double
        let tone: ArcItem.ToneKind
        
        var id: String { self.node.id }
    }
    
    
    /// Folds smallest children beyond `KEEP = 7` into one "其他" node and links parent pointers.
    static func prepareTree(_ raw: Node, parent: Node? = nil, fold: Bool = true) -> Node {
        var kids = raw.children.filter { $0.value > 0 }
        if fold, kids.count > Self.maxKeptChildren + 1 {
            let sorted = kids.sorted { $0.value > $1.value }
            let keepSet = Set(sorted.prefix(Self.maxKeptChildren).map(\.id))
            let kept = kids.filter { keepSet.contains($0.id) }
            let rest = kids.filter { !keepSet.contains($0.id) }
            let restVal = rest.reduce(0.0) { $0 + $1.value }
            let restOut = rest.reduce(0.0) { $0 + $1.outputValue }
            let restReq = rest.reduce(0) { $0 + $1.requests }
            let otherNode = Node(
                id: "\(raw.id)/~",
                name: "其他",
                value: restVal,
                outputValue: restOut,
                requests: restReq,
                isOther: true
            )
            kids = kept + [otherNode]
        }
        let preparedChildren = kids.map { Self.prepareTree($0, parent: nil, fold: fold) }
        let outSum = raw.outputValue > 0 ? raw.outputValue : preparedChildren.reduce(0.0) { $0 + $1.outputValue }
        let reqSum = raw.requests > 0 ? raw.requests : preparedChildren.reduce(0) { $0 + $1.requests }
        let copy = Node(
            id: raw.id,
            name: raw.name,
            value: max(raw.value, preparedChildren.reduce(0.0) { $0 + $1.value }),
            outputValue: outSum,
            requests: reqSum,
            isOther: raw.isOther,
            children: preparedChildren
        )
        copy.parent = parent
        for child in copy.children {
            child.parent = copy
        }
        return copy
    }
    
    
    static func indexByID(_ root: Node) -> [String: Node] {
        var map: [String: Node] = [:]
        func walk(_ node: Node) {
            map[node.id] = node
            for c in node.children { walk(c) }
        }
        walk(root)
        return map
    }
    
    
    static func biggestNonOtherChild(of node: Node) -> Node? {
        node.children
            .filter { !$0.isOther }
            .max(by: { $0.value < $1.value }) ?? node.children.first
    }
    
    
    /// Produces sunburst.js layout: inner ring holds `focus.children` across 0..2π;
    /// outer rail holds `open.children` constrained strictly inside `open`'s angular span.
    static func layout(focus: Node, open: Node?) -> (arcs: [ArcItem], rows: [LedgerRow]) {
        let tau = Double.pi * 2.0
        let kids = focus.children
        let total = max(1e-9, kids.reduce(0.0) { $0 + $1.value })
        
        var arcs: [ArcItem] = []
        var innerColorMap: [String: ArcItem.ToneKind] = [:]
        var outerColorMap: [String: ArcItem.ToneKind] = [:]
        
        func appendMark(for node: Node, a0: Double, a1: Double, outerRatio: CGFloat, keyPrefix: String) {
            guard node.outputValue > 0, node.value > 0 else { return }
            let frac = min(1.0, node.outputValue / node.value)
            let end = a0 + (a1 - a0) * frac
            guard end - a0 > 1e-4 else { return }
            arcs.append(ArcItem(
                key: "\(keyPrefix)#mark",
                node: node,
                ring: keyPrefix.hasPrefix("out:") ? .outer : .inner,
                isMark: true,
                a0: a0,
                a1: end,
                r0Ratio: outerRatio + (1.2 / 110.0),
                r1Ratio: outerRatio + (3.8 / 110.0),
                tone: .outputMark
            ))
        }
        
        var a = 0.0
        var openSpan: (Double, Double)?
        for child in kids {
            let a1 = a + (tau * child.value) / total
            let tone: ArcItem.ToneKind = if child.id == open?.id {
                .openActive
            } else if child.isOther {
                .otherInner
            } else {
                .sibling
            }
            innerColorMap[child.id] = tone
            arcs.append(ArcItem(
                key: "in:\(child.id)",
                node: child,
                ring: .inner,
                isMark: false,
                a0: a,
                a1: a1,
                r0Ratio: Self.innerRatioRange.lowerBound,
                r1Ratio: Self.innerRatioRange.upperBound,
                tone: tone
            ))
            appendMark(for: child, a0: a, a1: a1, outerRatio: Self.innerRatioRange.upperBound, keyPrefix: "in:\(child.id)")
            if child.id == open?.id {
                openSpan = (a, a1)
            }
            a = a1
        }
        
        if let open, !open.children.isEmpty, let span = openSpan {
            let subTotal = max(1e-9, open.children.reduce(0.0) { $0 + $1.value })
            var b = span.0
            let subCount = open.children.count
            for (idx, sub) in open.children.enumerated() {
                let b1 = b + ((span.1 - span.0) * sub.value) / subTotal
                let tone: ArcItem.ToneKind = sub.isOther ? .otherOuter : .outerIndexed(index: idx, count: subCount)
                outerColorMap[sub.id] = tone
                arcs.append(ArcItem(
                    key: "out:\(sub.id)",
                    node: sub,
                    ring: .outer,
                    isMark: false,
                    a0: b,
                    a1: b1,
                    r0Ratio: Self.outerRatioRange.lowerBound,
                    r1Ratio: Self.outerRatioRange.upperBound,
                    tone: tone
                ))
                appendMark(for: sub, a0: b, a1: b1, outerRatio: Self.outerRatioRange.upperBound, keyPrefix: "out:\(sub.id)")
                b = b1
            }
        }
        
        // Ledger rows: siblings ordered by volume (keeping 其他 last), expanding `open.children` inline under `open`
        let orderedKids = kids.sorted { lhs, rhs in
            if lhs.isOther != rhs.isOther { return !lhs.isOther }
            return lhs.value > rhs.value
        }
        var rows: [LedgerRow] = []
        for child in orderedKids {
            let isOpen = (child.id == open?.id)
            rows.append(LedgerRow(
                node: child,
                ring: .inner,
                isOpenHeader: isOpen,
                isSubRow: false,
                fraction: child.value / total,
                tone: innerColorMap[child.id] ?? .sibling
            ))
            if isOpen, !child.children.isEmpty {
                let subOrdered = child.children.sorted { lhs, rhs in
                    if lhs.isOther != rhs.isOther { return !lhs.isOther }
                    return lhs.value > rhs.value
                }
                for sub in subOrdered {
                    rows.append(LedgerRow(
                        node: sub,
                        ring: .outer,
                        isOpenHeader: false,
                        isSubRow: true,
                        fraction: sub.value / max(1e-9, child.value),
                        tone: outerColorMap[sub.id] ?? .otherOuter
                    ))
                }
            }
        }
        
        return (arcs, rows)
    }
    
    
    /// Non-jumpy radial two-ring sunburst layout: displays every visible child's inner wedge AND
    /// all sub-children's outer arcs simultaneously around 0..2π so hover/click never teleports outer rings.
    static func radialLayout(focus: Node) -> (arcs: [ArcItem], rows: [LedgerRow], hueMap: [String: Int]) {
        let tau = Double.pi * 2.0
        let kids = focus.children.sorted { lhs, rhs in
            if lhs.isOther != rhs.isOther { return !lhs.isOther }
            return lhs.value > rhs.value
        }
        let total = max(1e-9, kids.reduce(0.0) { $0 + $1.value })
        let innerLow: CGFloat = 55.0 / 110.0
        let innerHigh: CGFloat = 78.5 / 110.0
        let outerLow: CGFloat = 80.5 / 110.0
        let outerHigh: CGFloat = 102.0 / 110.0
        
        var arcs: [ArcItem] = []
        var rows: [LedgerRow] = []
        var hueMap: [String: Int] = [:]
        
        var a = 0.0
        for (idx, child) in kids.enumerated() {
            let a1 = a + (tau * child.value) / total
            let hueIndex = child.isOther ? -1 : idx
            hueMap[child.id] = hueIndex
            
            let tone: ArcItem.ToneKind = child.isOther ? .otherInner : .sibling
            arcs.append(ArcItem(
                key: "in:\(child.id)",
                node: child,
                ring: .inner,
                isMark: false,
                a0: a,
                a1: a1,
                r0Ratio: innerLow,
                r1Ratio: innerHigh,
                tone: tone
            ))
            
            rows.append(LedgerRow(
                node: child,
                ring: .inner,
                isOpenHeader: false,
                isSubRow: false,
                fraction: child.value / total,
                tone: tone
            ))
            
            if !child.children.isEmpty {
                let subKids = child.children.sorted { lhs, rhs in
                    if lhs.isOther != rhs.isOther { return !lhs.isOther }
                    return lhs.value > rhs.value
                }
                let subTotal = max(1e-9, subKids.reduce(0.0) { $0 + $1.value })
                var b = a
                for (subIdx, sub) in subKids.enumerated() {
                    let b1 = b + ((a1 - a) * sub.value) / subTotal
                    let subTone: ArcItem.ToneKind = sub.isOther
                        ? .otherOuter
                        : .outerIndexed(index: subIdx, count: subKids.count)
                    hueMap[sub.id] = hueIndex
                    arcs.append(ArcItem(
                        key: "out:\(sub.id)",
                        node: sub,
                        ring: .outer,
                        isMark: false,
                        a0: b,
                        a1: b1,
                        r0Ratio: outerLow,
                        r1Ratio: outerHigh,
                        tone: subTone
                    ))
                    b = b1
                }
            }
            
            a = a1
        }
        
        return (arcs, rows, hueMap)
    }
    
    
    /// Gapless polar hit-testing exposed cleanly on layout engine for both hover UI and unit tests.
    static func gaplessHitTest(
        _ point: CGPoint,
        center: CGPoint,
        radius: CGFloat,
        arcs: [ArcItem]
    ) -> ArcItem? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let dist = hypot(dx, dy)
        let normR = dist / max(1, radius)
        guard normR >= (53.0 / 110.0), normR <= (105.0 / 110.0) else { return nil }
        
        var angle = atan2(dy, dx) + Double.pi * 0.5
        if angle < 0 { angle += Double.pi * 2.0 }
        
        let seamMid: CGFloat = 79.5 / 110.0
        let targetRing: Ring = normR < seamMid ? .inner : .outer
        
        if let exact = arcs.first(where: { !$0.isMark && $0.ring == targetRing && angle >= $0.a0 && angle <= $0.a1 }) {
            return exact
        }
        return arcs.first(where: { !$0.isMark && $0.ring == .inner && angle >= $0.a0 && angle <= $0.a1 })
    }
    
    
    static func buildTree(
        events recentAIEvents: [AIUsageEvent],
        models aiModels: [ModelUsageSummary],
        features aiFeatures: [FeatureUsageSummary],
        ai30Totals: AIUsageTotals
    ) -> Node {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        return Self.buildTree(
            windowEvents: recentAIEvents.filter { $0.timestamp >= cutoff },
            models: aiModels,
            features: aiFeatures,
            ai30Totals: ai30Totals
        )
    }


    static func buildTree(
        windowEvents events: [AIUsageEvent],
        models aiModels: [ModelUsageSummary],
        features aiFeatures: [FeatureUsageSummary],
        ai30Totals: AIUsageTotals
    ) -> Node {
        func featureDisplayName(_ key: String) -> String {
            AnalyticsManager.featureDisplayName(for: key)
        }
        
        func shortName(_ raw: String) -> String {
            AnalyticsManager.chineseModelDisplayName(raw)
        }
        
        var modelNodes: [Node] = []
        if !events.isEmpty {
            let groupedByModel = Dictionary(grouping: events, by: { $0.model.trimmingCharacters(in: .whitespacesAndNewlines) })
            modelNodes = groupedByModel.compactMap { rawModel, modelEvents in
                let name = rawModel.isEmpty ? "主力模型" : shortName(rawModel)
                let featGroups = Dictionary(grouping: modelEvents, by: { $0.feature })
                let featNodes: [Node] = featGroups.map { featureKey, featEvents in
                    let inTok = featEvents.reduce(0.0) { $0 + Double(max(0, $1.inputTokens)) }
                    let outTok = featEvents.reduce(0.0) { $0 + Double(max(0, $1.outputTokens)) }
                    let val = max(Double(featEvents.count * 120), inTok + outTok)
                    let fid = "model:\(name)/feat:\(featureKey)"
                    let ioNodes = [
                        Node(id: "\(fid)/in", name: "输入", value: max(1, inTok > 0 ? inTok : val * 0.62), outputValue: 0, requests: featEvents.count),
                        Node(id: "\(fid)/out", name: "生成", value: max(1, outTok > 0 ? outTok : val * 0.38), outputValue: outTok, requests: featEvents.count),
                    ]
                    return Node(
                        id: fid,
                        name: featureDisplayName(featureKey),
                        value: val,
                        outputValue: outTok,
                        requests: featEvents.count,
                        children: ioNodes
                    )
                }.sorted { $0.value > $1.value }
                
                let totalIn = modelEvents.reduce(0.0) { $0 + Double(max(0, $1.inputTokens)) }
                let totalOut = modelEvents.reduce(0.0) { $0 + Double(max(0, $1.outputTokens)) }
                let totalVal = max(Double(modelEvents.count * 150), totalIn + totalOut)
                return Node(
                    id: "model:\(name)",
                    name: name,
                    value: totalVal,
                    outputValue: totalOut,
                    requests: modelEvents.count,
                    children: featNodes
                )
            }.sorted { $0.value > $1.value }
        } else if !aiModels.isEmpty {
            let outShare: Double = ai30Totals.totalTokens > 0 ? Double(ai30Totals.outputTokens) / Double(ai30Totals.totalTokens) : 0.38
            modelNodes = aiModels.map { m in
                let name = shortName(m.model)
                let val = Double(m.totalTokens > 0 ? m.totalTokens : max(1, m.requests * 150))
                let featSum = max(1.0, aiFeatures.reduce(0.0) { $0 + Double($1.totalTokens > 0 ? $1.totalTokens : max(1, $1.requests * 120)) })
                let featNodes: [Node] = aiFeatures.map { f in
                    let fRatio = Double(f.totalTokens > 0 ? f.totalTokens : max(1, f.requests * 120)) / featSum
                    let fw = max(1, val * fRatio)
                    let fid = "model:\(name)/feat:\(f.feature)"
                    return Node(
                        id: fid,
                        name: f.displayName.isEmpty ? featureDisplayName(f.feature) : f.displayName,
                        value: fw,
                        outputValue: fw * outShare,
                        requests: f.requests,
                        children: [
                            Node(id: "\(fid)/in", name: "输入", value: max(1, fw * (1 - outShare))),
                            Node(id: "\(fid)/out", name: "生成", value: max(1, fw * outShare), outputValue: fw * outShare),
                        ]
                    )
                }
                return Node(
                    id: "model:\(name)",
                    name: name,
                    value: val,
                    outputValue: Double(m.outputTokens),
                    requests: m.requests,
                    children: featNodes
                )
            }
        } else {
            let defaults: [(String, Double)] = [("主力模型", 62), ("轻量模型", 38)]
            modelNodes = defaults.map { name, weight in
                let featNodes = [("续写", 0.44), ("翻译", 0.30), ("摘要", 0.26)].map { fName, frac in
                    let fw = weight * frac
                    return Node(
                        id: "model:\(name)/feat:\(fName)",
                        name: fName,
                        value: fw,
                        outputValue: fw * 0.38,
                        children: [
                            Node(id: "model:\(name)/feat:\(fName)/in", name: "输入", value: fw * 0.62),
                            Node(id: "model:\(name)/feat:\(fName)/out", name: "生成", value: fw * 0.38, outputValue: fw * 0.38),
                        ]
                    )
                }
                return Node(
                    id: "model:\(name)",
                    name: name,
                    value: weight,
                    outputValue: weight * 0.38,
                    children: featNodes
                )
            }
        }
        
        let rootSum = max(1.0, modelNodes.reduce(0.0) { $0 + $1.value })
        let rawRoot = Node(
            id: "root",
            name: "30日用量",
            value: rootSum,
            outputValue: Double(ai30Totals.outputTokens),
            requests: ai30Totals.requests,
            children: modelNodes
        )
        return Self.prepareTree(rawRoot, fold: false)
    }
}



// MARK: - Unified Writing Telemetry & Yearly Heatmap Card (今日码字 × 热力图 × 数学曲线双向联动)

private struct DashboardHeatmapCard: View {
    
    let yearlyHeatmap: YearlyHeatmapData
    let today: DailyWritingStats
    let days14: [DashboardSnapshot.ChartDay]
    let trendCurve14: MathematicalTrendCurveEngine.Result
    let aiTrendCurve14: MathematicalTrendCurveEngine.Result
    let currentStreak: Int
    let availableYears: [Int]
    @Binding var selectedYear: Int
    let compact: Bool
    var cornerRadius: CGFloat = 14
    var overPhoto: Bool = false
    let palette: DashPalette
    
    @State private var hoveredHit: HeatmapGridLayout.Hit?
    @State private var hoveredBarDayID: String?
    @State private var selectedEndWeek: Int?
    @State private var trendDragAnchorEndWeek: Int?
    @State private var heatmapDragAnchorEndWeek: Int?
    @State private var heatmapDragStartsInsideScope = false
    @State private var isDraggingTrend = false
    @State private var isDraggingHeatmap = false
    @State private var cachedWindowKey = ""
    @State private var cachedWindowSlice: HeatmapTrendWindowEngine.Slice?
    @State private var waveReveal: CGFloat = DashMotion.isReducedMotion ? 1.0 : 0.0
    @State private var isPrevYearHovered = false
    @State private var isNextYearHovered = false
    
    
    private var previousYear: Int? {
        self.availableYears.last { $0 < self.yearlyHeatmap.year }
    }
    
    private var nextYear: Int? {
        self.availableYears.first { $0 > self.yearlyHeatmap.year }
    }
    
    private var isDraggingWindow: Bool {
        self.isDraggingTrend || self.isDraggingHeatmap
    }
    
    private var activeLinkedDayID: String? {
        guard !self.isDraggingWindow else { return nil }
        return self.hoveredBarDayID ?? self.hoveredHit?.cell.id
    }
    
    private var windowCacheKey: String {
        "\(self.yearlyHeatmap.year)|\(self.yearlyHeatmap.weeks.count)|\(self.yearlyHeatmap.totalTypedChars)|\(self.yearlyHeatmap.activeDays)|\(self.selectedEndWeek ?? -1)"
    }
    
    private var activeWindowSlice: HeatmapTrendWindowEngine.Slice {
        if self.cachedWindowKey == self.windowCacheKey, let cached = self.cachedWindowSlice {
            return cached
        }
        return HeatmapTrendWindowEngine.slice(
            weeks: self.yearlyHeatmap.weeks,
            requestedEndWeek: self.selectedEndWeek
        )
    }
    
    private func activeReadout(windowDays: [DashboardSnapshot.ChartDay]) -> (label: String, total: Int, typed: Int, ai: Int) {
        if !self.isDraggingWindow,
           let barID = self.hoveredBarDayID,
           let day = windowDays.first(where: { $0.id == barID })
        {
            return (Self.shortDateFormatter.string(from: day.date), day.typed + day.ai, day.typed, day.ai)
        }
        if !self.isDraggingWindow, let cell = self.hoveredHit?.cell {
            return (Self.shortDateFormatter.string(from: cell.date), cell.typedChars + cell.aiCompletedChars, cell.typedChars, cell.aiCompletedChars)
        }
        let total = self.today.typedChars + self.today.aiCompletedChars
        return ("今日码字", total, self.today.typedChars, self.today.aiCompletedChars)
    }
    
    private func formattedWindowRange(_ slice: HeatmapTrendWindowEngine.Slice) -> String {
        guard let start = slice.startDate, let end = slice.endDate else { return "" }
        let s = Self.compactMonthDayFormatter.string(from: start)
        let e = Self.compactMonthDayFormatter.string(from: end)
        return s == e ? s : "\(s) – \(e)"
    }
    
    private func syncWindowCache() {
        let key = self.windowCacheKey
        guard self.cachedWindowKey != key else { return }
        self.cachedWindowSlice = HeatmapTrendWindowEngine.slice(
            weeks: self.yearlyHeatmap.weeks,
            requestedEndWeek: self.selectedEndWeek
        )
        self.cachedWindowKey = key
    }
    
    
    var body: some View {
        let slice = self.activeWindowSlice
        let readout = self.activeReadout(windowDays: slice.days)
        let isInspecting = (self.activeLinkedDayID != nil)
        let weekCount = max(1, self.yearlyHeatmap.weeks.count)
        let avgWindow = Int(slice.totalCurve.averageValue.rounded())
        
        VStack(alignment: .leading, spacing: self.compact ? 4 : 6) {
            self.topTelemetryBar(readout: readout, isInspecting: isInspecting)
            
            // Tightly coupled Upright 2-Week Heatmap Frame -> Window Bridge -> Draggable Telemetry Wave
            GeometryReader { bodyGeo in
                let gap: CGFloat = self.compact ? 5 : 6
                let bridgeH: CGFloat = 18
                let minWaveH: CGFloat = self.compact ? 50 : 66
                let rawHeatmapH = HeatmapGridLayout.intrinsicHeight(forWidth: bodyGeo.size.width, weekCount: weekCount)
                let maxHeatmapH = max(76, bodyGeo.size.height - bridgeH - gap * 2 - minWaveH)
                let targetHeatmapH = min(rawHeatmapH, maxHeatmapH)
                let layout = HeatmapGridLayout.compute(
                    size: CGSize(width: bodyGeo.size.width, height: targetHeatmapH),
                    weekCount: weekCount
                )
                let heatmapH = layout.canvasHeight
                
                VStack(alignment: .leading, spacing: gap) {
                    self.heatmapScrollLayer(
                        layout: layout,
                        heatmapH: heatmapH,
                        weekCount: weekCount,
                        range: slice.range
                    )
                    
                    self.windowBridgeBar(
                        slice: slice,
                        readout: readout,
                        isInspecting: isInspecting,
                        avgWindow: avgWindow,
                        height: bridgeH
                    )
                    
                    self.draggableTrendWaveWell(
                        slice: slice,
                        weekCount: weekCount
                    )
                }
            }
        }
        .padding(self.compact ? 11 : 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCardSurface(palette: self.palette, cornerRadius: self.cornerRadius, overPhoto: self.overPhoto)
        .onAppear {
            self.syncWindowCache()
            guard self.waveReveal < 1.0 else { return }
            withAnimation(DashMotion.resolve(DashMotion.chartReveal.delay(0.10))) {
                self.waveReveal = 1.0
            }
        }
        .onChange(of: self.yearlyHeatmap.year) { _, _ in
            self.selectedEndWeek = nil
            self.hoveredHit = nil
            self.hoveredBarDayID = nil
            self.syncWindowCache()
        }
        .onChange(of: self.windowCacheKey) { _, _ in
            self.syncWindowCache()
        }
    }
    
    
    @ViewBuilder
    private func topTelemetryBar(
        readout: (label: String, total: Int, typed: Int, ai: Int),
        isInspecting: Bool
    ) -> some View {
        let countGradient = LinearGradient(
            colors: isInspecting
                ? [self.palette.tokens.heat3, self.palette.tokens.heat4]
                : [self.palette.pine, self.palette.pine.opacity(0.78)],
            startPoint: .top,
            endPoint: .bottom
        )
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(isInspecting ? self.palette.tokens.heat3 : self.palette.tokens.heat2)
                        .frame(width: 5.5, height: 5.5)
                    Text(isInspecting ? readout.label : AppLanguage.text("今日码字", en: "Typed Today"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isInspecting ? self.palette.tokens.heat3 : self.palette.mutedInk)
                }
                
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(readout.total.formatted())
                        .font(.system(size: self.compact ? 17.5 : 20.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(countGradient)
                        .contentTransition(.numericText())
                        .animation(DashMotion.resolve(DashMotion.quick), value: readout.total)
                    Text("字")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(self.palette.mutedInk)
                }
            }
            
            Spacer(minLength: 4)
            
            if !self.compact {
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                            .fill(level == 0 ? (self.overPhoto ? Color.white.opacity(self.palette.tokens.isDark ? 0.12 : 0.62) : self.palette.emptyDot) : self.palette.heat(level))
                            .overlay(
                                RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                                    .strokeBorder(self.palette.hairline.opacity(level == 0 ? 0.9 : 0.35), lineWidth: 0.5)
                            )
                            .frame(width: 8.5, height: 8.5)
                    }
                }
                .padding(.trailing, 4)
            }
            
            HStack(spacing: 2) {
                Button {
                    if let prev = self.previousYear {
                        withAnimation(DashMotion.resolve(DashMotion.quick)) {
                            self.selectedYear = prev
                        }
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(self.previousYear != nil ? (self.isPrevYearHovered ? self.palette.pine : self.palette.secondaryInk) : self.palette.pine.opacity(0.20))
                        .frame(width: 20, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(self.isPrevYearHovered && self.previousYear != nil ? self.palette.insetHover : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(self.previousYear == nil)
                .onHover { hovering in
                    withAnimation(DashMotion.resolve(DashMotion.quick)) {
                        self.isPrevYearHovered = hovering
                    }
                }
                
                Text("\(String(self.yearlyHeatmap.year))")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(self.palette.pine)
                    .contentTransition(.numericText())
                
                Button {
                    if let next = self.nextYear {
                        withAnimation(DashMotion.resolve(DashMotion.quick)) {
                            self.selectedYear = next
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(self.nextYear != nil ? (self.isNextYearHovered ? self.palette.pine : self.palette.secondaryInk) : self.palette.pine.opacity(0.20))
                        .frame(width: 20, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(self.isNextYearHovered && self.nextYear != nil ? self.palette.insetHover : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(self.nextYear == nil)
                .onHover { hovering in
                    withAnimation(DashMotion.resolve(DashMotion.quick)) {
                        self.isNextYearHovered = hovering
                    }
                }
            }
            .padding(.horizontal, 4)
            .frame(height: 22)
            .background(self.palette.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
    
    
    @ViewBuilder
    private func heatmapScrollLayer(
        layout: HeatmapGridLayout,
        heatmapH: CGFloat,
        weekCount: Int,
        range: HeatmapTrendWindowEngine.WindowRange
    ) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: layout.gridOriginX, height: 1)
                        ForEach(0..<weekCount, id: \.self) { col in
                            Color.clear
                                .frame(width: layout.pitch, height: 1)
                                .id(col)
                        }
                    }
                    .allowsHitTesting(false)
                    
                    HeatmapStaticBaseCanvas(
                        yearlyHeatmap: self.yearlyHeatmap,
                        scopeStartWeek: range.startWeek,
                        scopeEndWeek: range.endWeek,
                        isDraggingScope: self.isDraggingWindow,
                        layout: layout,
                        heatmapHeight: heatmapH,
                        overPhoto: self.overPhoto,
                        palette: self.palette
                    )
                    .equatable()
                    
                    if let linkedID = self.activeLinkedDayID {
                        Canvas { context, _ in
                            for (colIndex, week) in self.yearlyHeatmap.weeks.enumerated() {
                                for (rowIndex, cell) in week.enumerated() {
                                    guard rowIndex < 7, !cell.isOutOfYear, !cell.isFuture, cell.id == linkedID else { continue }
                                    let rect = layout.cellRect(col: colIndex, row: rowIndex)
                                    let haloRect = rect.insetBy(dx: -1.4, dy: -1.4)
                                    let haloPath = RoundedRectangle(cornerRadius: layout.cornerRadius + 1.2, style: .continuous)
                                        .path(in: haloRect)
                                    let path = RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                                        .path(in: rect)
                                    context.fill(haloPath, with: .color(self.palette.tokens.heat3.opacity(0.24)))
                                    context.fill(path, with: .color(cell.level == 0 ? self.palette.tokens.heat2 : self.palette.heat(cell.level)))
                                    context.stroke(
                                        haloPath,
                                        with: .color(self.palette.tokens.heat4.opacity(0.92)),
                                        lineWidth: 1.35
                                    )
                                    return
                                }
                            }
                        }
                        .frame(width: layout.canvasWidth, height: heatmapH)
                        .allowsHitTesting(false)
                    }
                    
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: layout.canvasWidth, height: heatmapH)
                        .onContinuousHover { phase in
                            guard !self.isDraggingWindow else { return }
                            switch phase {
                                case .active(let location):
                                    let hit = layout.hitTestCoord(point: location, weeks: self.yearlyHeatmap.weeks)
                                    if hit != self.hoveredHit {
                                        self.hoveredHit = hit
                                    }
                                case .ended:
                                    if self.hoveredHit != nil {
                                        self.hoveredHit = nil
                                    }
                            }
                        }
                        .onTapGesture(coordinateSpace: .local) { location in
                            let target = HeatmapTrendWindowEngine.endWeekForHeatmapTap(
                                locationX: location.x,
                                layout: layout,
                                weekCount: weekCount
                            )
                            self.selectedEndWeek = target
                        }
                        .gesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .local)
                                .onChanged { value in
                                    if self.heatmapDragAnchorEndWeek == nil {
                                        let scopeBox = layout.scopeRect(
                                            minCol: range.startWeek,
                                            maxCol: range.endWeek
                                        ).insetBy(dx: -8, dy: -6)
                                        self.heatmapDragStartsInsideScope = scopeBox.contains(value.startLocation)
                                        self.heatmapDragAnchorEndWeek = range.endWeek
                                        self.isDraggingHeatmap = true
                                        self.hoveredHit = nil
                                        self.hoveredBarDayID = nil
                                    }
                                    let nextEnd: Int
                                    if self.heatmapDragStartsInsideScope, let anchor = self.heatmapDragAnchorEndWeek {
                                        nextEnd = HeatmapTrendWindowEngine.endWeekForHeatmapDrag(
                                            anchorEndWeek: anchor,
                                            translationX: value.translation.width,
                                            pitch: layout.pitch,
                                            weekCount: weekCount
                                        )
                                    } else {
                                        nextEnd = HeatmapTrendWindowEngine.endWeekForHeatmapTap(
                                            locationX: value.location.x,
                                            layout: layout,
                                            weekCount: weekCount
                                        )
                                    }
                                    if nextEnd != self.selectedEndWeek {
                                        self.selectedEndWeek = nextEnd
                                    }
                                }
                                .onEnded { _ in
                                    self.heatmapDragAnchorEndWeek = nil
                                    self.heatmapDragStartsInsideScope = false
                                    self.isDraggingHeatmap = false
                                }
                        )
                    
                    if !self.isDraggingWindow, let hit = self.hoveredHit {
                        self.hoverTooltip(
                            hit: hit,
                            layout: layout,
                            in: CGSize(width: layout.canvasWidth, height: heatmapH)
                        )
                    }
                }
            }
            .defaultScrollAnchor(.trailing)
            .frame(height: heatmapH)
            .onChange(of: range.endWeek) { _, newEndWeek in
                guard !self.isDraggingHeatmap else { return }
                withAnimation(DashMotion.resolve(DashMotion.quick)) {
                    scrollProxy.scrollTo(newEndWeek, anchor: .center)
                }
            }
        }
    }
    
    
    @ViewBuilder
    private func windowBridgeBar(
        slice: HeatmapTrendWindowEngine.Slice,
        readout: (label: String, total: Int, typed: Int, ai: Int),
        isInspecting: Bool,
        avgWindow: Int,
        height: CGFloat
    ) -> some View {
        let rangeText = self.formattedWindowRange(slice)
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(self.palette.accentFill.opacity(self.palette.tokens.isDark ? 0.16 : 0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .strokeBorder(self.palette.accentFill.opacity(self.palette.tokens.isDark ? 0.58 : 0.48), lineWidth: 1.0)
                    )
                    .frame(width: 9, height: 9)
                
                Text(
                    slice.range.isLatest
                        ? AppLanguage.text("两周趋势", en: "2W Trend")
                        : rangeText
                )
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(slice.range.isLatest ? self.palette.mutedInk : self.palette.pine)
                .fixedSize(horizontal: true, vertical: false)
                
                if slice.range.isLatest, !rangeText.isEmpty, !self.compact {
                    Text(rangeText)
                        .font(.system(size: 10, weight: .regular).monospacedDigit())
                        .foregroundStyle(self.palette.mutedInk.opacity(0.82))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            
            HStack(spacing: 1) {
                Button {
                    let prev = HeatmapTrendWindowEngine.clampedRange(
                        weekCount: self.yearlyHeatmap.weeks.count,
                        requestedEndWeek: slice.range.endWeek - 1
                    ).endWeek
                    self.selectedEndWeek = prev
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(slice.range.canStepBackward ? self.palette.secondaryInk : self.palette.pine.opacity(0.18))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!slice.range.canStepBackward)
                
                Button {
                    let next = HeatmapTrendWindowEngine.clampedRange(
                        weekCount: self.yearlyHeatmap.weeks.count,
                        requestedEndWeek: slice.range.endWeek + 1
                    ).endWeek
                    self.selectedEndWeek = (next >= slice.range.maxEndWeek) ? nil : next
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(slice.range.canStepForward ? self.palette.secondaryInk : self.palette.pine.opacity(0.18))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!slice.range.canStepForward)
            }
            
            if !slice.range.isLatest {
                Button {
                    self.selectedEndWeek = nil
                } label: {
                    Text(AppLanguage.text("最新", en: "Latest"))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(self.palette.secondaryInk)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(self.palette.inset)
                        )
                }
                .buttonStyle(.plain)
            }
            
            Rectangle()
                .fill(self.palette.hairline)
                .frame(height: 0.7)
            
            if isInspecting {
                Text("手写 \(readout.typed.formatted()) · AI \(readout.ai.formatted())")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(self.palette.emerald)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(self.palette.accentFill)
                            .frame(width: 5, height: 5)
                        Text(AppLanguage.text("手写", en: "Typed"))
                    }
                    HStack(spacing: 3) {
                        Circle()
                            .fill(self.palette.emerald)
                            .frame(width: 5, height: 5)
                        Text("AI")
                    }
                    if avgWindow > 0 {
                        Text("· 日均 \(avgWindow.formatted()) 字")
                    }
                }
                .font(.system(size: 10, weight: .regular).monospacedDigit())
                .foregroundStyle(self.palette.mutedInk)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(height: height)
    }
    
    
    @ViewBuilder
    private func draggableTrendWaveWell(
        slice: HeatmapTrendWindowEngine.Slice,
        weekCount: Int
    ) -> some View {
        GeometryReader { waveGeo in
            let days = slice.days
            let count = days.count
            TelemetryWaveCanvas(
                days14: days,
                curve: slice.totalCurve,
                aiCurve: slice.aiCurve,
                activeLinkedDayID: self.activeLinkedDayID,
                compact: self.compact,
                palette: self.palette,
                reveal: self.waveReveal
            )
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard count > 0, !self.isDraggingWindow else { return }
                let padX: CGFloat = 6
                let plotW = max(10, waveGeo.size.width - padX * 2)
                switch phase {
                    case .active(let loc):
                        let norm = max(0, min(1, (loc.x - padX) / plotW))
                        let idx = min(count - 1, max(0, Int((norm * CGFloat(max(1, count - 1))).rounded())))
                        let nextID = days[idx].id
                        if nextID != self.hoveredBarDayID {
                            self.hoveredBarDayID = nextID
                        }
                    case .ended:
                        if self.hoveredBarDayID != nil {
                            self.hoveredBarDayID = nil
                        }
                }
            }
            .onTapGesture(count: 2) {
                if !slice.range.isLatest {
                    self.selectedEndWeek = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .local)
                    .onChanged { value in
                        if self.trendDragAnchorEndWeek == nil {
                            self.trendDragAnchorEndWeek = slice.range.endWeek
                            self.isDraggingTrend = true
                            self.hoveredBarDayID = nil
                            self.hoveredHit = nil
                        }
                        guard let anchor = self.trendDragAnchorEndWeek else { return }
                        let plotW = max(40, waveGeo.size.width - 12)
                        let nextEnd = HeatmapTrendWindowEngine.endWeekForTrendDrag(
                            anchorEndWeek: anchor,
                            translationX: value.translation.width,
                            plotWidth: plotW,
                            weekCount: weekCount
                        )
                        if nextEnd != self.selectedEndWeek {
                            self.selectedEndWeek = (nextEnd >= slice.range.maxEndWeek) ? nil : nextEnd
                        }
                    }
                    .onEnded { _ in
                        self.trendDragAnchorEndWeek = nil
                        self.isDraggingTrend = false
                    }
            )
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: DashboardCornerMetrics.nestedWellRadius, style: .continuous)
                .fill(self.palette.inset.opacity(self.palette.tokens.isDark ? (self.isDraggingTrend ? 0.52 : 0.38) : (self.overPhoto ? 0.44 : (self.isDraggingTrend ? 0.72 : 0.58))))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DashboardCornerMetrics.nestedWellRadius, style: .continuous)
                .strokeBorder(self.isDraggingTrend ? self.palette.hairlineStrong : Color.clear, lineWidth: 0.8)
        )
    }
    
    
    @ViewBuilder
    private func hoverTooltip(hit: HeatmapGridLayout.Hit, layout: HeatmapGridLayout, in size: CGSize) -> some View {
        let cellRect = layout.cellRect(col: hit.col, row: hit.row)
        let total = hit.cell.typedChars + hit.cell.aiCompletedChars
        let tipX = min(max(62, cellRect.midX), max(62, size.width - 62))
        let tipY = max(16, cellRect.minY - 14)
        
        Text("\(Self.shortDateFormatter.string(from: hit.cell.date)) · \(total.formatted()) 字")
            .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(self.palette.pine)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(self.palette.card.opacity(0.96))
                    .shadow(color: self.palette.cardShadow, radius: 6, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(self.palette.hairlineStrong, lineWidth: 0.7)
            )
            .position(x: tipX, y: tipY)
            .allowsHitTesting(false)
    }
    
    
    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日"
        return f
    }()
    
    private static let compactMonthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()
}


/// Animatable dual-layer 14-day telemetry wave (bars grow smoothly from baseline + C¹ spline sweeps left-to-right).
private struct TelemetryWaveCanvas: View, Animatable {
    
    let days14: [DashboardSnapshot.ChartDay]
    let curve: MathematicalTrendCurveEngine.Result
    let aiCurve: MathematicalTrendCurveEngine.Result
    let activeLinkedDayID: String?
    let compact: Bool
    let palette: DashPalette
    var reveal: CGFloat
    
    var animatableData: CGFloat {
        get { self.reveal }
        set { self.reveal = newValue }
    }
    
    
    var body: some View {
        let count = self.days14.count
        let progress = max(0.0, min(1.0, self.reveal))
        
        Canvas { context, size in
            guard size.width > 16, size.height > 14, !self.curve.samples.isEmpty else { return }
            let padX: CGFloat = 6
            let padTop: CGFloat = 6
            let padBot: CGFloat = 4
            let plotW = max(10, size.width - padX * 2)
            let plotH = max(8, size.height - padTop - padBot)
            let maxV = max(1.0, self.curve.maxScale)
            
            func pt(t: Double, val: Double) -> CGPoint {
                let x = padX + CGFloat(t) * plotW
                let y = padTop + plotH * CGFloat(1.0 - min(1.0, max(0.0, val / maxV)))
                return CGPoint(x: x, y: y)
            }
            
            // 0. Base & Mean horizon reference hairlines
            let baseY = padTop + plotH
            var baseRef = Path()
            baseRef.move(to: CGPoint(x: padX, y: baseY))
            baseRef.addLine(to: CGPoint(x: size.width - padX, y: baseY))
            context.stroke(baseRef, with: .color(self.palette.hairline), lineWidth: 0.7)
            
            if self.curve.averageValue > 0 {
                let avgY = pt(t: 0, val: self.curve.averageValue).y
                var avgLine = Path()
                avgLine.move(to: CGPoint(x: padX, y: avgY))
                avgLine.addLine(to: CGPoint(x: size.width - padX, y: avgY))
                context.stroke(
                    avgLine,
                    with: .color(self.palette.secondaryInk.opacity(0.24 * Double(progress))),
                    style: StrokeStyle(lineWidth: 0.75, dash: [3, 3])
                )
            }
            
            // 1. Slim stacked daily impulse bars rising smoothly with wave reveal
            self.drawDailyImpulseBars(
                in: &context,
                count: count,
                padX: padX,
                plotW: plotW,
                plotH: plotH,
                baseY: baseY,
                maxV: maxV,
                progress: progress
            )
            
            // Left-to-right progressive clip for splines & envelope
            let clipW = progress >= 0.999 ? size.width : (padX + plotW * progress + 4)
            context.drawLayer { layerCtx in
                layerCtx.clip(to: Path(CGRect(x: 0, y: 0, width: clipW, height: size.height)))
                
                // 2. Gaussian ±0.65σ confidence envelope corridor
                var bandPath = Path()
                for (idx, s) in self.curve.samples.enumerated() {
                    let p = pt(t: s.t, val: s.upper)
                    if idx == 0 { bandPath.move(to: p) } else { bandPath.addLine(to: p) }
                }
                for s in self.curve.samples.reversed() {
                    bandPath.addLine(to: pt(t: s.t, val: s.lower))
                }
                bandPath.closeSubpath()
                layerCtx.fill(bandPath, with: .color(self.palette.accentFill.opacity(0.09)))
                
                // 3. Secondary AI Co-Writing Spline
                if self.aiCurve.peakValue > 0, !self.aiCurve.samples.isEmpty {
                    var aiPath = Path()
                    for (idx, s) in self.aiCurve.samples.enumerated() {
                        let p = pt(t: s.t, val: s.value)
                        if idx == 0 { aiPath.move(to: p) } else { aiPath.addLine(to: p) }
                    }
                    layerCtx.stroke(
                        aiPath,
                        with: .color(self.palette.emerald.opacity(0.75)),
                        style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                    )
                }
                
                // 4. Primary Total C¹ Hermite Spline & Area Fill
                var areaPath = Path()
                var linePath = Path()
                for (idx, s) in self.curve.samples.enumerated() {
                    let p = pt(t: s.t, val: s.value)
                    if idx == 0 {
                        areaPath.move(to: CGPoint(x: p.x, y: baseY))
                        areaPath.addLine(to: p)
                        linePath.move(to: p)
                    } else {
                        areaPath.addLine(to: p)
                        linePath.addLine(to: p)
                    }
                }
                if let last = self.curve.samples.last {
                    areaPath.addLine(to: CGPoint(x: pt(t: last.t, val: last.value).x, y: baseY))
                    areaPath.closeSubpath()
                }
                layerCtx.fill(
                    areaPath,
                    with: .linearGradient(
                        Gradient(colors: [self.palette.accentFill.opacity(0.14), self.palette.accentFill.opacity(0.01)]),
                        startPoint: CGPoint(x: size.width * 0.5, y: padTop),
                        endPoint: CGPoint(x: size.width * 0.5, y: baseY)
                    )
                )
                layerCtx.stroke(
                    linePath,
                    with: .color(self.palette.accentFill),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                )
            }
            
            // 5. Knot dots + 2D Hover Crosshair
            self.drawKnotDotsAndCrosshair(
                in: &context,
                size: size,
                count: count,
                padX: padX,
                padTop: padTop,
                plotW: plotW,
                plotH: plotH,
                baseY: baseY,
                maxV: maxV,
                progress: progress
            )
        }
    }
    
    
    private func drawDailyImpulseBars(
        in context: inout GraphicsContext,
        count: Int,
        padX: CGFloat,
        plotW: CGFloat,
        plotH: CGFloat,
        baseY: CGFloat,
        maxV: Double,
        progress: CGFloat
    ) {
        let denom = Double(max(1, count - 1))
        let barW: CGFloat = self.compact ? 4 : 5
        for (idx, day) in self.days14.enumerated() {
            let totalV = Double(day.typed + day.ai)
            guard totalV > 0 else { continue }
            let t = count > 1 ? Double(idx) / denom : 0.5
            let barProgress = max(0.0, min(1.0, (progress * 1.25) - CGFloat(t) * 0.25))
            guard barProgress > 0.01 else { continue }
            let cx = padX + CGFloat(t) * plotW
            let totalH = max(2, plotH * CGFloat(min(1.0, totalV / maxV)) * barProgress)
            let aiH = totalH * CGFloat(Double(day.ai) / totalV)
            let typedH = totalH - aiH
            let isLinked = (self.activeLinkedDayID == day.id)
            
            if typedH > 0.5 {
                let rect = CGRect(x: cx - barW * 0.5, y: baseY - typedH, width: barW, height: typedH)
                context.fill(
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous).path(in: rect),
                    with: .color(self.palette.accentFill.opacity(isLinked ? 0.42 : 0.16))
                )
            }
            if aiH > 0.5 {
                let rect = CGRect(x: cx - barW * 0.5, y: baseY - totalH, width: barW, height: max(1, aiH))
                context.fill(
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous).path(in: rect),
                    with: .color(self.palette.emerald.opacity(isLinked ? 0.58 : 0.28))
                )
            }
        }
    }
    
    
    private func drawKnotDotsAndCrosshair(
        in context: inout GraphicsContext,
        size: CGSize,
        count: Int,
        padX: CGFloat,
        padTop: CGFloat,
        plotW: CGFloat,
        plotH: CGFloat,
        baseY: CGFloat,
        maxV: Double,
        progress: CGFloat
    ) {
        let denom = Double(max(1, count - 1))
        for (idx, day) in self.days14.enumerated() {
            let t = count > 1 ? Double(idx) / denom : 0.5
            guard CGFloat(t) <= progress + 0.04 else { continue }
            let val = Double(day.typed + day.ai)
            let p = CGPoint(
                x: padX + CGFloat(t) * plotW,
                y: padTop + plotH * CGFloat(1.0 - min(1.0, max(0.0, val / maxV)))
            )
            let isLinked = (self.activeLinkedDayID == day.id)
            let isPeak = (self.curve.peakIndex == idx)
            let dotAlpha = min(1.0, max(0.0, Double((progress - CGFloat(t) + 0.08) / 0.14)))
            
            if isLinked {
                var cross = Path()
                cross.move(to: CGPoint(x: p.x, y: padTop))
                cross.addLine(to: CGPoint(x: p.x, y: baseY))
                cross.move(to: CGPoint(x: padX, y: p.y))
                cross.addLine(to: CGPoint(x: size.width - padX, y: p.y))
                context.stroke(cross, with: .color(self.palette.emerald.opacity(0.45)), style: StrokeStyle(lineWidth: 0.9, dash: [2, 2]))
                
                let halo = CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11)
                context.fill(Circle().path(in: halo), with: .color(self.palette.emerald.opacity(0.24)))
                let dot = CGRect(x: p.x - 3.2, y: p.y - 3.2, width: 6.4, height: 6.4)
                context.fill(Circle().path(in: dot), with: .color(self.palette.emerald))
            } else if isPeak {
                let ring = CGRect(x: p.x - 3.0, y: p.y - 3.0, width: 6.0, height: 6.0)
                context.fill(Circle().path(in: ring), with: .color(self.palette.card.opacity(dotAlpha)))
                context.stroke(Circle().path(in: ring), with: .color(self.palette.emerald.opacity(dotAlpha)), lineWidth: 1.5)
            } else if val > 0 {
                let dot = CGRect(x: p.x - 1.6, y: p.y - 1.6, width: 3.2, height: 3.2)
                context.fill(Circle().path(in: dot), with: .color(self.palette.accentFill.opacity(0.80 * dotAlpha)))
            }
        }
    }
}


/// Static 365-cell heatmap layer isolated from transient hover state (`Equatable` + async Canvas).
private struct HeatmapStaticBaseCanvas: View, Equatable {
    
    let yearlyHeatmap: YearlyHeatmapData
    let scopeStartWeek: Int
    let scopeEndWeek: Int
    let isDraggingScope: Bool
    let layout: HeatmapGridLayout
    let heatmapHeight: CGFloat
    var overPhoto: Bool = false
    let palette: DashPalette
    
    
    var body: some View {
        let isDark = self.palette.tokens.isDark
        let emptyCellFill: Color = if self.overPhoto {
            isDark
                ? Color.white.opacity(0.08)
                : Color.white.opacity(0.56)
        } else {
            self.palette.emptyDot
        }
        let emptyCellStroke: Color = if self.overPhoto {
            isDark
                ? Color.white.opacity(0.07)
                : self.palette.pine.opacity(0.085)
        } else {
            self.palette.hairline.opacity(0.55)
        }
        let scopeTint = self.palette.tokens.heat3
        let todayKey = AnalyticsManager.dateKey()
        let weekCount = self.yearlyHeatmap.weeks.count
        
        Canvas(rendersAsynchronously: true) { context, canvasSize in
            guard canvasSize.width.isFinite, canvasSize.height.isFinite,
                  canvasSize.width > 10, canvasSize.height > 10 else { return }
            
            var lastLabelRightX: CGFloat = -100
            for marker in self.yearlyHeatmap.monthLabels where marker.month == 1 || marker.month == 4 || marker.month == 7 || marker.month == 10 {
                let x = self.layout.gridOriginX + CGFloat(marker.weekIndex) * self.layout.pitch
                guard x >= lastLabelRightX + 28 else { continue }
                lastLabelRightX = x
                context.draw(
                    Text("\(marker.month)月")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.palette.pine.opacity(0.54)),
                    at: CGPoint(x: x, y: HeatmapGridLayout.monthLabelBaselineY),
                    anchor: .leading
                )
            }
            
            // Upright, symmetrical 2-week rectangular lens strictly centered in the cell gutters
            let hasScope = weekCount > 0 && self.scopeStartWeek <= self.scopeEndWeek && self.scopeEndWeek < weekCount
            let scopeBox = hasScope
                ? self.layout.scopeRect(minCol: max(0, self.scopeStartWeek), maxCol: min(weekCount - 1, self.scopeEndWeek))
                : .zero
            let scopePath = hasScope
                ? RoundedRectangle(cornerRadius: self.layout.scopeCornerRadius, style: .continuous).path(in: scopeBox)
                : Path()
            
            if hasScope {
                let fillOpacity: Double = isDark
                    ? (self.isDraggingScope ? 0.22 : 0.14)
                    : (self.isDraggingScope ? 0.16 : 0.095)
                context.fill(scopePath, with: .color(scopeTint.opacity(fillOpacity)))
            }
            
            var todayRect: CGRect?
            for (colIndex, week) in self.yearlyHeatmap.weeks.enumerated() {
                for (rowIndex, cell) in week.enumerated() {
                    guard rowIndex < 7, !cell.isOutOfYear else { continue }
                    let rect = self.layout.cellRect(col: colIndex, row: rowIndex)
                    let path = RoundedRectangle(cornerRadius: self.layout.cornerRadius, style: .continuous)
                        .path(in: rect)
                    if cell.isFuture {
                        // Subtle balanced placeholder slots for upcoming days in the current week
                        context.fill(path, with: .color(emptyCellFill.opacity(isDark ? 0.22 : 0.32)))
                        context.stroke(path, with: .color(self.palette.hairline.opacity(0.65)), lineWidth: 0.45)
                    } else if cell.level == 0 {
                        context.fill(path, with: .color(emptyCellFill))
                        context.stroke(path, with: .color(emptyCellStroke), lineWidth: 0.45)
                    } else {
                        let baseColor = self.palette.heat(cell.level)
                        context.fill(path, with: .color(baseColor))
                        // Subtle top-edge gem specular on high-output cells for tactile keycap depth
                        if cell.level >= 3, rect.width >= 7 {
                            let glossRect = CGRect(
                                x: rect.minX + 0.6,
                                y: rect.minY + 0.6,
                                width: rect.width - 1.2,
                                height: max(1.2, rect.height * 0.36)
                            )
                            let glossPath = RoundedRectangle(cornerRadius: max(1, self.layout.cornerRadius - 0.5), style: .continuous)
                                .path(in: glossRect)
                            context.fill(
                                glossPath,
                                with: .linearGradient(
                                    Gradient(colors: [
                                        Color.white.opacity(isDark ? 0.22 : 0.28),
                                        Color.clear,
                                    ]),
                                    startPoint: CGPoint(x: glossRect.midX, y: glossRect.minY),
                                    endPoint: CGPoint(x: glossRect.midX, y: glossRect.maxY)
                                )
                            )
                        }
                    }
                    if cell.dateKey == todayKey, !cell.isFuture {
                        todayRect = rect
                    }
                }
            }
            
            if let todayRect {
                let todayPath = RoundedRectangle(cornerRadius: self.layout.cornerRadius, style: .continuous)
                    .path(in: todayRect.insetBy(dx: 0.3, dy: 0.3))
                context.stroke(todayPath, with: .color(self.palette.tokens.heat4.opacity(0.88)), lineWidth: 1.15)
            }
            
            // Unbroken rectangular border on top, strictly centered in the gutter with zero cell overlap
            if hasScope {
                let strokeOpacity: Double = isDark
                    ? (self.isDraggingScope ? 0.88 : 0.64)
                    : (self.isDraggingScope ? 0.78 : 0.56)
                let strokeW = self.layout.scopeStrokeWidth(isDragging: self.isDraggingScope)
                context.stroke(
                    scopePath,
                    with: .color(scopeTint.opacity(strokeOpacity)),
                    style: StrokeStyle(
                        lineWidth: strokeW,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }
        }
        .frame(width: self.layout.canvasWidth, height: self.heatmapHeight)
    }
}


/// Strict 1:1 square-cell layout for the yearly activity heatmap with guaranteed unclipped scope bleed margins.
struct HeatmapGridLayout: Equatable {
    
    static let sidePad: CGFloat = 6.0
    static let topAxis: CGFloat = 18.0
    static let bottomPad: CGFloat = 6.0
    static let monthLabelBaselineY: CGFloat = 6.5
    static let scopeStrokeWidth: CGFloat = 1.0
    
    let gridOriginX: CGFloat
    let gridOriginY: CGFloat
    let cellSide: CGFloat
    let gap: CGFloat
    let cornerRadius: CGFloat
    let canvasWidth: CGFloat
    let canvasHeight: CGFloat
    
    var pitch: CGFloat { self.cellSide + self.gap }
    
    /// Exact half-gutter outset so the 14-day contour runs dead-center between adjacent cells
    /// with zero overlap into neighboring columns or rows.
    var scopeOutset: CGFloat {
        self.gap * 0.5
    }
    
    /// Stroke width tuned to always stay strictly clear of both inner and outer cell edges inside the gutter.
    var scopeStrokeWidth: CGFloat {
        self.scopeStrokeWidth(isDragging: false)
    }
    
    func scopeStrokeWidth(isDragging: Bool) -> CGFloat {
        if isDragging {
            return self.gap <= 2.0 ? 1.25 : 1.35
        }
        return self.gap <= 2.0 ? 0.9 : 1.0
    }
    
    /// Concentric rounded corner radius matching `cellCornerRadius + scopeOutset`, capped cleanly for crisp geometry.
    var scopeCornerRadius: CGFloat {
        min(self.cornerRadius + self.scopeOutset, 5.0)
    }
    
    
    static func intrinsicHeight(forWidth width: CGFloat, weekCount: Int) -> CGFloat {
        let cols = max(1, weekCount)
        let rows = 7
        
        let availW = max(120, width - Self.sidePad * 2)
        let gap: CGFloat = cols > 40 ? 2.5 : 3.0
        let fitW = (availW - CGFloat(cols - 1) * gap) / CGFloat(cols)
        let cellSide = max(9.5, min(15.0, floor(fitW * 2) / 2))
        let gridH = CGFloat(rows) * cellSide + CGFloat(rows - 1) * gap
        return ceil(Self.topAxis + gridH + Self.bottomPad)
    }
    
    
    static func compute(size: CGSize, weekCount: Int) -> HeatmapGridLayout {
        let cols = max(1, weekCount)
        let rows = 7
        
        let availW = max(120, size.width - Self.sidePad * 2)
        let availH = max(48, size.height - Self.topAxis - Self.bottomPad)
        
        let standardGap: CGFloat = cols > 40 ? 2.5 : 3.0
        let fitHStandard = (availH - CGFloat(rows - 1) * standardGap) / CGFloat(rows)
        let gap: CGFloat = fitHStandard < 9.0 ? 2.0 : standardGap
        
        let fitW = (availW - CGFloat(cols - 1) * gap) / CGFloat(cols)
        let fitH = (availH - CGFloat(rows - 1) * gap) / CGFloat(rows)
        
        let maxSide: CGFloat = 15.0
        // Keep >= 9.5pt whenever vertical space permits (preserving crisp cells & horizontal scrolling on wide years),
        // and gracefully scale down to 6.5pt on short viewports so the 7 rows + scope frame NEVER clip vertically.
        let cellSide: CGFloat
        if fitH >= 9.5 {
            let idealSide = min(fitW, fitH)
            cellSide = max(9.5, min(maxSide, floor(idealSide * 2) / 2))
        } else {
            cellSide = max(6.0, min(maxSide, floor(fitH * 2) / 2))
        }
        
        let gridW = CGFloat(cols) * cellSide + CGFloat(cols - 1) * gap
        let gridH = CGFloat(rows) * cellSide + CGFloat(rows - 1) * gap
        
        let contentW = Self.sidePad * 2 + gridW
        let contentH = ceil(Self.topAxis + gridH + Self.bottomPad)
        let canvasWidth = max(size.width, contentW)
        let canvasHeight = contentH
        
        let gridOriginX = contentW < size.width
            ? Self.sidePad + floor((size.width - contentW) * 0.5)
            : Self.sidePad
        let gridOriginY = Self.topAxis
        let cornerRadius = max(1.8, min(3.5, cellSide * 0.25))
        
        return HeatmapGridLayout(
            gridOriginX: gridOriginX,
            gridOriginY: gridOriginY,
            cellSide: cellSide,
            gap: gap,
            cornerRadius: cornerRadius,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight
        )
    }
    
    
    func cellRect(col: Int, row: Int) -> CGRect {
        let x = self.gridOriginX + CGFloat(col) * self.pitch
        let y = self.gridOriginY + CGFloat(row) * self.pitch
        return CGRect(x: x, y: y, width: self.cellSide, height: self.cellSide)
    }
    
    
    /// Exact gutter-centered upright highlight rectangle enclosing columns `minCol...maxCol` across all 7 weekday rows.
    func scopeRect(minCol: Int, maxCol: Int) -> CGRect {
        let first = self.cellRect(col: minCol, row: 0)
        let last = self.cellRect(col: maxCol, row: 6)
        let outset = self.scopeOutset
        return CGRect(
            x: first.minX - outset,
            y: first.minY - outset,
            width: (last.maxX - first.minX) + outset * 2,
            height: (last.maxY - first.minY) + outset * 2
        )
    }
    
    
    struct Hit: Equatable {
        let col: Int
        let row: Int
        let cell: HeatmapDayCell
    }
    
    
    func hitTest(point: CGPoint, weeks: [[HeatmapDayCell]]) -> HeatmapDayCell? {
        self.hitTestCoord(point: point, weeks: weeks)?.cell
    }
    
    
    func hitTestCoord(point: CGPoint, weeks: [[HeatmapDayCell]]) -> Hit? {
        let col = Int(floor((point.x - self.gridOriginX) / self.pitch))
        let row = Int(floor((point.y - self.gridOriginY) / self.pitch))
        guard col >= 0, col < weeks.count, row >= 0, row < weeks[col].count else { return nil }
        let cell = weeks[col][row]
        guard !cell.isOutOfYear, !cell.isFuture else { return nil }
        return Hit(col: col, row: row, cell: cell)
    }
}


/// Pure deterministic engine coupling the yearly heatmap's upright 2-week rectangular window
/// with the draggable bottom trend chart.
nonisolated enum HeatmapTrendWindowEngine {
    
    static let windowWeeks: Int = 2
    
    struct WindowRange: Equatable, Sendable {
        let startWeek: Int
        let endWeek: Int
        let maxEndWeek: Int
        let minEndWeek: Int
        
        var isLatest: Bool { self.endWeek >= self.maxEndWeek }
        var canStepBackward: Bool { self.endWeek > self.minEndWeek }
        var canStepForward: Bool { self.endWeek < self.maxEndWeek }
    }
    
    struct Slice: Sendable {
        let range: WindowRange
        let days: [DashboardSnapshot.ChartDay]
        let totalCurve: MathematicalTrendCurveEngine.Result
        let aiCurve: MathematicalTrendCurveEngine.Result
        let startDate: Date?
        let endDate: Date?
    }
    
    /// Clamps `requestedEndWeek` into the valid 2-week sliding window range for `weekCount` columns.
    static func clampedRange(weekCount: Int, requestedEndWeek: Int?) -> WindowRange {
        let count = max(1, weekCount)
        let maxEnd = count - 1
        let minEnd = min(maxEnd, Self.windowWeeks - 1)
        let rawEnd = requestedEndWeek ?? maxEnd
        let end = min(maxEnd, max(minEnd, rawEnd))
        let start = max(0, end - (Self.windowWeeks - 1))
        return WindowRange(
            startWeek: start,
            endWeek: end,
            maxEndWeek: maxEnd,
            minEndWeek: minEnd
        )
    }
    
    /// Maps a horizontal drag on the trend chart to a clamped `endWeek`.
    /// Dragging right pulls earlier history into view (decreases `endWeek`);
    /// dragging left advances forward toward today (increases `endWeek`).
    static func endWeekForTrendDrag(
        anchorEndWeek: Int,
        translationX: CGFloat,
        plotWidth: CGFloat,
        weekCount: Int
    ) -> Int {
        let stepWidth = max(24.0, min(44.0, plotWidth / 12.0))
        let deltaWeeks = Int(((-translationX) / stepWidth).rounded())
        return Self.clampedRange(weekCount: weekCount, requestedEndWeek: anchorEndWeek + deltaWeeks).endWeek
    }
    
    /// Maps a horizontal drag on the heatmap's upright window frame to a clamped `endWeek`.
    static func endWeekForHeatmapDrag(
        anchorEndWeek: Int,
        translationX: CGFloat,
        pitch: CGFloat,
        weekCount: Int
    ) -> Int {
        let safePitch = max(6.0, pitch)
        let deltaWeeks = Int((translationX / safePitch).rounded())
        return Self.clampedRange(weekCount: weekCount, requestedEndWeek: anchorEndWeek + deltaWeeks).endWeek
    }
    
    /// Maps a click/scrub x-coordinate on the heatmap canvas to a clamped `endWeek` framing that week.
    static func endWeekForHeatmapTap(
        locationX: CGFloat,
        layout: HeatmapGridLayout,
        weekCount: Int
    ) -> Int {
        let rawCol = Int(floor((locationX - layout.gridOriginX) / max(6.0, layout.pitch)))
        let clampedCol = min(max(0, weekCount - 1), max(0, rawCol))
        return Self.clampedRange(weekCount: weekCount, requestedEndWeek: clampedCol).endWeek
    }
    
    /// Extracts the active days inside columns `startWeek...endWeek` and computes total & AI Hermite curves.
    static func slice(
        weeks: [[HeatmapDayCell]],
        requestedEndWeek: Int?
    ) -> Slice {
        let range = Self.clampedRange(weekCount: weeks.count, requestedEndWeek: requestedEndWeek)
        var days: [DashboardSnapshot.ChartDay] = []
        days.reserveCapacity(Self.windowWeeks * 7)
        
        if !weeks.isEmpty, range.startWeek <= range.endWeek {
            for col in range.startWeek...min(range.endWeek, weeks.count - 1) {
                for (rowIdx, cell) in weeks[col].enumerated() where rowIdx < 7 && !cell.isOutOfYear && !cell.isFuture {
                    days.append(
                        DashboardSnapshot.ChartDay(
                            id: cell.id,
                            date: cell.date,
                            typed: cell.typedChars,
                            ai: cell.aiCompletedChars
                        )
                    )
                }
            }
        }
        
        let totalCurve = MathematicalTrendCurveEngine.compute(
            values: days.map { Double($0.typed + $0.ai) },
            samplesPerSegment: 8,
            bandwidth: 1.65
        )
        let aiCurve = MathematicalTrendCurveEngine.compute(
            values: days.map { Double($0.ai) },
            samplesPerSegment: 6,
            bandwidth: 1.5
        )
        return Slice(
            range: range,
            days: days,
            totalCurve: totalCurve,
            aiCurve: aiCurve,
            startDate: days.first?.date,
            endDate: days.last?.date
        )
    }
}


// MARK: - Full-Width AI Usage Card (Clean Sunburst + Single Cost & Input/Output Split)

private struct DashboardAIUsageWideCard: View {
    
    let snapshot: DashboardSnapshot
    var cornerRadius: CGFloat = 14
    var overPhoto: Bool = false
    let palette: DashPalette
    let onTap: () -> Void
    
    @State private var isHovered = false
    
    
    var body: some View {
        let totals = self.snapshot.ai30Totals
        let todayTotals = self.snapshot.aiTodayTotals
        let displayReqs = todayTotals.requests > 0 ? todayTotals.requests : totals.requests
        let reqCaption = todayTotals.requests > 0
            ? AppLanguage.text("今日", en: "Today")
            : AppLanguage.text("30日", en: "30d")
        let costEstimate = AIModelPricingCatalog.estimateTotalCost(models: self.snapshot.aiModels, fallbackTotals: totals)
        
        let inTok = max(0, totals.inputTokens)
        let outTok = max(0, totals.outputTokens)
        let totalInOut = inTok + outTok
        let inPct = totalInOut > 0 ? Int((Double(inTok) / Double(totalInOut) * 100).rounded()) : 0
        let outPct = totalInOut > 0 ? max(0, 100 - inPct) : 0
        let topModels = self.topBreakdownRows
        
        Button(action: self.onTap) {
            GeometryReader { cardGeo in
                let ringSide = min(116, max(82, floor(cardGeo.size.height - 18)))
                let showModelBreakdown = cardGeo.size.height >= 116 && !topModels.isEmpty
                
                HStack(spacing: 16) {
                    ZStack {
                        AIUsageSunburstChartView(snapshot: self.snapshot, palette: self.palette, detailed: false)
                            .frame(width: ringSide, height: ringSide)
                        
                        VStack(spacing: 0.5) {
                            Text("\(displayReqs)")
                                .font(.system(size: ringSide < 82 ? 12.5 : 14.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(self.palette.pine)
                                .contentTransition(.numericText())
                            Text(reqCaption)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(self.palette.mutedInk)
                        }
                        .allowsHitTesting(false)
                    }
                    .frame(width: ringSide + 2, height: ringSide + 2)
                    
                    VStack(alignment: .leading, spacing: showModelBreakdown ? 7 : 9) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(AppLanguage.text("Token 用量", en: "Token Usage"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(self.palette.mutedInk)
                                    if totals.requests > 0 {
                                        Text("\(totals.requests) \(AppLanguage.text("次 / 30日", en: "req / 30d"))")
                                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                                            .foregroundStyle(self.palette.mutedInk.opacity(0.85))
                                    }
                                }
                                
                                HStack(alignment: .firstTextBaseline, spacing: 3.5) {
                                    Text(Self.compactTokens(totals.totalTokens))
                                        .font(.system(size: cardGeo.size.height < 120 ? 18 : 21, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(self.palette.pine)
                                        .contentTransition(.numericText())
                                    Text(AppLanguage.text("Token", en: "tok"))
                                        .font(.system(size: 11, weight: .regular))
                                        .foregroundStyle(self.palette.mutedInk)
                                }
                            }
                            
                            Spacer(minLength: 4)
                            
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(costEstimate.formattedRMB)
                                    .font(.system(size: 13.5, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(self.palette.pine)
                                    .contentTransition(.numericText())
                                Text(AppLanguage.text("近30日预估", en: costEstimate.formattedUSD))
                                    .font(.system(size: 10.5, weight: .regular))
                                    .foregroundStyle(self.palette.mutedInk)
                            }
                        }
                        
                        if showModelBreakdown {
                            VStack(spacing: 4) {
                                ForEach(Array(topModels.prefix(cardGeo.size.height >= 165 ? 3 : 2).enumerated()), id: \.offset) { idx, row in
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(self.modelSwatchColor(index: idx))
                                            .frame(width: 5.5, height: 5.5)
                                        Text(row.name)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(self.palette.pine.opacity(0.88))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 6)
                                        Text("\(Int((row.share * 100).rounded()))%")
                                            .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(self.palette.secondaryInk)
                                    }
                                }
                            }
                        }
                        
                        HStack {
                            HStack(spacing: 4) {
                                Circle().fill(self.palette.accentFill).frame(width: 5, height: 5)
                                Text(totalInOut > 0 ? "输入 \(Self.compactTokens(inTok)) · \(inPct)%" : "输入 \(Self.compactTokens(inTok))")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(self.palette.secondaryInk)
                            }
                            Spacer()
                            HStack(spacing: 4) {
                                Circle().fill(self.palette.tokens.heat3).frame(width: 5, height: 5)
                                Text(totalInOut > 0 ? "生成 \(Self.compactTokens(outTok)) · \(outPct)%" : "生成 \(Self.compactTokens(outTok))")
                                    .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                                    .foregroundStyle(self.palette.mutedInk)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(width: cardGeo.size.width, height: cardGeo.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .dashboardCardSurface(palette: self.palette, cornerRadius: self.cornerRadius, isHighlighted: self.isHovered, overPhoto: self.overPhoto)
            .contentShape(RoundedRectangle(cornerRadius: self.cornerRadius, style: .continuous))
        }
        .buttonStyle(DashboardCardButtonStyle(pressedScale: 0.995))
        .pointerStyle(.link)
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
    
    
    private var topBreakdownRows: [(name: String, share: Double)] {
        if !self.snapshot.aiModels.isEmpty {
            let sum = max(1.0, self.snapshot.aiModels.reduce(0.0) { $0 + Double(max(1, $1.totalTokens)) })
            return self.snapshot.aiModels.prefix(3).map { m in
                (Self.shortModelLabel(m.model), Double(max(1, m.totalTokens)) / sum)
            }
        }
        if !self.snapshot.aiFeatures.isEmpty {
            let sum = max(1.0, self.snapshot.aiFeatures.reduce(0.0) { $0 + Double(max(1, $1.totalTokens > 0 ? $1.totalTokens : $1.requests)) })
            return self.snapshot.aiFeatures.prefix(3).map { f in
                let val = Double(max(1, f.totalTokens > 0 ? f.totalTokens : f.requests))
                return (AnalyticsManager.featureDisplayName(for: f.feature), val / sum)
            }
        }
        return []
    }
    
    
    private func modelSwatchColor(index: Int) -> Color {
        switch index {
            case 0: self.palette.accentFill
            case 1: self.palette.tokens.heat3
            default: self.palette.mint
        }
    }
    
    
    private static func shortModelLabel(_ raw: String) -> String {
        AnalyticsManager.chineseModelDisplayName(raw)
    }
    
    
    private static func compactTokens(_ value: Int) -> String {
        AnalyticsManager.chineseCompactTokenCount(value)
    }
}


// MARK: - Compact & Expanded Quad Cards

private struct DashboardCompactQuadCard: View {
    
    let metric: DashboardQuadMetric
    let snapshot: DashboardSnapshot
    var cornerRadius: CGFloat = 14
    var overPhoto: Bool = false
    let palette: DashPalette
    let onTap: () -> Void
    
    @State private var isHovered = false
    
    
    var body: some View {
        Button {
            self.onTap()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(self.metric.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(self.palette.mutedInk)
                        .lineLimit(1)
                    
                    Spacer(minLength: 4)
                    
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(self.heroValueText)
                            .font(.system(size: 16.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(self.palette.pine)
                            .contentTransition(.numericText())
                            .lineLimit(1)
                        
                        if !self.heroUnitText.isEmpty {
                            Text(self.heroUnitText)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(self.palette.mutedInk)
                                .lineLimit(1)
                        }
                    }
                }
                
                self.miniVisualization
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dashboardCardSurface(palette: self.palette, cornerRadius: self.cornerRadius, isHighlighted: self.isHovered, overPhoto: self.overPhoto)
            .contentShape(RoundedRectangle(cornerRadius: self.cornerRadius, style: .continuous))
        }
        .buttonStyle(DashboardCardButtonStyle(pressedScale: 0.995))
        .pointerStyle(.link)
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
    
    
    private var heroValueText: String {
        switch self.metric {
            case .typed:
                let total = self.snapshot.today.typedChars + self.snapshot.today.aiCompletedChars
                return total.formatted()
            case .aiUsage:
                let val = self.snapshot.aiTodayTotals.totalTokens > 0
                    ? self.snapshot.aiTodayTotals.totalTokens
                    : self.snapshot.ai30Totals.totalTokens
                return self.formatTokens(val)
            case .busyness:
                return "\(self.snapshot.busyness.score)"
            case .mood:
                return "\(self.snapshot.mood.score)"
        }
    }
    
    
    private var heroUnitText: String {
        switch self.metric {
            case .typed: "字"
            case .aiUsage: AppLanguage.text("Token", en: "tok")
            case .busyness: "%"
            case .mood: ""
        }
    }
    
    
    private func formatTokens(_ value: Int) -> String {
        AnalyticsManager.chineseCompactTokenCount(value)
    }
    
    
    @ViewBuilder
    private var miniVisualization: some View {
        switch self.metric {
            case .typed:
                TrendAreaChartView(days: self.snapshot.days14, curve: self.snapshot.trendCurve14, palette: self.palette, detailed: false)
            case .aiUsage:
                AIUsageSunburstChartView(snapshot: self.snapshot, palette: self.palette, detailed: false)
            case .busyness:
                NightingaleRoseChartView(
                    metrics: self.snapshot.busyness,
                    palette: self.palette,
                    detailed: false
                )
            case .mood:
                EmotionSankeyChartView(
                    snapshot: self.snapshot,
                    palette: self.palette,
                    detailed: false
                )
        }
    }
}


private struct DashboardExpandedQuadCard: View {
    
    let metric: DashboardQuadMetric
    let snapshot: DashboardSnapshot
    var cornerRadius: CGFloat = 14
    var overPhoto: Bool = false
    let palette: DashPalette
    let onClose: () -> Void
    
    @State private var hoverDetail: String?
    @State private var isCloseHovered = false
    
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text(self.metric.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(self.palette.pine)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                
                Spacer(minLength: 8)
                
                // Fixed-height readout slot in header: never shifts or resizes chart layout on hover
                Text(self.hoverDetail ?? " ")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(self.palette.inset)
                    )
                    .opacity(self.hoverDetail == nil ? 0 : 1)
                    .scaleEffect(self.hoverDetail == nil && !DashMotion.isReducedMotion ? 0.96 : 1.0)
                    .animation(DashMotion.resolve(DashMotion.quick), value: self.hoverDetail)
                    .allowsHitTesting(false)
                
                Button(action: self.onClose) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(self.isCloseHovered ? self.palette.pine : self.palette.pine.opacity(0.68))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(self.isCloseHovered ? self.palette.insetHover : self.palette.inset))
                        .contentShape(Circle())
                }
                .buttonStyle(DashboardCardButtonStyle(pressedScale: 0.99))
                .pointerStyle(.link)
                .onHover { hovering in
                    guard hovering != self.isCloseHovered else { return }
                    self.isCloseHovered = hovering
                }
            }
            .frame(height: 26)
            
            self.detailedVisualization
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCardSurface(palette: self.palette, cornerRadius: self.cornerRadius, isHighlighted: false, overPhoto: self.overPhoto)
        .onChange(of: self.metric) { _, _ in
            self.hoverDetail = nil
        }
    }
    
    
    @ViewBuilder
    private var detailedVisualization: some View {
        switch self.metric {
            case .typed:
                TrendAreaChartView(
                    days: self.snapshot.days14,
                    curve: self.snapshot.trendCurve14,
                    palette: self.palette,
                    detailed: true,
                    onHoverDetail: { self.hoverDetail = $0 }
                )
            case .aiUsage:
                AIUsageSunburstChartView(
                    snapshot: self.snapshot,
                    palette: self.palette,
                    detailed: true,
                    onHoverDetail: { self.hoverDetail = $0 }
                )
            case .busyness:
                NightingaleRoseChartView(
                    metrics: self.snapshot.busyness,
                    palette: self.palette,
                    detailed: true,
                    onHoverDetail: { self.hoverDetail = $0 }
                )
            case .mood:
                EmotionSankeyChartView(
                    snapshot: self.snapshot,
                    palette: self.palette,
                    detailed: true,
                    onHoverDetail: { self.hoverDetail = $0 }
                )
        }
    }
}


// MARK: - Chart 1: Trend Area-Line Chart

private struct TrendAreaChartView: View {
    
    let days: [DashboardSnapshot.ChartDay]
    let curve: MathematicalTrendCurveEngine.Result
    let palette: DashPalette
    let detailed: Bool
    var onHoverDetail: ((String?) -> Void)? = nil
    
    @State private var hoveredIndex: Int?
    @State private var reveal: CGFloat = DashMotion.isReducedMotion ? 1.0 : 0.0
    
    
    var body: some View {
        let curve = self.curve
        
        GeometryReader { geo in
            Canvas { context, size in
                guard size.width.isFinite, size.height.isFinite,
                      size.width > 12, size.height > 12, !curve.samples.isEmpty else { return }
                if self.reveal < 0.999 {
                    context.clip(to: Path(CGRect(x: 0, y: 0, width: max(1, size.width * self.reveal), height: size.height)))
                }
                let padTop: CGFloat = self.detailed ? 12 : 4
                let padBottom: CGFloat = self.detailed ? 20 : 4
                let padX: CGFloat = self.detailed ? 8 : 4
                let plotW = max(8, size.width - padX * 2)
                let plotH = max(8, size.height - padTop - padBottom)
                let maxY = max(1.0, curve.maxScale)
                
                func pointAt(t: Double, value: Double) -> CGPoint {
                    let x = padX + CGFloat(t) * plotW
                    let y = padTop + plotH * CGFloat(1.0 - min(1.0, max(0.0, value / maxY)))
                    return CGPoint(x: x, y: y)
                }
                
                if self.detailed {
                    for frac in [0.0, 0.5, 1.0] {
                        let y = padTop + plotH * CGFloat(frac)
                        var grid = Path()
                        grid.move(to: CGPoint(x: padX, y: y))
                        grid.addLine(to: CGPoint(x: size.width - padX, y: y))
                        context.stroke(grid, with: .color(self.palette.hairline), lineWidth: 0.7)
                    }
                }
                
                var area = Path()
                var line = Path()
                let baseY = padTop + plotH
                for (idx, s) in curve.samples.enumerated() {
                    let pt = pointAt(t: s.t, value: s.value)
                    if idx == 0 {
                        area.move(to: CGPoint(x: pt.x, y: baseY))
                        area.addLine(to: pt)
                        line.move(to: pt)
                    } else {
                        area.addLine(to: pt)
                        line.addLine(to: pt)
                    }
                }
                if let last = curve.samples.last {
                    area.addLine(to: CGPoint(x: pointAt(t: last.t, value: last.value).x, y: baseY))
                    area.closeSubpath()
                }
                
                context.fill(
                    area,
                    with: .linearGradient(
                        Gradient(colors: [self.palette.accentFill.opacity(0.28), self.palette.accentFill.opacity(0.02)]),
                        startPoint: CGPoint(x: size.width * 0.5, y: padTop),
                        endPoint: CGPoint(x: size.width * 0.5, y: baseY)
                    )
                )
                context.stroke(line, with: .color(self.palette.emerald), style: StrokeStyle(lineWidth: self.detailed ? 2.2 : 1.7, lineCap: .round, lineJoin: .round))
                
                if self.detailed {
                    let denom = Double(max(1, self.days.count - 1))
                    for (idx, d) in self.days.enumerated() {
                        let pt = pointAt(t: self.days.count > 1 ? Double(idx) / denom : 0.5, value: Double(d.typed + d.ai))
                        let isHover = (self.hoveredIndex == idx)
                        let r: CGFloat = isHover ? 4.5 : 2.6
                        context.fill(
                            Circle().path(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
                            with: .color(isHover ? self.palette.pine : self.palette.emerald)
                        )
                        if idx == 0 || idx == self.days.count / 2 || idx == self.days.count - 1 {
                            context.draw(
                                Text(Self.dayFmt.string(from: d.date))
                                    .font(.system(size: 9.5, design: .rounded).monospacedDigit())
                                    .foregroundStyle(self.palette.pine.opacity(0.45)),
                                at: CGPoint(x: pt.x, y: size.height - 8),
                                anchor: .center
                            )
                        }
                    }
                }
            }
            .onAppear {
                guard self.reveal < 1.0 else { return }
                withAnimation(DashMotion.resolve(DashMotion.chartReveal)) {
                    self.reveal = 1.0
                }
            }
            .onContinuousHover { phase in
                guard self.detailed, !self.days.isEmpty else { return }
                switch phase {
                    case .active(let loc):
                        let padX: CGFloat = 8
                        let usable = max(1, geo.size.width - padX * 2)
                        let frac = max(0, min(1, (loc.x - padX) / usable))
                        let nextIdx = min(self.days.count - 1, Int((frac * CGFloat(self.days.count - 1)).rounded()))
                        if nextIdx != self.hoveredIndex {
                            self.hoveredIndex = nextIdx
                            let d = self.days[nextIdx]
                            self.onHoverDetail?("\(Self.dayFmt.string(from: d.date)) · \((d.typed + d.ai).formatted()) 字")
                        }
                    case .ended:
                        if self.hoveredIndex != nil {
                            self.hoveredIndex = nil
                            self.onHoverDetail?(nil)
                        }
                }
            }
        }
    }
    
    
    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()
}


// MARK: - Chart 2: High-Performance Drill-Down Sunburst Chart (Value-Type Render Arcs + GPU Backing + Zero-Churn Hover)

private struct SunburstRenderArc: Equatable, Identifiable {
    let key: String
    let nodeID: String
    let parentID: String?
    let ring: EvalSunburstLayoutEngine.Ring
    let isMark: Bool
    let a0: Double
    let a1: Double
    let r0Ratio: CGFloat
    let r1Ratio: CGFloat
    let toneKey: ToneKey
    
    enum ToneKey: Equatable {
        case openActive
        case sibling
        case otherInner
        case outerIndexed(index: Int, count: Int)
        case otherOuter
        case outputMark
    }
    
    var id: String { self.key }
}


private struct SunburstDialCanvas: View, Equatable {
    
    let renderArcs: [SunburstRenderArc]
    let hoveredNodeID: String?
    let detailed: Bool
    let isDark: Bool
    let palette: DashPalette
    
    static func == (lhs: SunburstDialCanvas, rhs: SunburstDialCanvas) -> Bool {
        lhs.renderArcs == rhs.renderArcs
            && lhs.hoveredNodeID == rhs.hoveredNodeID
            && lhs.detailed == rhs.detailed
            && lhs.isDark == rhs.isDark
            && lhs.palette == rhs.palette
    }
    
    var body: some View {
        let hoveredParentID = self.hoveredNodeID.flatMap { hid in
            self.renderArcs.first(where: { $0.nodeID == hid && !$0.isMark })?.parentID
        }
        
        Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasSize in
            guard canvasSize.width.isFinite, canvasSize.height.isFinite,
                  canvasSize.width > 8, canvasSize.height > 8 else { return }
            let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
            let radius = max(16, min(canvasSize.width, canvasSize.height) * 0.5 - (self.detailed ? 3 : 2))
            let hasHover = (self.hoveredNodeID != nil)
            
            for arc in self.renderArcs {
                guard arc.a1 - arc.a0 > 1e-4 else { continue }
                let sDeg = arc.a0 * 180.0 / .pi - 90.0
                let eDeg = arc.a1 * 180.0 / .pi - 90.0
                let r0 = radius * arc.r0Ratio
                let r1 = radius * arc.r1Ratio
                guard r1 - r0 > 0.2 else { continue }
                
                var path = Path()
                if arc.a1 - arc.a0 >= Double.pi * 1.9999 {
                    path.addArc(center: center, radius: r1, startAngle: .degrees(0), endAngle: .degrees(359.99), clockwise: false)
                    path.addArc(center: center, radius: r0, startAngle: .degrees(359.99), endAngle: .degrees(0), clockwise: true)
                    path.closeSubpath()
                } else {
                    path.addArc(center: center, radius: r1, startAngle: .degrees(sDeg), endAngle: .degrees(eDeg), clockwise: false)
                    path.addArc(center: center, radius: r0, startAngle: .degrees(eDeg), endAngle: .degrees(sDeg), clockwise: true)
                    path.closeSubpath()
                }
                
                let isDirectlyHovered = (self.hoveredNodeID == arc.nodeID)
                let isRelated = isDirectlyHovered
                    || (self.hoveredNodeID != nil && (arc.parentID == self.hoveredNodeID || arc.nodeID == hoveredParentID))
                let baseColor = AIUsageSunburstChartView.color(
                    for: arc.toneKey,
                    isDark: self.isDark,
                    palette: self.palette
                )
                let baseAlpha: Double = arc.isMark ? 0.88 : 1.0
                let opacityMod: Double = (!hasHover || isRelated) ? baseAlpha : (baseAlpha * 0.42)
                context.fill(path, with: .color(baseColor.opacity(opacityMod)))
                context.stroke(
                    path,
                    with: .color(self.palette.card),
                    style: StrokeStyle(
                        lineWidth: arc.isMark ? 0.75 : (self.detailed ? 1.5 : 1.2),
                        lineJoin: .round
                    )
                )
            }
        }
    }
}


private struct SunburstLedgerRowView: View, Equatable {
    
    let nodeID: String
    let name: String
    let compactValue: String
    let percentText: String
    let toneKey: SunburstRenderArc.ToneKey
    let isOpenHeader: Bool
    let isSubRow: Bool
    let isHovered: Bool
    let isDark: Bool
    let palette: DashPalette
    let onTap: () -> Void
    let onHoverChanged: (Bool) -> Void
    
    static func == (lhs: SunburstLedgerRowView, rhs: SunburstLedgerRowView) -> Bool {
        lhs.nodeID == rhs.nodeID
            && lhs.name == rhs.name
            && lhs.compactValue == rhs.compactValue
            && lhs.percentText == rhs.percentText
            && lhs.toneKey == rhs.toneKey
            && lhs.isOpenHeader == rhs.isOpenHeader
            && lhs.isSubRow == rhs.isSubRow
            && lhs.isHovered == rhs.isHovered
            && lhs.isDark == rhs.isDark
            && lhs.palette == rhs.palette
    }
    
    var body: some View {
        Button(action: self.onTap) {
            HStack(spacing: 8) {
                Circle()
                    .fill(AIUsageSunburstChartView.color(
                        for: self.toneKey,
                        isDark: self.isDark,
                        palette: self.palette
                    ))
                    .frame(width: 8, height: 8)
                
                Text(self.name)
                    .font(.system(size: 12.5, weight: (self.isOpenHeader || self.isHovered) ? .semibold : .regular))
                    .foregroundStyle(self.isSubRow ? self.palette.secondaryInk : self.palette.pine)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
                Text(self.compactValue)
                    .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.palette.pine)
                    .frame(minWidth: 50, alignment: .trailing)
                
                Text(self.percentText)
                    .font(.system(size: 11.5, weight: .regular, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.palette.secondaryInk)
                    .frame(width: 42, alignment: .trailing)
            }
            .padding(.leading, self.isSubRow ? 22 : 9)
            .padding(.trailing, 9)
            .frame(minHeight: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(self.isHovered ? self.palette.insetHover : Color.clear)
            )
            .animation(DashMotion.resolve(DashMotion.quick), value: self.isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover(perform: self.onHoverChanged)
    }
}


private struct AIUsageSunburstChartView: View {
    
    let snapshot: DashboardSnapshot
    let palette: DashPalette
    let detailed: Bool
    var onHoverDetail: ((String?) -> Void)? = nil
    
    @State private var focusID: String = "root"
    @State private var openID: String?
    @State private var hoveredNodeID: String?
    @State private var isCenterHovered = false
    @State private var dialReveal: CGFloat = DashMotion.isReducedMotion ? 1.0 : 0.0
    @State private var drillPulseScale: CGFloat = 1.0
    
    @State private var cachedFocus: EvalSunburstLayoutEngine.Node?
    @State private var cachedOpen: EvalSunburstLayoutEngine.Node?
    @State private var cachedArcs: [EvalSunburstLayoutEngine.ArcItem] = []
    @State private var cachedRenderArcs: [SunburstRenderArc] = []
    @State private var cachedRows: [EvalSunburstLayoutEngine.LedgerRow] = []
    
    
    fileprivate static func mapTone(_ tone: EvalSunburstLayoutEngine.ArcItem.ToneKind) -> SunburstRenderArc.ToneKey {
        switch tone {
            case .openActive: .openActive
            case .sibling: .sibling
            case .otherInner: .otherInner
            case .outerIndexed(let index, let count): .outerIndexed(index: index, count: count)
            case .otherOuter: .otherOuter
            case .outputMark: .outputMark
        }
    }
    
    
    /// Faithful color language from `eval_data_server/dashboard/static/js/sunburst.js`:
    /// active inner arc in `--accent`, siblings in muted slate `--t2`, outer rail in stepped `color-mix(accent, card)`,
    /// and outer hairline mark in `--sev-1` contrast tone.
    fileprivate static func color(
        for tone: SunburstRenderArc.ToneKey,
        isDark: Bool,
        palette: DashPalette
    ) -> Color {
        switch tone {
            case .openActive:
                return palette.accentFill
            case .sibling:
                return isDark
                    ? Color.white.opacity(0.24)
                    : Color(red: 0.72, green: 0.76, blue: 0.82)
            case .otherInner:
                return isDark
                    ? Color.white.opacity(0.14)
                    : Color(red: 0.83, green: 0.86, blue: 0.90)
            case .outerIndexed(let index, let count):
                let pct = count > 1
                    ? max(0.36, 0.92 - (Double(index) * 0.56) / Double(count - 1))
                    : 0.92
                return palette.accentFill.opacity(pct)
            case .otherOuter:
                return isDark
                    ? Color.white.opacity(0.12)
                    : Color(red: 0.86, green: 0.88, blue: 0.92)
            case .outputMark:
                return isDark
                    ? Color(red: 0.94, green: 0.52, blue: 0.42)
                    : Color(red: 0.86, green: 0.36, blue: 0.28)
        }
    }
    
    
    private func buildState(focusID: String, openID: String?) -> (
        focus: EvalSunburstLayoutEngine.Node,
        open: EvalSunburstLayoutEngine.Node?,
        arcs: [EvalSunburstLayoutEngine.ArcItem],
        renderArcs: [SunburstRenderArc],
        rows: [EvalSunburstLayoutEngine.LedgerRow]
    ) {
        let root = self.snapshot.sunburstRoot
        let map = self.snapshot.sunburstIndex
        var focus = map[focusID] ?? root
        var resolvedOpen = openID.flatMap { map[$0] }
        if focus.children.isEmpty, let parent = focus.parent {
            resolvedOpen = focus
            focus = parent
        }
        if resolvedOpen == nil || resolvedOpen?.parent?.id != focus.id {
            resolvedOpen = EvalSunburstLayoutEngine.biggestNonOtherChild(of: focus)
        }
        let laid = EvalSunburstLayoutEngine.layout(focus: focus, open: resolvedOpen)
        let renderArcs = laid.arcs.map { arc in
            SunburstRenderArc(
                key: arc.key,
                nodeID: arc.node.id,
                parentID: arc.node.parent?.id,
                ring: arc.ring,
                isMark: arc.isMark,
                a0: arc.a0,
                a1: arc.a1,
                r0Ratio: arc.r0Ratio,
                r1Ratio: arc.r1Ratio,
                toneKey: Self.mapTone(arc.tone)
            )
        }
        return (focus, resolvedOpen, laid.arcs, renderArcs, laid.rows)
    }
    
    
    private func syncLayout() {
        let state = self.buildState(focusID: self.focusID, openID: self.openID)
        self.cachedFocus = state.focus
        self.cachedOpen = state.open
        self.cachedArcs = state.arcs
        self.cachedRenderArcs = state.renderArcs
        self.cachedRows = state.rows
    }
    
    
    private func updateHover(_ nextID: String?) {
        guard nextID != self.hoveredNodeID else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            self.hoveredNodeID = nextID
        }
        guard let onHoverDetail = self.onHoverDetail else { return }
        if let nextID, let node = self.snapshot.sunburstIndex[nextID] {
            let parentVal = max(1.0, node.parent?.value ?? self.snapshot.sunburstRoot.value)
            let pct = Self.percentString(node.value / parentVal)
            onHoverDetail("\(node.name) · \(Self.compactTokens(Int(node.value.rounded()))) \(AppLanguage.text("Token", en: "tok")) (\(pct))")
        } else {
            onHoverDetail(nil)
        }
    }
    
    
    var body: some View {
        let fallback = self.cachedFocus == nil ? self.buildState(focusID: self.focusID, openID: self.openID) : nil
        let focus = self.cachedFocus ?? fallback?.focus ?? self.snapshot.sunburstRoot
        let openNode = self.cachedFocus != nil ? self.cachedOpen : fallback?.open
        let renderArcs = self.cachedFocus != nil ? self.cachedRenderArcs : (fallback?.renderArcs ?? [])
        let arcs = self.cachedFocus != nil ? self.cachedArcs : (fallback?.arcs ?? [])
        let rows = self.cachedFocus != nil ? self.cachedRows : (fallback?.rows ?? [])
        
        Group {
            if !self.detailed {
                SunburstDialCanvas(
                    renderArcs: renderArcs,
                    hoveredNodeID: nil,
                    detailed: false,
                    isDark: self.palette.tokens.isDark,
                    palette: self.palette
                )
                .equatable()
                .scaleEffect(0.95 + 0.05 * self.dialReveal)
                .opacity(self.dialReveal)
                .allowsHitTesting(false)
            } else {
                GeometryReader { geo in
                    let dialSide = min(max(148, geo.size.height - 8), max(148, geo.size.width * 0.44))
                    HStack(alignment: .center, spacing: 18) {
                        self.sunburstDial(focus: focus, openNode: openNode, arcs: arcs, renderArcs: renderArcs)
                            .frame(width: dialSide, height: dialSide)
                            .scaleEffect((0.95 + 0.05 * self.dialReveal) * self.drillPulseScale)
                            .opacity(self.dialReveal)
                        
                        self.ledgerView(rows: rows, openNode: openNode)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            if self.cachedFocus == nil {
                self.syncLayout()
            }
            if self.dialReveal < 1.0 {
                withAnimation(DashMotion.resolve(DashMotion.chartReveal)) {
                    self.dialReveal = 1.0
                }
            }
        }
        .onChange(of: self.snapshot.snapshotVersion) { _, _ in
            self.syncLayout()
        }
    }
    
    
    private func sunburstDial(
        focus: EvalSunburstLayoutEngine.Node,
        openNode: EvalSunburstLayoutEngine.Node?,
        arcs: [EvalSunburstLayoutEngine.ArcItem],
        renderArcs: [SunburstRenderArc]
    ) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radius = max(16, min(size.width, size.height) * 0.5 - 3)
            let holeRadius = radius * (60.0 / 110.0)
            let up = focus.parent
            
            ZStack {
                SunburstDialCanvas(
                    renderArcs: renderArcs,
                    hoveredNodeID: self.hoveredNodeID,
                    detailed: true,
                    isDark: self.palette.tokens.isDark,
                    palette: self.palette
                )
                .equatable()
                .allowsHitTesting(false)
                
                VStack(spacing: 2) {
                    if let up {
                        Text("‹ \(up.name)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(self.palette.emerald)
                            .lineLimit(1)
                    }
                    Text(Self.compactTokens(Int(focus.value.rounded())))
                        .font(.system(size: 18, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(self.palette.pine)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                    if up != nil {
                        Text(focus.name)
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(self.palette.pine.opacity(0.60))
                            .lineLimit(1)
                    }
                }
                .padding(6)
                .frame(width: holeRadius * 2, height: holeRadius * 2)
                .background(
                    Circle()
                        .fill(self.isCenterHovered && up != nil ? self.palette.insetHover : self.palette.card)
                )
                .allowsHitTesting(false)
            }
            .contentShape(Circle())
            .pointerStyle(.link)
            .onContinuousHover { phase in
                switch phase {
                    case .active(let pt):
                        let dist = hypot(pt.x - center.x, pt.y - center.y)
                        if dist <= holeRadius {
                            let centerHit = (up != nil)
                            if centerHit != self.isCenterHovered {
                                self.isCenterHovered = centerHit
                            }
                            self.updateHover(nil)
                        } else {
                            if self.isCenterHovered { self.isCenterHovered = false }
                            let hitID = Self.gaplessHitTest(pt, center: center, radius: radius, arcs: arcs)?.node.id
                            self.updateHover(hitID)
                        }
                    case .ended:
                        if self.isCenterHovered { self.isCenterHovered = false }
                        self.updateHover(nil)
                }
            }
            .onTapGesture { pt in
                let dist = hypot(pt.x - center.x, pt.y - center.y)
                if dist <= holeRadius {
                    guard let up else { return }
                    self.openID = focus.id
                    self.focusID = up.id
                    self.isCenterHovered = false
                    self.updateHover(nil)
                    self.triggerDrillTransition()
                    return
                }
                if let hit = Self.gaplessHitTest(pt, center: center, radius: radius, arcs: arcs) {
                    self.handleSelect(node: hit.node, ring: hit.ring, currentOpen: openNode)
                }
            }
        }
    }
    
    
    private func triggerDrillTransition() {
        if !DashMotion.isReducedMotion {
            self.drillPulseScale = 0.97
        }
        withAnimation(DashMotion.resolve(DashMotion.springCard)) {
            self.syncLayout()
            self.drillPulseScale = 1.0
        }
    }
    
    
    private func ledgerView(
        rows: [EvalSunburstLayoutEngine.LedgerRow],
        openNode: EvalSunburstLayoutEngine.Node?
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in
                    SunburstLedgerRowView(
                        nodeID: row.node.id,
                        name: row.node.name,
                        compactValue: Self.compactTokens(Int(row.node.value.rounded())),
                        percentText: Self.percentString(row.fraction),
                        toneKey: Self.mapTone(row.tone),
                        isOpenHeader: row.isOpenHeader,
                        isSubRow: row.isSubRow,
                        isHovered: self.hoveredNodeID == row.node.id,
                        isDark: self.palette.tokens.isDark,
                        palette: self.palette,
                        onTap: {
                            self.handleSelect(node: row.node, ring: row.ring, currentOpen: openNode)
                        },
                        onHoverChanged: { inside in
                            let nextHover: String? = inside ? row.node.id : (self.hoveredNodeID == row.node.id ? nil : self.hoveredNodeID)
                            self.updateHover(nextHover)
                        }
                    )
                    .equatable()
                }
            }
            .padding(.vertical, 4)
        }
    }
    
    
    private func handleSelect(
        node: EvalSunburstLayoutEngine.Node,
        ring: EvalSunburstLayoutEngine.Ring,
        currentOpen: EvalSunburstLayoutEngine.Node?
    ) {
        if ring == .inner {
            if node.id == currentOpen?.id, !node.children.isEmpty {
                self.focusID = node.id
                self.openID = EvalSunburstLayoutEngine.biggestNonOtherChild(of: node)?.id
            } else {
                self.openID = node.id
            }
        } else if let currentOpen {
            self.focusID = currentOpen.id
            self.openID = node.id
        }
        self.updateHover(nil)
        self.triggerDrillTransition()
    }
    
    
    /// Gapless polar hit-testing delegated to `EvalSunburstLayoutEngine`.
    static func gaplessHitTest(
        _ point: CGPoint,
        center: CGPoint,
        radius: CGFloat,
        arcs: [EvalSunburstLayoutEngine.ArcItem]
    ) -> EvalSunburstLayoutEngine.ArcItem? {
        EvalSunburstLayoutEngine.gaplessHitTest(point, center: center, radius: radius, arcs: arcs)
    }
    
    
    private static func percentString(_ frac: Double) -> String {
        let pct = frac * 100.0
        if pct > 0 && pct < 1.0 { return "<1%" }
        return "\(Int(pct.rounded()))%"
    }
    
    
    private static func compactTokens(_ value: Int) -> String {
        AnalyticsManager.chineseCompactTokenCount(value)
    }
}


// MARK: - Chart 3: Nightingale Rose Chart (Both Compact & Expanded Busyness)

private struct NightingaleRoseCanvas: View, Animatable {
    
    let metrics: BusynessMetrics
    let palette: DashPalette
    let detailed: Bool
    let hoveredSliceIndex: Int?
    var reveal: CGFloat
    
    var animatableData: CGFloat {
        get { self.reveal }
        set { self.reveal = newValue }
    }
    
    
    var body: some View {
        let progress: CGFloat = max(0.0, min(1.0, self.reveal))
        Canvas { context, size in
            self.drawRose(in: &context, size: size, progress: progress)
        }
    }
    
    
    private func drawRose(in context: inout GraphicsContext, size: CGSize, progress: CGFloat) {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 8, size.height > 8 else { return }
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let labelMargin: CGFloat = self.detailed ? 24 : 13
        let outerLimit: CGFloat = max(16, min(size.width, size.height) * 0.5 - labelMargin)
        let innerMin: CGFloat = self.detailed ? 22 : 13
        let innerScale: CGFloat = self.detailed ? 0.27 : 0.30
        let innerR: CGFloat = max(innerMin, outerLimit * innerScale)
        let maxPetalSpan: CGFloat = max(8, outerLimit - innerR)
        
        self.drawRoseGrid(in: &context, center: center, innerR: innerR, outerLimit: outerLimit, maxPetalSpan: maxPetalSpan)
        self.drawRosePetals(in: &context, center: center, innerR: innerR, outerLimit: outerLimit, maxPetalSpan: maxPetalSpan, progress: progress)
        self.drawRoseDialAndCore(in: &context, center: center, innerR: innerR, outerLimit: outerLimit)
    }
    
    
    private func drawRoseGrid(
        in context: inout GraphicsContext,
        center: CGPoint,
        innerR: CGFloat,
        outerLimit: CGFloat,
        maxPetalSpan: CGFloat
    ) {
        let fracs: [CGFloat] = self.detailed ? [0.33, 0.66, 1.0] : [0.5, 1.0]
        let ringWidth: CGFloat = self.detailed ? 0.7 : 0.6
        for frac in fracs {
            let r: CGFloat = innerR + maxPetalSpan * frac
            let ringRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            let ringAlpha: Double = frac == 1.0 ? 1.15 : 0.85
            let dash: [CGFloat] = frac < 1.0 ? [2, 2.5] : []
            context.stroke(
                Circle().path(in: ringRect),
                with: .color(self.palette.hairline.opacity(ringAlpha)),
                style: StrokeStyle(lineWidth: ringWidth, dash: dash)
            )
        }
        for deg in stride(from: -90.0, to: 270.0, by: 90.0) {
            let rad: Double = deg * .pi / 180.0
            let cosR = CGFloat(cos(rad))
            let sinR = CGFloat(sin(rad))
            var spoke = Path()
            spoke.move(to: CGPoint(x: center.x + cosR * innerR, y: center.y + sinR * innerR))
            spoke.addLine(to: CGPoint(x: center.x + cosR * outerLimit, y: center.y + sinR * outerLimit))
            context.stroke(spoke, with: .color(self.palette.hairline.opacity(0.65)), lineWidth: 0.55)
        }
    }
    
    
    private func drawRosePetals(
        in context: inout GraphicsContext,
        center: CGPoint,
        innerR: CGFloat,
        outerLimit: CGFloat,
        maxPetalSpan: CGFloat,
        progress: CGFloat
    ) {
        let slices = self.metrics.slices
        let totalSlices = max(1, slices.count)
        let stepAngle: Double = 360.0 / Double(totalSlices)
        let hasHover = (self.hoveredSliceIndex != nil)
        let peakIndex = slices.max(by: { $0.intensity < $1.intensity })?.index
        let padDeg: Double = self.detailed ? 1.4 : 1.5
        
        for slice in slices {
            let startDeg: Double = -90.0 + Double(slice.index) * stepAngle + padDeg
            let endDeg: Double = -90.0 + Double(slice.index + 1) * stepAngle - padDeg
            let stagger: CGFloat = CGFloat(slice.index) / CGFloat(totalSlices) * 0.28
            let localReveal: CGFloat = max(0.0, min(1.0, (progress - stagger) / max(0.01, 1.0 - stagger)))
            let easedReveal: Double = 1.0 - pow(1.0 - Double(localReveal), 3.0)
            let radiusFactor: Double = max(0.18, sqrt(max(0.02, slice.intensity))) * easedReveal
            let isHovered = (self.hoveredSliceIndex == slice.index)
            let hoverLift: CGFloat = isHovered ? (self.detailed ? 3.5 : 2.2) : 0.0
            let petalOuter: CGFloat = innerR + max(2.0, maxPetalSpan * CGFloat(radiusFactor) + hoverLift)
            
            var petal = Path()
            petal.addArc(center: center, radius: innerR, startAngle: .degrees(startDeg), endAngle: .degrees(endDeg), clockwise: false)
            petal.addArc(center: center, radius: petalOuter, startAngle: .degrees(endDeg), endAngle: .degrees(startDeg), clockwise: true)
            petal.closeSubpath()
            
            let tipColor = self.petalTipColor(intensity: slice.intensity)
            let baseColor = slice.intensity >= 0.18 ? tipColor.opacity(0.42) : self.palette.emptyDot.opacity(0.65)
            let fillAlpha: Double = isHovered ? 1.0 : (hasHover ? 0.48 : 0.92)
            let revealAlpha: Double = fillAlpha * max(0.25, easedReveal)
            let gradient = Gradient(colors: [baseColor.opacity(revealAlpha), tipColor.opacity(revealAlpha)])
            context.fill(petal, with: .radialGradient(gradient, center: center, startRadius: innerR, endRadius: petalOuter))
            
            if isHovered || (slice.index == peakIndex && slice.intensity >= 0.35) {
                let strokeColor = isHovered ? self.palette.pine.opacity(0.85) : tipColor.opacity(0.92)
                context.stroke(petal, with: .color(strokeColor), lineWidth: isHovered ? 1.25 : 0.85)
            }
            
            if self.detailed, slice.index.isMultiple(of: 2) {
                let midRad: Double = (startDeg + endDeg) * 0.5 * .pi / 180.0
                let labelR: CGFloat = outerLimit + 13
                let pt = CGPoint(x: center.x + CGFloat(cos(midRad)) * labelR, y: center.y + CGFloat(sin(midRad)) * labelR)
                let labelFont = Font.system(size: 10, weight: isHovered ? .bold : .medium, design: .rounded).monospacedDigit()
                let labelColor = isHovered ? self.palette.pine : self.palette.secondaryInk
                context.draw(Text(slice.label).font(labelFont).foregroundStyle(labelColor), at: pt, anchor: .center)
            }
        }
    }
    
    
    private func petalTipColor(intensity: Double) -> Color {
        if intensity >= 0.72 { return self.palette.tokens.heat3 }
        if intensity >= 0.42 { return self.palette.accentFill }
        if intensity >= 0.18 { return self.palette.mint }
        return self.palette.emptyDot
    }
    
    
    private func drawRoseDialAndCore(
        in context: inout GraphicsContext,
        center: CGPoint,
        innerR: CGFloat,
        outerLimit: CGFloat
    ) {
        if !self.detailed {
            let markers: [(String, Double)] = [("00", -90.0), ("06", 0.0), ("12", 90.0), ("18", 180.0)]
            let labelR: CGFloat = outerLimit + 8.5
            let markerFont = Font.system(size: 9.5, weight: .medium, design: .monospaced).monospacedDigit()
            for (text, deg) in markers {
                let rad: Double = deg * .pi / 180.0
                let pt = CGPoint(x: center.x + CGFloat(cos(rad)) * labelR, y: center.y + CGFloat(sin(rad)) * labelR)
                context.draw(Text(text).font(markerFont).foregroundStyle(self.palette.mutedInk), at: pt, anchor: .center)
            }
        }
        
        let coreSide: CGFloat = (innerR - 1) * 2
        let coreRect = CGRect(x: center.x - innerR + 1, y: center.y - innerR + 1, width: coreSide, height: coreSide)
        context.fill(Circle().path(in: coreRect), with: .color(self.palette.card))
        context.stroke(Circle().path(in: coreRect), with: .color(self.palette.hairline), lineWidth: 0.6)
        
        let activeHoveredSlice: BusynessHourSlice? = self.hoveredSliceIndex.flatMap { idx in
            self.metrics.slices.indices.contains(idx) ? self.metrics.slices[idx] : nil
        }
        let corePrimary: String = activeHoveredSlice.map { "\($0.index * 2)h" }
            ?? (self.metrics.peakHourLabel.split(separator: ":").first.map { "\($0)h" } ?? "12h")
        if self.detailed {
            let topFont = Font.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit()
            context.draw(
                Text(activeHoveredSlice?.label ?? self.metrics.peakHourLabel).font(topFont).foregroundStyle(self.palette.pine),
                at: CGPoint(x: center.x, y: center.y - 5),
                anchor: .center
            )
            let subFont = Font.system(size: 9.5, weight: .medium)
            context.draw(
                Text(activeHoveredSlice != nil ? "当前" : "峰值").font(subFont).foregroundStyle(self.palette.mutedInk),
                at: CGPoint(x: center.x, y: center.y + 8),
                anchor: .center
            )
        } else {
            let coreFont = Font.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit()
            context.draw(Text(corePrimary).font(coreFont).foregroundStyle(self.palette.pine), at: center, anchor: .center)
        }
    }
}


private struct NightingaleRoseChartView: View {
    
    let metrics: BusynessMetrics
    let palette: DashPalette
    let detailed: Bool
    var onHoverDetail: ((String?) -> Void)? = nil
    
    @State private var hoveredSliceIndex: Int?
    @State private var reveal: CGFloat = DashMotion.isReducedMotion ? 1.0 : 0.0
    
    
    var body: some View {
        GeometryReader { geo in
            NightingaleRoseCanvas(
                metrics: self.metrics,
                palette: self.palette,
                detailed: self.detailed,
                hoveredSliceIndex: self.hoveredSliceIndex,
                reveal: self.reveal
            )
            .onAppear {
                guard self.reveal < 1.0 else { return }
                withAnimation(DashMotion.resolve(DashMotion.chartReveal.delay(self.detailed ? 0.02 : 0.10))) {
                    self.reveal = 1.0
                }
            }
            .onContinuousHover { phase in
                let nextIdx: Int? = switch phase {
                    case .active(let loc):
                        self.hitTestPetal(loc, in: geo.size)
                    case .ended:
                        nil
                }
                if nextIdx != self.hoveredSliceIndex {
                    withAnimation(DashMotion.resolve(DashMotion.quick)) {
                        self.hoveredSliceIndex = nextIdx
                    }
                    if let idx = nextIdx, idx < self.metrics.slices.count {
                        let slice = self.metrics.slices[idx]
                        if self.detailed {
                            self.onHoverDetail?("\(slice.label) · \(slice.rawChars.formatted()) 字 · \(slice.rawAIRequests) 次 AI")
                        } else {
                            self.onHoverDetail?("\(slice.label) · \(slice.rawChars.formatted()) 字")
                        }
                    } else {
                        self.onHoverDetail?(nil)
                    }
                }
            }
        }
    }
    
    
    private func hitTestPetal(_ point: CGPoint, in size: CGSize) -> Int? {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let dist = hypot(dx, dy)
        let labelMargin: CGFloat = self.detailed ? 24 : 13
        let outerLimit = max(16, min(size.width, size.height) * 0.5 - labelMargin)
        let innerR = max(self.detailed ? 22 : 13, outerLimit * (self.detailed ? 0.27 : 0.30))
        guard dist >= innerR && dist <= outerLimit + 4 else { return nil }
        var angle = atan2(dy, dx) * 180.0 / .pi + 90.0
        if angle < 0 { angle += 360.0 }
        let idx = Int(floor(angle / (360.0 / Double(max(1, self.metrics.slices.count)))))
        return min(max(0, idx), max(0, self.metrics.slices.count - 1))
    }
}


// MARK: - Chart 4: 3-Column Sankey Flow Diagram (心境流向)

struct EmotionSankeyChartView: View {
    
    let snapshot: DashboardSnapshot
    let palette: DashPalette
    let detailed: Bool
    var onHoverDetail: ((String?) -> Void)? = nil
    
    @State private var hoveredHit: SankeyHit?
    @State private var reveal: CGFloat = DashMotion.isReducedMotion ? 1.0 : 0.0
    
    fileprivate struct SankeyNode {
        let label: String
        let shortLabel: String
        let weight: Double
        let color: Color
    }
    
    fileprivate struct SankeyHit: Equatable {
        let column: Int
        let index: Int
        let caption: String
    }
    
    
    var body: some View {
        let col1Nodes = self.leftTimeSlotNodes()
        let col2Nodes = self.middleMoodNodes()
        let col3Nodes = self.rightSubMoodNodes()
        
        GeometryReader { geo in
            EmotionSankeyCanvas(
                col1Nodes: col1Nodes,
                col2Nodes: col2Nodes,
                col3Nodes: col3Nodes,
                palette: self.palette,
                detailed: self.detailed,
                hoveredHit: self.hoveredHit,
                reveal: self.reveal
            )
            .onAppear {
                guard self.reveal < 1.0 else { return }
                withAnimation(DashMotion.resolve(DashMotion.chartReveal.delay(self.detailed ? 0.02 : 0.14))) {
                    self.reveal = 1.0
                }
            }
            .onContinuousHover { phase in
                let nextHit: SankeyHit? = switch phase {
                    case .active(let loc):
                        self.hitTestColumn(
                            loc,
                            in: geo.size,
                            col1: col1Nodes,
                            col2: col2Nodes,
                            col3: col3Nodes
                        )
                    case .ended:
                        nil
                }
                if nextHit != self.hoveredHit {
                    withAnimation(DashMotion.resolve(DashMotion.quick)) {
                        self.hoveredHit = nextHit
                    }
                    self.onHoverDetail?(nextHit?.caption)
                }
            }
        }
    }
    
    
    struct TimeSlotDescriptor: Equatable {
        let label: String
        let shortLabel: String
        let weight: Double
        let toneSlot: Int
    }
    
    
    /// Builds real-time-aware mood-flow time slots up to `currentHour` (0...23) so future periods
    /// (such as "夜间" or "午后" in the morning) never appear before they happen.
    static func timeSlotDescriptors(
        slices: [BusynessHourSlice],
        currentHour: Int
    ) -> [TimeSlotDescriptor] {
        let hour = min(23, max(0, currentHour))
        
        func sliceWeight(hourRange: Range<Int>) -> Double {
            var sum = 0.0
            for slice in slices {
                let startH = slice.index * 2
                let endH = startH + 2
                if endH > hourRange.lowerBound && startH < hourRange.upperBound {
                    sum += max(0.05, slice.intensity)
                }
            }
            return max(1.0, sum * 100.0)
        }
        
        if hour < 6 {
            return [
                TimeSlotDescriptor(label: "凌晨", shortLabel: "凌", weight: sliceWeight(hourRange: 0..<6), toneSlot: 2),
            ]
        } else if hour < 9 {
            return [
                TimeSlotDescriptor(label: "清晨", shortLabel: "晨", weight: sliceWeight(hourRange: 6..<9), toneSlot: 0),
            ]
        } else if hour < 12 {
            return [
                TimeSlotDescriptor(label: "清晨", shortLabel: "晨", weight: sliceWeight(hourRange: 6..<9), toneSlot: 0),
                TimeSlotDescriptor(label: "上午", shortLabel: "上", weight: sliceWeight(hourRange: 9..<12), toneSlot: 1),
            ]
        } else if hour < 18 {
            return [
                TimeSlotDescriptor(label: "晨间", shortLabel: "晨", weight: sliceWeight(hourRange: 6..<12), toneSlot: 0),
                TimeSlotDescriptor(label: "午后", shortLabel: "午", weight: sliceWeight(hourRange: 12..<18), toneSlot: 1),
            ]
        } else {
            return [
                TimeSlotDescriptor(label: "晨间", shortLabel: "晨", weight: sliceWeight(hourRange: 6..<12), toneSlot: 0),
                TimeSlotDescriptor(label: "午后", shortLabel: "午", weight: sliceWeight(hourRange: 12..<18), toneSlot: 1),
                TimeSlotDescriptor(label: "夜间", shortLabel: "夜", weight: sliceWeight(hourRange: 18..<24), toneSlot: 2),
            ]
        }
    }
    
    
    private func leftTimeSlotNodes(now: Date = Date()) -> [SankeyNode] {
        let currentHour = Calendar.current.component(.hour, from: now)
        let descriptors = Self.timeSlotDescriptors(slices: self.snapshot.busyness.slices, currentHour: currentHour)
        let series = self.palette.chartSeries
        return descriptors.map { d in
            let col = series[d.toneSlot % max(1, series.count)]
            return SankeyNode(label: d.label, shortLabel: d.label, weight: d.weight, color: col)
        }
    }
    
    
    private func middleMoodNodes() -> [SankeyNode] {
        let segs = Array(self.snapshot.mood.segments.prefix(self.detailed ? 4 : 3))
        let stageColors = self.palette.chartSeries
        guard !segs.isEmpty else {
            return [
                SankeyNode(label: "沉稳", shortLabel: "沉稳", weight: 45, color: stageColors[0]),
                SankeyNode(label: "专注", shortLabel: "专注", weight: 35, color: stageColors[1 % stageColors.count]),
                SankeyNode(label: "松弛", shortLabel: "松弛", weight: 20, color: stageColors[2 % stageColors.count]),
            ]
        }
        return segs.enumerated().map { idx, seg in
            SankeyNode(
                label: seg.label,
                shortLabel: String(seg.label.prefix(2)),
                weight: max(1, seg.weight),
                color: stageColors[idx % stageColors.count]
            )
        }
    }
    
    
    private func rightSubMoodNodes() -> [SankeyNode] {
        let series = self.palette.chartSeries
        let rightPalette: [Color] = [
            series[1 % series.count],
            series[0],
            series[3 % series.count],
            series[2 % series.count],
        ]
        var collected: [SankeyNode] = []
        for (idx, seg) in self.snapshot.mood.segments.enumerated() {
            for (cIdx, child) in seg.children.prefix(2).enumerated() {
                collected.append(SankeyNode(
                    label: child.label,
                    shortLabel: String(child.label.prefix(2)),
                    weight: max(1, child.value),
                    color: rightPalette[(idx + cIdx) % rightPalette.count]
                ))
            }
        }
        if !collected.isEmpty {
            return Array(collected.sorted { $0.weight > $1.weight }.prefix(self.detailed ? 4 : 3))
        }
        return [
            SankeyNode(label: "心流", shortLabel: "心流", weight: 42, color: rightPalette[0]),
            SankeyNode(label: "克制", shortLabel: "克制", weight: 33, color: rightPalette[1]),
            SankeyNode(label: "愉悦", shortLabel: "愉悦", weight: 25, color: rightPalette[2]),
        ]
    }
    
    
    private func hitTestColumn(
        _ point: CGPoint,
        in size: CGSize,
        col1: [SankeyNode],
        col2: [SankeyNode],
        col3: [SankeyNode]
    ) -> SankeyHit? {
        let third = size.width / 3.0
        let nodes: [SankeyNode]
        let prefix: String
        let column: Int
        if point.x < third {
            nodes = col1
            prefix = "时段"
            column = 0
        } else if point.x < third * 2 {
            nodes = col2
            prefix = "心境"
            column = 1
        } else {
            nodes = col3
            prefix = "状态"
            column = 2
        }
        let topHeaderH: CGFloat = self.detailed ? 22 : 16
        let padBottom: CGFloat = self.detailed ? 8 : 3
        let innerH = max(30, size.height - topHeaderH - padBottom)
        let laid = Self.layoutColumn(nodes: nodes, x: 0, yStart: topHeaderH, height: innerH, width: self.detailed ? 10 : 6.5, gap: self.detailed ? 8 : 4)
        let total = max(1.0, nodes.reduce(0.0) { $0 + $1.weight })
        for (idx, pair) in zip(nodes, laid).enumerated() {
            let (node, layout) = pair
            if point.y >= layout.rect.minY - 3 && point.y <= layout.rect.maxY + 3 {
                let pct = Int(((node.weight / total) * 100).rounded())
                return SankeyHit(column: column, index: idx, caption: "\(prefix) · \(node.label) \(pct)%")
            }
        }
        return nil
    }
    
    
    fileprivate static func layoutColumn(
        nodes: [SankeyNode],
        x: CGFloat,
        yStart: CGFloat,
        height: CGFloat,
        width: CGFloat,
        gap: CGFloat
    ) -> [(rect: CGRect, color: Color, weight: Double)] {
        let totalGap = CGFloat(max(0, nodes.count - 1)) * gap
        let usableH = max(12, height - totalGap)
        let minNodeH: CGFloat = nodes.isEmpty ? 0 : min(6, usableH / CGFloat(nodes.count))
        let leftoverH = max(0, usableH - minNodeH * CGFloat(nodes.count))
        let sumW = max(1.0, nodes.reduce(0.0) { $0 + $1.weight })
        
        var cursorY = yStart
        var result: [(rect: CGRect, color: Color, weight: Double)] = []
        for node in nodes {
            let h = minNodeH + leftoverH * CGFloat(node.weight / sumW)
            let rect = CGRect(x: x, y: cursorY, width: width, height: h)
            result.append((rect, node.color, node.weight))
            cursorY += h + gap
        }
        return result
    }
    
    
    fileprivate static func drawFlows(
        context: inout GraphicsContext,
        sources: [(rect: CGRect, color: Color, weight: Double)],
        targets: [(rect: CGRect, color: Color, weight: Double)],
        highlightedSourceIndex: Int? = nil,
        highlightedTargetIndex: Int? = nil,
        hasAnyHover: Bool = false
    ) {
        let totalTarget = max(1.0, targets.reduce(0.0) { $0 + $1.weight })
        let totalSource = max(1.0, sources.reduce(0.0) { $0 + $1.weight })
        var targetOffsets = targets.map { $0.rect.minY }
        
        for (sIdx, src) in sources.enumerated() {
            var srcOffsetY = src.rect.minY
            for (tIdx, tgt) in targets.enumerated() {
                let share = tgt.weight / totalTarget
                let ribbonSrcH = src.rect.height * CGFloat(share)
                let ribbonTgtH = tgt.rect.height * CGFloat(src.weight / totalSource)
                
                let sTop = srcOffsetY
                let sBot = srcOffsetY + ribbonSrcH
                let tTop = targetOffsets[tIdx]
                let tBot = targetOffsets[tIdx] + ribbonTgtH
                
                srcOffsetY = sBot
                targetOffsets[tIdx] = tBot
                
                let startX = src.rect.maxX
                let endX = tgt.rect.minX
                let ctrlX1 = startX + (endX - startX) * 0.45
                let ctrlX2 = endX - (endX - startX) * 0.45
                
                var ribbon = Path()
                ribbon.move(to: CGPoint(x: startX, y: sTop))
                ribbon.addCurve(
                    to: CGPoint(x: endX, y: tTop),
                    control1: CGPoint(x: ctrlX1, y: sTop),
                    control2: CGPoint(x: ctrlX2, y: tTop)
                )
                ribbon.addLine(to: CGPoint(x: endX, y: tBot))
                ribbon.addCurve(
                    to: CGPoint(x: startX, y: sBot),
                    control1: CGPoint(x: ctrlX2, y: tBot),
                    control2: CGPoint(x: ctrlX1, y: sBot)
                )
                ribbon.closeSubpath()
                
                let isEmphasized = (highlightedSourceIndex == sIdx) || (highlightedTargetIndex == tIdx)
                let srcAlpha: Double = !hasAnyHover ? 0.36 : (isEmphasized ? 0.56 : 0.14)
                let tgtAlpha: Double = !hasAnyHover ? 0.28 : (isEmphasized ? 0.44 : 0.10)
                
                context.fill(
                    ribbon,
                    with: .linearGradient(
                        Gradient(colors: [
                            src.color.opacity(srcAlpha),
                            tgt.color.opacity(tgtAlpha),
                        ]),
                        startPoint: CGPoint(x: startX, y: sTop),
                        endPoint: CGPoint(x: endX, y: tTop)
                    )
                )
            }
        }
    }
}


private struct EmotionSankeyCanvas: View, Animatable {
    
    let col1Nodes: [EmotionSankeyChartView.SankeyNode]
    let col2Nodes: [EmotionSankeyChartView.SankeyNode]
    let col3Nodes: [EmotionSankeyChartView.SankeyNode]
    let palette: DashPalette
    let detailed: Bool
    let hoveredHit: EmotionSankeyChartView.SankeyHit?
    var reveal: CGFloat
    
    var animatableData: CGFloat {
        get { self.reveal }
        set { self.reveal = newValue }
    }
    
    
    var body: some View {
        let progress = max(0.0, min(1.0, self.reveal))
        let hasHover = (self.hoveredHit != nil)
        
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite,
                  size.width > 8, size.height > 8 else { return }
            let leftMargin: CGFloat = self.detailed ? 72 : 30
            let rightMargin: CGFloat = self.detailed ? 82 : 32
            let topHeaderH: CGFloat = self.detailed ? 22 : 16
            let padBottom: CGFloat = self.detailed ? 8 : 3
            let nodeW: CGFloat = self.detailed ? 10 : 6.5
            let innerW = max(36, size.width - leftMargin - rightMargin)
            let innerH = max(30, size.height - topHeaderH - padBottom)
            
            let col1X = leftMargin
            let col2X = leftMargin + innerW * 0.5 - nodeW * 0.5
            let col3X = leftMargin + innerW - nodeW
            
            let headerStyle = Font.system(size: self.detailed ? 10.5 : 9.5, weight: .medium)
            let headerColor = self.palette.mutedInk.opacity(self.detailed ? 1.0 : 0.86)
            context.draw(Text("时段").font(headerStyle).foregroundStyle(headerColor), at: CGPoint(x: col1X + nodeW * 0.5, y: 7), anchor: .center)
            context.draw(Text("心境").font(headerStyle).foregroundStyle(headerColor), at: CGPoint(x: col2X + nodeW * 0.5, y: 7), anchor: .center)
            context.draw(Text("状态").font(headerStyle).foregroundStyle(headerColor), at: CGPoint(x: col3X + nodeW * 0.5, y: 7), anchor: .center)
            
            let gap: CGFloat = self.detailed ? 8 : 4
            let rects1 = EmotionSankeyChartView.layoutColumn(nodes: self.col1Nodes, x: col1X, yStart: topHeaderH, height: innerH, width: nodeW, gap: gap)
            let rects2 = EmotionSankeyChartView.layoutColumn(nodes: self.col2Nodes, x: col2X, yStart: topHeaderH, height: innerH, width: nodeW, gap: gap)
            let rects3 = EmotionSankeyChartView.layoutColumn(nodes: self.col3Nodes, x: col3X, yStart: topHeaderH, height: innerH, width: nodeW, gap: gap)
            
            let flowClipW = progress >= 0.999 ? size.width : (col1X + (col3X + nodeW - col1X) * progress)
            context.drawLayer { flowCtx in
                flowCtx.clip(to: Path(CGRect(x: 0, y: 0, width: flowClipW, height: size.height)))
                EmotionSankeyChartView.drawFlows(
                    context: &flowCtx,
                    sources: rects1,
                    targets: rects2,
                    highlightedSourceIndex: self.hoveredHit?.column == 0 ? self.hoveredHit?.index : nil,
                    highlightedTargetIndex: self.hoveredHit?.column == 1 ? self.hoveredHit?.index : nil,
                    hasAnyHover: hasHover
                )
                EmotionSankeyChartView.drawFlows(
                    context: &flowCtx,
                    sources: rects2,
                    targets: rects3,
                    highlightedSourceIndex: self.hoveredHit?.column == 1 ? self.hoveredHit?.index : nil,
                    highlightedTargetIndex: self.hoveredHit?.column == 2 ? self.hoveredHit?.index : nil,
                    hasAnyHover: hasHover
                )
            }
            
            let sum1 = max(1.0, self.col1Nodes.reduce(0.0) { $0 + $1.weight })
            let sum3 = max(1.0, self.col3Nodes.reduce(0.0) { $0 + $1.weight })
            
            let col1Alpha = min(1.0, max(0.0, Double(progress / 0.35)))
            let col2Alpha = min(1.0, max(0.0, Double((progress - 0.25) / 0.40)))
            let col3Alpha = min(1.0, max(0.0, Double((progress - 0.55) / 0.45)))
            
            for (idx, pair) in zip(self.col1Nodes, rects1).enumerated() {
                let (node, layout) = pair
                let isNodeHover = (self.hoveredHit?.column == 0 && self.hoveredHit?.index == idx)
                let dim = (hasHover && self.hoveredHit?.column == 0 && !isNodeHover) ? 0.45 : 1.0
                let nodePath = RoundedRectangle(cornerRadius: 2.5, style: .continuous).path(in: layout.rect)
                context.fill(nodePath, with: .color(node.color.opacity(col1Alpha * dim)))
                if isNodeHover {
                    context.stroke(nodePath, with: .color(self.palette.pine), lineWidth: 1.2)
                }
                if self.detailed {
                    let pct = Int(((node.weight / sum1) * 100).rounded())
                    context.draw(
                        Text("\(node.label) \(pct)%")
                            .font(.system(size: 10.5, weight: isNodeHover ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(self.palette.pine.opacity((isNodeHover ? 1.0 : 0.86) * col1Alpha)),
                        at: CGPoint(x: layout.rect.minX - 6, y: layout.rect.midY),
                        anchor: .trailing
                    )
                } else if layout.rect.height >= 10 {
                    context.draw(
                        Text(node.shortLabel)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(self.palette.secondaryInk.opacity(col1Alpha)),
                        at: CGPoint(x: layout.rect.minX - 4, y: layout.rect.midY),
                        anchor: .trailing
                    )
                }
            }
            
            for (idx, pair) in zip(self.col2Nodes, rects2).enumerated() {
                let (node, layout) = pair
                let isNodeHover = (self.hoveredHit?.column == 1 && self.hoveredHit?.index == idx)
                let dim = (hasHover && self.hoveredHit?.column == 1 && !isNodeHover) ? 0.45 : 1.0
                let nodePath = RoundedRectangle(cornerRadius: 2.5, style: .continuous).path(in: layout.rect)
                context.fill(nodePath, with: .color(node.color.opacity(col2Alpha * dim)))
                if isNodeHover {
                    context.stroke(nodePath, with: .color(self.palette.pine), lineWidth: 1.2)
                }
            }
            
            for (idx, pair) in zip(self.col3Nodes, rects3).enumerated() {
                let (node, layout) = pair
                let isNodeHover = (self.hoveredHit?.column == 2 && self.hoveredHit?.index == idx)
                let dim = (hasHover && self.hoveredHit?.column == 2 && !isNodeHover) ? 0.45 : 1.0
                let nodePath = RoundedRectangle(cornerRadius: 2.5, style: .continuous).path(in: layout.rect)
                context.fill(nodePath, with: .color(node.color.opacity(col3Alpha * dim)))
                if isNodeHover {
                    context.stroke(nodePath, with: .color(self.palette.pine), lineWidth: 1.2)
                }
                if self.detailed {
                    let pct = Int(((node.weight / sum3) * 100).rounded())
                    context.draw(
                        Text("\(node.label) \(pct)%")
                            .font(.system(size: 10.5, weight: isNodeHover ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(self.palette.pine.opacity((isNodeHover ? 1.0 : 0.86) * col3Alpha)),
                        at: CGPoint(x: layout.rect.maxX + 6, y: layout.rect.midY),
                        anchor: .leading
                    )
                } else if layout.rect.height >= 10 {
                    context.draw(
                        Text(node.shortLabel)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(self.palette.secondaryInk.opacity(col3Alpha)),
                        at: CGPoint(x: layout.rect.maxX + 4, y: layout.rect.midY),
                        anchor: .leading
                    )
                }
            }
        }
    }
}


