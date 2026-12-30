//
//  ConstellationStarMapModule.swift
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
import Observation
import SwiftUI

// MARK: - Constellation Star-Map Deep Module Seam (<= 3 Entry Points)

enum ConstellationStarMapModule {

    struct SearchableCorpusItem: Sendable {
        let id: String
        let title: String
        let category: String
        let metadata: String
        let content: String
        fileprivate let isDiacriticFree: Bool

        nonisolated init(
            id: String,
            title: String,
            category: String,
            metadata: String,
            content: String
        ) {
            self.id = id
            self.title = title
            self.category = category
            self.metadata = metadata
            self.content = content
            self.isDiacriticFree = StarMapSearchEngine.areFieldsDiacriticFree(
                title: title,
                category: category,
                metadata: metadata,
                content: content
            )
        }
    }

    struct SearchCorpusResult: Sendable, Equatable {
        let hits: [StarMapSearchHit]
        let evaluationsByID: [String: StarMapSearchEngine.MatchEvaluation]
    }


    /// Entry Point 1: Pure deterministic O(N) bidirectional tree or orbital star-map layout solver.
    nonisolated static func computeLayout(
        clusters: [StarMapClusterNode],
        style: StarMapLayoutStyle = .timeline
    ) -> StarMapLayoutEngine.LayoutResult {
        let clusterIDs = clusters.map(\.id)
        var counts: [String: Int] = [:]
        var collapsed = Set<String>()
        var leafIDsByCluster: [String: [String]] = [:]
        for cluster in clusters {
            if cluster.isCollapsed {
                collapsed.insert(cluster.id)
            } else {
                let leafIDs = cluster.leaves.prefix(40).map(\.id)
                counts[cluster.id] = leafIDs.count
                leafIDsByCluster[cluster.id] = leafIDs
            }
        }
        switch style {
            case .orbital:
                return StarMapLayoutEngine.computeOrbital(
                    clusterIDs: clusterIDs,
                    collapsedClusterIDs: collapsed,
                    leafIDsByCluster: leafIDsByCluster
                )
            case .timeline:
                let usesTimeline = clusters.contains(where: { $0.timelineLabel != nil })
                return StarMapLayoutEngine.compute(
                    clusterIDs: clusterIDs,
                    leafCountsByCluster: counts,
                    collapsedClusterIDs: collapsed,
                    leafIDsByCluster: leafIDsByCluster,
                    usesTimelineSpine: usesTimeline
                )
        }
    }


    /// Entry Point 2: Pure multi-keyword corpus search, snippet extraction, and deterministic ranking.
    nonisolated static func searchCorpus(
        _ items: [SearchableCorpusItem],
        query: String
    ) -> SearchCorpusResult {
        let preparedTerms = StarMapSearchEngine.prepareTerms(fromRawQuery: query)
        guard !preparedTerms.isEmpty else {
            return SearchCorpusResult(hits: [], evaluationsByID: [:])
        }
        var hits: [StarMapSearchHit] = []
        var evaluations: [String: StarMapSearchEngine.MatchEvaluation] = [:]
        for item in items {
            let evaluation = StarMapSearchEngine.evaluatePrepared(
                terms: preparedTerms,
                title: item.title,
                category: item.category,
                secondaryMeta: item.metadata,
                content: item.content,
                documentIsDiacriticFree: item.isDiacriticFree
            )
            guard evaluation.isMatch else { continue }
            evaluations[item.id] = evaluation
            hits.append(StarMapSearchHit(
                id: item.id,
                title: item.title,
                categoryLabel: item.category,
                metaLabel: item.metadata,
                totalHits: evaluation.totalHits,
                score: evaluation.score,
                snippet: evaluation.snippet
            ))
        }
        hits.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.totalHits != rhs.totalHits { return lhs.totalHits > rhs.totalHits }
            return lhs.id < rhs.id
        }
        return SearchCorpusResult(hits: hits, evaluationsByID: evaluations)
    }


    /// Entry Point 3: Mounts the isolated interactive star-map stage whose 120Hz pan/zoom state stays inside leaf views.
    @MainActor static func makeStage<ClusterMenu: View, LeafMenu: View>(
        hubTitle: String,
        hubSubtitle: String,
        clusters: [StarMapClusterNode],
        relations: [StarMapRelationEdge] = [],
        selectedLeafID: String?,
        multiSelectedLeafIDs: Set<String> = [],
        focusedClusterID: String?,
        searchQuery: String,
        panRequestToken: Int = 0,
        fitRequestToken: Int = 0,
        isOverlayBlockingInteraction: Bool = false,
        layoutStyle: StarMapLayoutStyle = .timeline,
        onSelectedLeafFrameChange: ((CGRect?) -> Void)? = nil,
        onSelectLeaf: @escaping (String) -> Void,
        onCommandSelectLeaf: ((String) -> Void)? = nil,
        onDoubleClickLeaf: @escaping (String) -> Void,
        onToggleCluster: @escaping (String) -> Void,
        @ViewBuilder clusterContextMenu: @escaping (StarMapClusterNode) -> ClusterMenu,
        @ViewBuilder leafContextMenu: @escaping (StarMapLeafNode) -> LeafMenu
    ) -> some View {
        ConstellationStarMapView(
            hubTitle: hubTitle,
            hubSubtitle: hubSubtitle,
            clusters: clusters,
            relations: relations,
            selectedLeafID: selectedLeafID,
            multiSelectedLeafIDs: multiSelectedLeafIDs,
            focusedClusterID: focusedClusterID,
            searchQuery: searchQuery,
            panRequestToken: panRequestToken,
            fitRequestToken: fitRequestToken,
            isOverlayBlockingInteraction: isOverlayBlockingInteraction,
            layoutStyle: layoutStyle,
            onSelectedLeafFrameChange: onSelectedLeafFrameChange,
            onSelectLeaf: onSelectLeaf,
            onCommandSelectLeaf: onCommandSelectLeaf,
            onDoubleClickLeaf: onDoubleClickLeaf,
            onToggleCluster: onToggleCluster,
            clusterContextMenu: clusterContextMenu,
            leafContextMenu: leafContextMenu
        )
    }
}

// MARK: - Structured Bidirectional Tree Layout Engine (整齐左右分栏 · 零交叉 · O(N) 确定性布局)

nonisolated enum StarMapLayoutStyle: Equatable, Sendable {
    case timeline
    case orbital
}


nonisolated enum StarMapLayoutEngine {
    
    struct PositionedCluster: Identifiable, Equatable {
        let id: String
        let worldPoint: CGPoint
        let angle: Double
    }
    
    struct PositionedLeaf: Identifiable, Equatable {
        let id: String
        let clusterID: String
        let worldPoint: CGPoint
        let parentPoint: CGPoint
        let angle: Double
    }
    
    struct LayoutResult: Equatable {
        struct LeafColumnKey: Hashable {
            let clusterID: String
            let quantizedX: Int
        }

        let hubPoint: CGPoint
        let usesTimelineSpine: Bool
        let usesOrbitalLayout: Bool
        let clusters: [PositionedCluster]
        let leaves: [PositionedLeaf]
        let bounds: CGRect
        let leafPositionsByID: [String: PositionedLeaf]
        let leafColumns: [LeafColumnKey: [PositionedLeaf]]
        
        init(
            hubPoint: CGPoint = .zero,
            usesTimelineSpine: Bool = false,
            usesOrbitalLayout: Bool = false,
            clusters: [PositionedCluster],
            leaves: [PositionedLeaf],
            bounds: CGRect
        ) {
            self.hubPoint = hubPoint
            self.usesTimelineSpine = usesTimelineSpine
            self.usesOrbitalLayout = usesOrbitalLayout
            self.clusters = clusters
            self.leaves = leaves
            self.bounds = bounds
            self.leafPositionsByID = Dictionary(leaves.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.leafColumns = Dictionary(grouping: leaves) { leaf in
                LeafColumnKey(clusterID: leaf.clusterID, quantizedX: Int(leaf.worldPoint.x.rounded()))
            }
        }
    }
    
    
    static let hubFootprint = CGSize(width: 156, height: 68)
    static let milestoneFootprint = CGSize(width: 104, height: 24)
    static let clusterFootprint = CGSize(width: 164, height: 44)
    static let leafFootprint = CGSize(width: 196, height: 56)
    
    private static let rowsPerSubcolumn = 8
    private static let rowStep: CGFloat = 66 // 56pt card + 10pt gap
    private static let clusterVerticalGap: CGFloat = 32
    private static let timelineMilestoneStep: CGFloat = 48
    private static let clusterCenterX: CGFloat = 236 // Hub half(78) + corridor(76) + Cluster half(82)
    private static let firstLeafColumnX: CGFloat = 468 // Cluster outer(318) + spine corridor(52) + Leaf half(98)
    private static let subcolumnStrideX: CGFloat = 232 // 196pt card + 36pt spine corridor
    
    
    static func compute(
        clusterIDs: [String],
        leafCountsByCluster: [String: Int],
        collapsedClusterIDs: Set<String>,
        leafIDsByCluster: [String: [String]],
        usesTimelineSpine: Bool = false
    ) -> LayoutResult {
        guard !clusterIDs.isEmpty else {
            return LayoutResult(
                hubPoint: .zero,
                usesTimelineSpine: usesTimelineSpine,
                clusters: [],
                leaves: [],
                bounds: CGRect(x: -180, y: -140, width: 360, height: 280)
            )
        }
        
        struct ClusterSpec {
            let index: Int
            let id: String
            let leaves: [String]
            let blockHeight: CGFloat
        }
        
        let specs: [ClusterSpec] = clusterIDs.enumerated().map { idx, cid in
            let isCollapsed = collapsedClusterIDs.contains(cid)
            let rawLeaves = isCollapsed ? [] : (leafIDsByCluster[cid] ?? [])
            let visibleRows = min(Self.rowsPerSubcolumn, rawLeaves.count)
            let leavesHeight = visibleRows > 0
                ? CGFloat(visibleRows) * Self.rowStep - (Self.rowStep - Self.leafFootprint.height)
                : 0
            let blockH = max(Self.clusterFootprint.height, leavesHeight)
            return ClusterSpec(index: idx, id: cid, leaves: rawLeaves, blockHeight: blockH)
        }
        
        func buildClusterLeaves(for spec: ClusterSpec, side: CGFloat, blockMidY: CGFloat, clusterPt: CGPoint) -> [PositionedLeaf] {
            guard !spec.leaves.isEmpty else { return [] }
            var clusterLeaves: [PositionedLeaf] = []
            let subcolCount = Int(ceil(Double(spec.leaves.count) / Double(Self.rowsPerSubcolumn)))
            for colIdx in 0..<subcolCount {
                let start = colIdx * Self.rowsPerSubcolumn
                let end = min(spec.leaves.count, start + Self.rowsPerSubcolumn)
                let slice = spec.leaves[start..<end]
                let colX = side * (Self.firstLeafColumnX + CGFloat(colIdx) * Self.subcolumnStrideX)
                let parentAnchor: CGPoint = colIdx == 0
                    ? clusterPt
                    : CGPoint(x: side * (Self.firstLeafColumnX + CGFloat(colIdx - 1) * Self.subcolumnStrideX), y: blockMidY)
                let startY = blockMidY - CGFloat(slice.count - 1) * Self.rowStep * 0.5
                for (rowOffset, leafID) in slice.enumerated() {
                    let pt = CGPoint(x: colX, y: startY + CGFloat(rowOffset) * Self.rowStep)
                    clusterLeaves.append(PositionedLeaf(
                        id: leafID,
                        clusterID: spec.id,
                        worldPoint: pt,
                        parentPoint: parentAnchor,
                        angle: atan2(Double(pt.y), Double(pt.x))
                    ))
                }
            }
            return clusterLeaves
        }
        
        if usesTimelineSpine {
            // Chronological Top-to-Bottom Timeline Spine down X = 0, alternating Left (-1) / Right (+1)
            let rawHubY: CGFloat = 0
            let firstZoneTop: CGFloat = Self.hubFootprint.height * 0.5 + 36
            var leftBottomY: CGFloat = firstZoneTop
            var rightBottomY: CGFloat = firstZoneTop
            var prevMilestoneY: CGFloat?
            
            var rawClusters: [PositionedCluster] = []
            var rawLeaves: [PositionedLeaf] = []
            rawClusters.reserveCapacity(specs.count)
            
            for (idx, spec) in specs.enumerated() {
                let side: CGFloat = (idx % 2 == 0) ? -1.0 : 1.0
                let sideAvailTop = (side < 0) ? leftBottomY : rightBottomY
                let minCenterForSide = sideAvailTop + spec.blockHeight * 0.5
                let minCenterForSpine = prevMilestoneY.map { $0 + Self.timelineMilestoneStep }
                    ?? (firstZoneTop + Self.clusterFootprint.height * 0.5)
                let blockMidY = max(minCenterForSide, minCenterForSpine)
                let cPt = CGPoint(x: side * Self.clusterCenterX, y: blockMidY)
                
                rawClusters.append(PositionedCluster(
                    id: spec.id,
                    worldPoint: cPt,
                    angle: atan2(Double(cPt.y), Double(cPt.x))
                ))
                rawLeaves.append(contentsOf: buildClusterLeaves(for: spec, side: side, blockMidY: blockMidY, clusterPt: cPt))
                
                prevMilestoneY = blockMidY
                let nextBottom = blockMidY + spec.blockHeight * 0.5 + Self.clusterVerticalGap
                if side < 0 {
                    leftBottomY = nextBottom
                } else {
                    rightBottomY = nextBottom
                }
            }
            
            let rawTopY = rawHubY - Self.hubFootprint.height * 0.5
            let rawBottomY = max(leftBottomY, rightBottomY) - Self.clusterVerticalGap
            let shiftY = -(rawTopY + rawBottomY) * 0.5
            
            let hubPoint = CGPoint(x: 0, y: rawHubY + shiftY)
            let shiftedClusters = rawClusters.map { c in
                let pt = CGPoint(x: c.worldPoint.x, y: c.worldPoint.y + shiftY)
                return PositionedCluster(id: c.id, worldPoint: pt, angle: atan2(Double(pt.y), Double(pt.x)))
            }
            let shiftedLeaves = rawLeaves.map { l in
                let pt = CGPoint(x: l.worldPoint.x, y: l.worldPoint.y + shiftY)
                let parentPt = CGPoint(x: l.parentPoint.x, y: l.parentPoint.y + shiftY)
                return PositionedLeaf(id: l.id, clusterID: l.clusterID, worldPoint: pt, parentPoint: parentPt, angle: atan2(Double(pt.y), Double(pt.x)))
            }
            
            var minX: CGFloat = -Self.hubFootprint.width * 0.5 - 30
            var maxX: CGFloat = Self.hubFootprint.width * 0.5 + 30
            var minY: CGFloat = hubPoint.y - Self.hubFootprint.height * 0.5 - 28
            var maxY: CGFloat = hubPoint.y + Self.hubFootprint.height * 0.5 + 28
            
            func includeTimeline(_ pt: CGPoint, size: CGSize) {
                minX = min(minX, pt.x - size.width * 0.5 - 28)
                maxX = max(maxX, pt.x + size.width * 0.5 + 28)
                minY = min(minY, pt.y - size.height * 0.5 - 28)
                maxY = max(maxY, pt.y + size.height * 0.5 + 28)
            }
            for c in shiftedClusters {
                includeTimeline(c.worldPoint, size: Self.clusterFootprint)
                includeTimeline(CGPoint(x: 0, y: c.worldPoint.y), size: Self.milestoneFootprint)
            }
            for l in shiftedLeaves {
                includeTimeline(l.worldPoint, size: Self.leafFootprint)
            }
            return LayoutResult(
                hubPoint: hubPoint,
                usesTimelineSpine: true,
                clusters: shiftedClusters,
                leaves: shiftedLeaves,
                bounds: CGRect(x: minX, y: minY, width: max(380, maxX - minX), height: max(260, maxY - minY))
            )
        }
        
        // Balance clusters cleanly across Right (+1) and Left (-1) columns
        var rightSpecs: [ClusterSpec] = []
        var leftSpecs: [ClusterSpec] = []
        var rightHeight: CGFloat = 0
        var leftHeight: CGFloat = 0
        
        for spec in specs {
            if rightSpecs.isEmpty || (specs.count > 1 && rightHeight <= leftHeight) {
                rightHeight += (rightSpecs.isEmpty ? 0 : Self.clusterVerticalGap) + spec.blockHeight
                rightSpecs.append(spec)
            } else {
                leftHeight += (leftSpecs.isEmpty ? 0 : Self.clusterVerticalGap) + spec.blockHeight
                leftSpecs.append(spec)
            }
        }
        
        var positionedClustersByIndex: [Int: PositionedCluster] = [:]
        var positionedLeavesByCluster: [Int: [PositionedLeaf]] = [:]
        
        func placeSide(_ sideSpecs: [ClusterSpec], side: CGFloat, totalHeight: CGFloat) {
            var cursorY = -totalHeight * 0.5
            for spec in sideSpecs {
                let blockMidY = cursorY + spec.blockHeight * 0.5
                let cPt = CGPoint(x: side * Self.clusterCenterX, y: blockMidY)
                let cAngle = atan2(Double(cPt.y), Double(cPt.x))
                positionedClustersByIndex[spec.index] = PositionedCluster(
                    id: spec.id,
                    worldPoint: cPt,
                    angle: cAngle
                )
                positionedLeavesByCluster[spec.index] = buildClusterLeaves(for: spec, side: side, blockMidY: blockMidY, clusterPt: cPt)
                cursorY += spec.blockHeight + Self.clusterVerticalGap
            }
        }
        
        placeSide(rightSpecs, side: 1.0, totalHeight: rightHeight)
        if !leftSpecs.isEmpty {
            placeSide(leftSpecs, side: -1.0, totalHeight: leftHeight)
        }
        
        let orderedClusters = (0..<specs.count).compactMap { positionedClustersByIndex[$0] }
        let orderedLeaves = (0..<specs.count).flatMap { positionedLeavesByCluster[$0] ?? [] }
        
        var minX: CGFloat = -Self.hubFootprint.width * 0.5 - 30
        var maxX: CGFloat = Self.hubFootprint.width * 0.5 + 30
        var minY: CGFloat = -150
        var maxY: CGFloat = 150
        
        func include(_ pt: CGPoint, size: CGSize) {
            minX = min(minX, pt.x - size.width * 0.5 - 28)
            maxX = max(maxX, pt.x + size.width * 0.5 + 28)
            minY = min(minY, pt.y - size.height * 0.5 - 28)
            maxY = max(maxY, pt.y + size.height * 0.5 + 28)
        }
        
        for c in orderedClusters {
            include(c.worldPoint, size: Self.clusterFootprint)
        }
        for l in orderedLeaves {
            include(l.worldPoint, size: Self.leafFootprint)
        }
        
        return LayoutResult(
            hubPoint: .zero,
            usesTimelineSpine: false,
            clusters: orderedClusters,
            leaves: orderedLeaves,
            bounds: CGRect(x: minX, y: minY, width: max(380, maxX - minX), height: max(300, maxY - minY))
        )
    }
    
    
    /// Pure deterministic non-overlapping orbital universe layout for Document Center.
    static func computeOrbital(
        clusterIDs: [String],
        collapsedClusterIDs: Set<String>,
        leafIDsByCluster: [String: [String]]
    ) -> LayoutResult {
        guard !clusterIDs.isEmpty else {
            return LayoutResult(
                hubPoint: .zero,
                usesTimelineSpine: false,
                usesOrbitalLayout: true,
                clusters: [],
                leaves: [],
                bounds: CGRect(x: -180, y: -140, width: 360, height: 280)
            )
        }
        
        let hubClearanceBox = CGRect(
            x: -Self.hubFootprint.width * 0.5 - 16,
            y: -Self.hubFootprint.height * 0.5 - 16,
            width: Self.hubFootprint.width + 32,
            height: Self.hubFootprint.height + 32
        )
        
        var placedBoxes: [CGRect] = [hubClearanceBox]
        var orderedClusters: [PositionedCluster] = []
        var orderedLeaves: [PositionedLeaf] = []
        orderedClusters.reserveCapacity(clusterIDs.count)
        
        let goldenAngle = 2.39996322972865332
        let baseClusterGapX: CGFloat = Self.clusterFootprint.width * 0.5 + 48 + Self.leafFootprint.width * 0.5
        
        for (idx, cid) in clusterIDs.enumerated() {
            let ringIndex = Self.orbitalRingIndex(forClusterIndex: idx)
            let ringStart = Self.orbitalRingFirstIndex(ringIndex)
            let ringCapacity = Self.orbitalRingCapacity(ringIndex)
            let countInRing = min(ringCapacity, clusterIDs.count - ringStart)
            let posInRing = idx - ringStart
            let baseAngle = (Double(posInRing) / Double(max(1, countInRing))) * (.pi * 2.0) + goldenAngle * Double(ringIndex)
            let dirX = CGFloat(cos(baseAngle))
            let dirY = CGFloat(sin(baseAngle))
            let side: CGFloat = dirX >= 0 ? 1.0 : -1.0
            
            let leafIDs = collapsedClusterIDs.contains(cid) ? [] : (leafIDsByCluster[cid] ?? [])
            var radius: CGFloat = 250 + CGFloat(ringIndex) * 320
            var candidateClusterPt = CGPoint(x: dirX * radius, y: dirY * radius)
            var candidateLeaves: [PositionedLeaf] = []
            var candidateBox = CGRect.zero
            
            for _ in 0..<260 {
                candidateClusterPt = CGPoint(x: dirX * radius, y: dirY * radius)
                (candidateLeaves, candidateBox) = Self.orbitalClusterBlock(
                    clusterID: cid,
                    clusterPt: candidateClusterPt,
                    side: side,
                    baseOffsetX: baseClusterGapX,
                    leafIDs: leafIDs
                )
                let padded = candidateBox.insetBy(dx: -10, dy: -10)
                if !placedBoxes.contains(where: { $0.intersects(padded) }) {
                    break
                }
                radius += 58
            }
            
            placedBoxes.append(candidateBox)
            orderedClusters.append(PositionedCluster(
                id: cid,
                worldPoint: candidateClusterPt,
                angle: atan2(Double(candidateClusterPt.y), Double(candidateClusterPt.x))
            ))
            orderedLeaves.append(contentsOf: candidateLeaves)
        }
        
        let unionBounds = placedBoxes.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -24, dy: -24)
        return LayoutResult(
            hubPoint: .zero,
            usesTimelineSpine: false,
            usesOrbitalLayout: true,
            clusters: orderedClusters,
            leaves: orderedLeaves,
            bounds: CGRect(
                x: unionBounds.minX,
                y: unionBounds.minY,
                width: max(380, unionBounds.width),
                height: max(300, unionBounds.height)
            )
        )
    }
    
    
    private static func orbitalRingIndex(forClusterIndex index: Int) -> Int {
        var ring = 0
        var remaining = index
        while true {
            let cap = Self.orbitalRingCapacity(ring)
            if remaining < cap { return ring }
            remaining -= cap
            ring += 1
        }
    }
    
    
    private static func orbitalRingFirstIndex(_ ring: Int) -> Int {
        guard ring > 0 else { return 0 }
        var total = 0
        for r in 0..<ring {
            total += Self.orbitalRingCapacity(r)
        }
        return total
    }
    
    
    private static func orbitalRingCapacity(_ ring: Int) -> Int {
        6 + ring * 6
    }
    
    
    private static func orbitalClusterBlock(
        clusterID: String,
        clusterPt: CGPoint,
        side: CGFloat,
        baseOffsetX: CGFloat,
        leafIDs: [String]
    ) -> (leaves: [PositionedLeaf], bounds: CGRect) {
        var box = CGRect(
            x: clusterPt.x - Self.clusterFootprint.width * 0.5,
            y: clusterPt.y - Self.clusterFootprint.height * 0.5,
            width: Self.clusterFootprint.width,
            height: Self.clusterFootprint.height
        )
        guard !leafIDs.isEmpty else { return ([], box) }
        
        var leaves: [PositionedLeaf] = []
        leaves.reserveCapacity(leafIDs.count)
        let subcolCount = Int(ceil(Double(leafIDs.count) / Double(Self.rowsPerSubcolumn)))
        for colIdx in 0..<subcolCount {
            let start = colIdx * Self.rowsPerSubcolumn
            let end = min(leafIDs.count, start + Self.rowsPerSubcolumn)
            let slice = leafIDs[start..<end]
            let colX = clusterPt.x + side * (baseOffsetX + CGFloat(colIdx) * Self.subcolumnStrideX)
            let startY = clusterPt.y - CGFloat(slice.count - 1) * Self.rowStep * 0.5
            for (rowOffset, leafID) in slice.enumerated() {
                let pt = CGPoint(x: colX, y: startY + CGFloat(rowOffset) * Self.rowStep)
                leaves.append(PositionedLeaf(
                    id: leafID,
                    clusterID: clusterID,
                    worldPoint: pt,
                    parentPoint: clusterPt,
                    angle: atan2(Double(pt.y), Double(pt.x))
                ))
                let leafRect = CGRect(
                    x: pt.x - Self.leafFootprint.width * 0.5,
                    y: pt.y - Self.leafFootprint.height * 0.5,
                    width: Self.leafFootprint.width,
                    height: Self.leafFootprint.height
                )
                box = box.union(leafRect)
            }
        }
        return (leaves, box)
    }
}


// MARK: - Full-Text Multi-Keyword Search Engine

nonisolated struct StarMapSearchHit: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let categoryLabel: String
    let metaLabel: String
    let totalHits: Int
    let score: Int
    let snippet: String?
}


nonisolated enum StarMapSearchEngine {

    struct PreparedTerm: @unchecked Sendable {
        let raw: String
        let cfTerm: CFString
        let utf16Length: CFIndex
        let isDiacriticFree: Bool
        let hasASCIILetter: Bool
    }

    struct SearchDocument: Sendable {
        let title: String
        let category: String
        let metadata: String
        let content: String
        fileprivate let isDiacriticFree: Bool

        init(title: String, category: String, metadata: String, content: String) {
            self.title = title
            self.category = category
            self.metadata = metadata
            self.content = content
            self.isDiacriticFree = StarMapSearchEngine.areFieldsDiacriticFree(
                title: title,
                category: category,
                metadata: metadata,
                content: content
            )
        }

        func evaluate(terms: [String]) -> MatchEvaluation {
            let prepared = StarMapSearchEngine.prepareTerms(fromParsedTerms: terms)
            return StarMapSearchEngine.evaluatePrepared(
                terms: prepared,
                title: self.title,
                category: self.category,
                secondaryMeta: self.metadata,
                content: self.content,
                documentIsDiacriticFree: self.isDiacriticFree
            )
        }
    }
    
    struct MatchEvaluation: Sendable, Equatable {
        let isMatch: Bool
        let score: Int
        let totalHits: Int
        let snippet: String?
        let matchedTerms: [String]
    }

    nonisolated(unsafe) private static let diacriticSensitiveCharSet: CFCharacterSet = {
        var safe = CharacterSet()
        safe.insert(charactersIn: Unicode.Scalar(0x0000)!...Unicode.Scalar(0x007F)!)
        safe.insert(charactersIn: Unicode.Scalar(0x2010)!...Unicode.Scalar(0x2027)!)
        safe.insert(charactersIn: Unicode.Scalar(0x3000)!...Unicode.Scalar(0x303F)!)
        safe.insert(charactersIn: Unicode.Scalar(0x4E00)!...Unicode.Scalar(0x9FFF)!)
        safe.insert(charactersIn: Unicode.Scalar(0xFF01)!...Unicode.Scalar(0xFF20)!)
        safe.insert(charactersIn: Unicode.Scalar(0xFF3B)!...Unicode.Scalar(0xFF40)!)
        safe.insert(charactersIn: Unicode.Scalar(0xFF5B)!...Unicode.Scalar(0xFF65)!)
        return safe.inverted as CFCharacterSet
    }()

    nonisolated(unsafe) private static let asciiLettersCharSet: CFCharacterSet = {
        var letters = CharacterSet()
        letters.insert(charactersIn: "A"..."Z")
        letters.insert(charactersIn: "a"..."z")
        return letters as CFCharacterSet
    }()


    fileprivate static func isStringDiacriticFree(_ text: String) -> Bool {
        guard !text.isEmpty else { return true }
        let cf = text as CFString
        let len = CFStringGetLength(cf)
        guard len > 0 else { return true }
        return !CFStringFindCharacterFromSet(
            cf,
            Self.diacriticSensitiveCharSet,
            CFRange(location: 0, length: len),
            [],
            nil
        )
    }


    fileprivate static func areFieldsDiacriticFree(
        title: String,
        category: String,
        metadata: String,
        content: String
    ) -> Bool {
        Self.isStringDiacriticFree(title)
            && Self.isStringDiacriticFree(category)
            && Self.isStringDiacriticFree(metadata)
            && Self.isStringDiacriticFree(content)
    }


    static func prepareTerms(fromRawQuery rawQuery: String) -> [PreparedTerm] {
        Self.prepareTerms(fromParsedTerms: Self.parseTerms(rawQuery))
    }


    static func prepareTerms(fromParsedTerms terms: [String]) -> [PreparedTerm] {
        terms.map { term in
            let cf = term as CFString
            let len = CFStringGetLength(cf)
            let diacriticFree = !CFStringFindCharacterFromSet(
                cf,
                Self.diacriticSensitiveCharSet,
                CFRange(location: 0, length: len),
                [],
                nil
            )
            let hasASCII = CFStringFindCharacterFromSet(
                cf,
                Self.asciiLettersCharSet,
                CFRange(location: 0, length: len),
                [],
                nil
            )
            return PreparedTerm(
                raw: term,
                cfTerm: cf,
                utf16Length: len,
                isDiacriticFree: diacriticFree,
                hasASCIILetter: hasASCII
            )
        }
    }


    @concurrent static func evaluateCorpus(_ documents: [SearchDocument], terms: [String]) async -> [MatchEvaluation]? {
        let prepared = Self.prepareTerms(fromParsedTerms: terms)
        var evaluations: [MatchEvaluation] = []
        evaluations.reserveCapacity(documents.count)
        for document in documents {
            guard !Task.isCancelled else { return nil }
            evaluations.append(Self.evaluatePrepared(
                terms: prepared,
                title: document.title,
                category: document.category,
                secondaryMeta: document.metadata,
                content: document.content,
                documentIsDiacriticFree: document.isDiacriticFree
            ))
        }
        return evaluations
    }
    
    
    static func parseTerms(_ rawQuery: String) -> [String] {
        var seen = Set<String>()
        var terms: [String] = []
        for piece in rawQuery.components(separatedBy: .whitespacesAndNewlines) {
            let clean = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            let folded = clean.lowercased()
            guard !clean.isEmpty, seen.insert(folded).inserted else { continue }
            terms.append(clean)
        }
        return terms
    }
    
    
    static func evaluate(
        queryTerms: [String],
        title: String,
        category: String,
        secondaryMeta: String,
        content: String
    ) -> MatchEvaluation {
        guard !queryTerms.isEmpty else {
            return MatchEvaluation(isMatch: true, score: 0, totalHits: 0, snippet: nil, matchedTerms: [])
        }
        let prepared = Self.prepareTerms(fromParsedTerms: queryTerms)
        let docDiacriticFree = Self.areFieldsDiacriticFree(
            title: title,
            category: category,
            metadata: secondaryMeta,
            content: content
        )
        return Self.evaluatePrepared(
            terms: prepared,
            title: title,
            category: category,
            secondaryMeta: secondaryMeta,
            content: content,
            documentIsDiacriticFree: docDiacriticFree
        )
    }


    fileprivate static func evaluatePrepared(
        terms: [PreparedTerm],
        title: String,
        category: String,
        secondaryMeta: String,
        content: String,
        documentIsDiacriticFree: Bool
    ) -> MatchEvaluation {
        guard !terms.isEmpty else {
            return MatchEvaluation(isMatch: true, score: 0, totalHits: 0, snippet: nil, matchedTerms: [])
        }

        let cfTitle = title as CFString
        let cfCategory = category as CFString
        let cfMeta = secondaryMeta as CFString
        let cfContent = content as CFString
        let titleLen = CFStringGetLength(cfTitle)
        let categoryLen = CFStringGetLength(cfCategory)
        let metaLen = CFStringGetLength(cfMeta)
        let contentLen = CFStringGetLength(cfContent)

        struct FirstPassHit {
            let term: PreparedTerm
            let flags: CFStringCompareFlags
            let titleCount: Int
            let categoryCount: Int
            let metaCount: Int
            let firstContentHit: CFRange?
        }

        var firstPass: [FirstPassHit] = []
        firstPass.reserveCapacity(terms.count)

        // Phase 1: Fail-fast presence & metadata counts (finds only the 1st content hit per term before counting 2..50)
        for term in terms {
            let flags: CFStringCompareFlags = (documentIsDiacriticFree && term.isDiacriticFree)
                ? (term.hasASCIILetter ? [.compareCaseInsensitive] : [])
                : [.compareCaseInsensitive, .compareDiacriticInsensitive]

            let titleCount = Self.countCFOccurrences(of: term.cfTerm, in: cfTitle, length: titleLen, flags: flags, cap: 8)
            let categoryCount = Self.countCFOccurrences(of: term.cfTerm, in: cfCategory, length: categoryLen, flags: flags, cap: 4)
            let metaCount = Self.countCFOccurrences(of: term.cfTerm, in: cfMeta, length: metaLen, flags: flags, cap: 4)
            let firstContent = Self.findFirstCFOccurrence(of: term.cfTerm, in: cfContent, length: contentLen, flags: flags)

            if titleCount == 0 && categoryCount == 0 && metaCount == 0 && firstContent == nil {
                return MatchEvaluation(isMatch: false, score: 0, totalHits: 0, snippet: nil, matchedTerms: [])
            }
            firstPass.append(FirstPassHit(
                term: term,
                flags: flags,
                titleCount: titleCount,
                categoryCount: categoryCount,
                metaCount: metaCount,
                firstContentHit: firstContent
            ))
        }

        // Phase 2: All terms matched — complete capped content counts, score, and snippet extraction
        var score = 0
        var totalHits = 0
        var matched: [String] = []
        matched.reserveCapacity(firstPass.count)
        var earliestCFRange: CFRange?
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)

        for hit in firstPass {
            let contentCount: Int
            if let first = hit.firstContentHit {
                let nextLoc = first.location + max(1, first.length)
                contentCount = 1 + Self.countCFOccurrences(
                    of: hit.term.cfTerm,
                    in: cfContent,
                    start: nextLoc,
                    length: contentLen,
                    flags: hit.flags,
                    cap: 49
                )
                if let existing = earliestCFRange {
                    if first.location < existing.location {
                        earliestCFRange = first
                    }
                } else {
                    earliestCFRange = first
                }
            } else {
                contentCount = 0
            }

            let termHits = hit.titleCount + hit.categoryCount + hit.metaCount + contentCount
            matched.append(hit.term.raw)
            totalHits += termHits

            if hit.titleCount > 0 {
                if trimmedTitle.compare(hit.term.raw, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                    score += 180
                } else {
                    score += 110 + min(3, hit.titleCount) * 20
                }
            }
            if hit.categoryCount > 0 {
                score += 45
            }
            if hit.metaCount > 0 {
                score += 25
            }
            score += min(40, contentCount) * 12
        }

        let snippet: String? = if let best = earliestCFRange,
                                  let swiftRange = Range(NSRange(location: best.location, length: best.length), in: content)
        {
            Self.extractSnippet(in: content, anchorRange: swiftRange)
        } else {
            nil
        }
        return MatchEvaluation(
            isMatch: true,
            score: score,
            totalHits: totalHits,
            snippet: snippet,
            matchedTerms: matched
        )
    }


    private static func findFirstCFOccurrence(
        of term: CFString,
        in text: CFString,
        length: CFIndex,
        flags: CFStringCompareFlags
    ) -> CFRange? {
        guard length > 0 else { return nil }
        var found = CFRange(location: 0, length: 0)
        guard CFStringFindWithOptions(text, term, CFRange(location: 0, length: length), flags, &found) else {
            return nil
        }
        return found
    }


    private static func countCFOccurrences(
        of term: CFString,
        in text: CFString,
        start: CFIndex = 0,
        length: CFIndex,
        flags: CFStringCompareFlags,
        cap: Int
    ) -> Int {
        guard length > start, cap > 0 else { return 0 }
        var count = 0
        var cursor = start
        var found = CFRange(location: 0, length: 0)
        while cursor < length && count < cap {
            guard CFStringFindWithOptions(
                text,
                term,
                CFRange(location: cursor, length: length - cursor),
                flags,
                &found
            ) else { break }
            count += 1
            cursor = found.location + max(1, found.length)
        }
        return count
    }
    
    
    private static func extractSnippet(
        in content: String,
        anchorRange: Range<String.Index>
    ) -> String? {
        let lowerBound = content.index(anchorRange.lowerBound, offsetBy: -26, limitedBy: content.startIndex) ?? content.startIndex
        let upperBound = content.index(anchorRange.upperBound, offsetBy: 48, limitedBy: content.endIndex) ?? content.endIndex
        let collapsed = Self.collapseWhitespace(content[lowerBound..<upperBound])
        guard !collapsed.isEmpty else { return nil }
        let prefix = lowerBound > content.startIndex ? "..." : ""
        let suffix = upperBound < content.endIndex ? "..." : ""
        return "\(prefix)\(collapsed)\(suffix)"
    }


    private static func collapseWhitespace(_ raw: Substring) -> String {
        var result = String()
        result.reserveCapacity(raw.utf8.count)
        var pendingSpace = false
        var hasEmittedChar = false
        for ch in raw {
            if ch.isWhitespace {
                if hasEmittedChar {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    result.append(" ")
                    pendingSpace = false
                }
                result.append(ch)
                hasEmittedChar = true
            }
        }
        return result
    }
}


// MARK: - Cross-Node Semantic & Structural Relationship Engine

nonisolated struct StarMapRelationEdge: Identifiable, Equatable, Sendable {
    let sourceID: String
    let targetID: String
    let strength: Double
    let reason: String
    
    var id: String {
        self.sourceID < self.targetID
            ? "\(self.sourceID)<->\(self.targetID)"
            : "\(self.targetID)<->\(self.sourceID)"
    }
}


nonisolated enum StarMapRelationEngine {
    
    struct CorpusDocument: Equatable, Sendable {
        let id: String
        let title: String
        let group: String
        let folderPath: String?
        let content: String
        let sortTimestamp: TimeInterval
    }

    static let corpusLimit = 64
    
    private static let asciiStopWords: Set<String> = [
        "the", "and", "for", "with", "this", "that", "from", "have", "has", "was", "were",
        "are", "but", "not", "you", "your", "our", "will", "can", "into", "about", "more",
        "http", "https", "www", "com", "org", "var", "let", "func", "return", "import",
        "struct", "class", "enum", "true", "false", "null", "nil", "none", "markdown",
    ]
    
    private static let cjkStopWords: Set<String> = [
        "未命名", "文档", "周报", "本周", "上周", "工作", "总结", "完成", "进行", "问题",
        "需要", "可以", "一个", "我们", "目前", "相关", "内容", "记录", "使用", "通过",
        "支持", "已经", "如果", "没有", "以及", "主要", "部分", "方面", "情况",
    ]
    
    private nonisolated(unsafe) static let asciiTermRegex = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9_\-\.]{2,24}"#)
    private nonisolated(unsafe) static let cjkTermRegex = try? NSRegularExpression(pattern: #"[\p{Han}]{2,12}"#)
    private nonisolated(unsafe) static let structTermRegex = try? NSRegularExpression(
        pattern: #"(?:^#{1,4}\s+([^\n]+)|\[\[([^\]\n]+)\]\]|「([^」\n]+)」|【([^】\n]+)】|`([^`\n]{2,28})`|\*\*([^\*\n]{2,28})\*\*)"#,
        options: [.anchorsMatchLines]
    )
    
    private final class TermCacheBox: @unchecked Sendable {
        let lock = NSLock()
        var termsByKey: [String: Set<String>] = [:]
        var keyOrder: [String] = []
    }
    private static let termCache = TermCacheBox()
    private static let maxCachedTermEntries = 512
    
    
    private static func termCacheKey(title: String, sampledBody: Substring) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in title.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        hash ^= 0xFF
        for byte in sampledBody.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return "\(title.count):\(sampledBody.count):\(hash)"
    }
    
    
    static func extractKeyTerms(title: String, content: String) -> Set<String> {
        let sampledBody = content.prefix(6_000)
        let key = Self.termCacheKey(title: title, sampledBody: sampledBody)
        Self.termCache.lock.lock()
        if let cached = Self.termCache.termsByKey[key] {
            Self.termCache.lock.unlock()
            return cached
        }
        Self.termCache.lock.unlock()
        
        var terms = Set<String>()
        
        func harvestASCIIAndCJK(from text: String, addBigrams: Bool) {
            // ASCII identifiers / words (>= 3 chars)
            if let asciiRegex = Self.asciiTermRegex {
                let ns = text as NSString
                for m in asciiRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let token = ns.substring(with: m.range).trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
                    let lower = token.lowercased()
                    guard token.count >= 3, !Self.asciiStopWords.contains(lower) else { continue }
                    terms.insert(token.count <= 14 ? token : lower)
                }
            }
            
            // CJK phrase spans (2...6 Han characters or frequent bigrams)
            if let cjkRegex = Self.cjkTermRegex {
                let ns = text as NSString
                var cjkCounts: [String: Int] = [:]
                for m in cjkRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let span = ns.substring(with: m.range)
                    if span.count <= 5 && !Self.cjkStopWords.contains(span) {
                        terms.insert(span)
                    }
                    if addBigrams && span.count >= 4 {
                        let chars = Array(span)
                        for idx in 0...(chars.count - 2) {
                            let bg = String(chars[idx...(idx + 1)])
                            if !Self.cjkStopWords.contains(bg) {
                                cjkCounts[bg, default: 0] += 1
                            }
                        }
                    }
                }
                if addBigrams {
                    for (bg, count) in cjkCounts where count >= 2 {
                        terms.insert(bg)
                    }
                }
            }
        }
        
        let cleanTitle = Self.normalizedCleanTitle(title)
        if !cleanTitle.isEmpty {
            harvestASCIIAndCJK(from: cleanTitle, addBigrams: true)
        }
        
        // Extract structural cues from Markdown headings, [[wiki links]], quotes, bold & code spans
        let sampledString = String(sampledBody)
        if let structRegex = Self.structTermRegex {
            let ns = sampledString as NSString
            for m in structRegex.matches(in: sampledString, range: NSRange(location: 0, length: ns.length)) {
                for g in 1..<m.numberOfRanges {
                    let r = m.range(at: g)
                    if r.location != NSNotFound && r.length > 0 {
                        let captured = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
                        harvestASCIIAndCJK(from: captured, addBigrams: true)
                    }
                }
            }
        }
        
        harvestASCIIAndCJK(from: String(sampledString.prefix(3_000)), addBigrams: true)
        
        Self.termCache.lock.lock()
        Self.termCache.termsByKey[key] = terms
        Self.termCache.keyOrder.removeAll { $0 == key }
        Self.termCache.keyOrder.append(key)
        while Self.termCache.keyOrder.count > Self.maxCachedTermEntries {
            let evicted = Self.termCache.keyOrder.removeFirst()
            Self.termCache.termsByKey.removeValue(forKey: evicted)
        }
        Self.termCache.lock.unlock()
        return terms
    }
    
    
    static func buildRelations(
        for docs: [CorpusDocument],
        maxEdgesPerNode: Int = 3
    ) -> [StarMapRelationEdge] {
        guard docs.count >= 2 else { return [] }
        let cappedDocs = Array(docs.prefix(Self.corpusLimit))
        
        var lowerTermsByDoc: [String: [String: String]] = [:] // lowercased -> display casing
        var docFreq: [String: Int] = [:]
        var cleanTitles: [String] = []
        var cleanTitleLowers: [String] = []
        var bodyLowers: [String] = []
        cleanTitles.reserveCapacity(cappedDocs.count)
        cleanTitleLowers.reserveCapacity(cappedDocs.count)
        bodyLowers.reserveCapacity(cappedDocs.count)
        
        for doc in cappedDocs {
            let extracted = Self.extractKeyTerms(title: doc.title, content: doc.content)
            var lowerMap: [String: String] = [:]
            for t in extracted {
                let lower = t.lowercased()
                if lowerMap[lower] == nil {
                    lowerMap[lower] = t
                }
            }
            lowerTermsByDoc[doc.id] = lowerMap
            for lower in lowerMap.keys {
                docFreq[lower, default: 0] += 1
            }
            let cTitle = Self.normalizedCleanTitle(doc.title)
            cleanTitles.append(cTitle)
            cleanTitleLowers.append(cTitle.lowercased())
            bodyLowers.append(doc.content.prefix(2_400).lowercased())
        }
        
        let maxAllowedDF = max(2, Int(ceil(Double(cappedDocs.count) * 0.6)))
        let discriminativeTerms = docFreq.compactMap { (2...maxAllowedDF).contains($0.value) ? $0.key : nil }
        let discriminativeByIndex: [Set<String>] = cappedDocs.map { doc in
            let map = lowerTermsByDoc[doc.id] ?? [:]
            return Set(map.keys).intersection(discriminativeTerms)
        }
        
        var candidates: [StarMapRelationEdge] = []
        let minimumSharedTerms = cappedDocs.count > 8 ? 2 : 1
        
        for i in 0..<(cappedDocs.count - 1) {
            let a = cappedDocs[i]
            let aTitleClean = cleanTitles[i]
            let aTitleLower = cleanTitleLowers[i]
            let aLowerMap = lowerTermsByDoc[a.id] ?? [:]
            let aDiscriminative = discriminativeByIndex[i]
            let aBodyLower = bodyLowers[i]
            
            for j in (i + 1)..<cappedDocs.count {
                let b = cappedDocs[j]
                let bTitleClean = cleanTitles[j]
                let bTitleLower = cleanTitleLowers[j]
                let bBodyLower = bodyLowers[j]
                
                var bestStrength = 0.0
                var bestReason = ""
                
                // 1. Explicit title cross-mention
                if bTitleClean.count >= 3 && aBodyLower.contains(bTitleLower) {
                    bestStrength = 0.86
                    bestReason = "提及「\(String(bTitleClean.prefix(12)))」"
                } else if aTitleClean.count >= 3 && bBodyLower.contains(aTitleLower) {
                    bestStrength = 0.86
                    bestReason = "提及「\(String(aTitleClean.prefix(12)))」"
                }
                
                // 2. Shared discriminative keywords / concepts
                let bLowerMap = lowerTermsByDoc[b.id] ?? [:]
                let bDiscriminative = discriminativeByIndex[j]
                let sharedLowers = aDiscriminative.intersection(bDiscriminative)
                
                if sharedLowers.count >= minimumSharedTerms {
                    let topicStrength = min(0.92, 0.34 + Double(sharedLowers.count) * 0.14)
                    if topicStrength > bestStrength {
                        let rankedShared = sharedLowers.sorted { lhs, rhs in
                            let dfL = docFreq[lhs] ?? 99
                            let dfR = docFreq[rhs] ?? 99
                            if dfL != dfR { return dfL < dfR }
                            return lhs.count > rhs.count
                        }
                        let labels = rankedShared.prefix(2).compactMap { key in
                            aLowerMap[key] ?? bLowerMap[key]
                        }
                        bestStrength = topicStrength
                        bestReason = "共现：" + labels.joined(separator: " · ")
                    }
                }
                
                // 3. Same local folder path
                if let folderA = a.folderPath, let folderB = b.folderPath,
                   !folderA.isEmpty, folderA == folderB
                {
                    let folderName = URL(filePath: folderA).lastPathComponent
                    if bestStrength < 0.48 {
                        bestStrength = max(bestStrength + 0.20, 0.48)
                        if bestReason.isEmpty {
                            bestReason = folderName.isEmpty ? "同目录" : "同目录 · \(folderName)"
                        }
                    } else {
                        bestStrength = min(0.95, bestStrength + 0.08)
                    }
                }
                
                if bestStrength >= 0.42, !bestReason.isEmpty {
                    candidates.append(StarMapRelationEdge(
                        sourceID: a.id,
                        targetID: b.id,
                        strength: bestStrength,
                        reason: bestReason
                    ))
                }
            }
        }
        
        let sorted = candidates.sorted { lhs, rhs in
            if lhs.strength != rhs.strength { return lhs.strength > rhs.strength }
            return lhs.id < rhs.id
        }
        
        var degreeByNode: [String: Int] = [:]
        var accepted: [StarMapRelationEdge] = []
        var seenPairs = Set<String>()
        
        for edge in sorted {
            guard seenPairs.insert(edge.id).inserted else { continue }
            let degA = degreeByNode[edge.sourceID, default: 0]
            let degB = degreeByNode[edge.targetID, default: 0]
            guard degA < maxEdgesPerNode && degB < maxEdgesPerNode else { continue }
            accepted.append(edge)
            degreeByNode[edge.sourceID] = degA + 1
            degreeByNode[edge.targetID] = degB + 1
            if accepted.count >= 48 { break }
        }
        
        return accepted
    }
    
    
    private static func normalizedCleanTitle(_ title: String) -> String {
        var clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dotIdx = clean.lastIndex(of: "."), clean.distance(from: dotIdx, to: clean.endIndex) <= 6 {
            clean = String(clean[..<dotIdx])
        }
        guard !DocumentCenterAgentOrganizer.isGenericUntitled(clean, hasFilePath: false) else { return "" }
        return clean
    }
}



// MARK: - Shared Structured Constellation Star-Map Engine (文档星图 / 周报星图)

struct StarMapClusterNode: Identifiable, Equatable {
    let id: String
    let title: String
    let countText: String
    let accent: Color
    let isCollapsed: Bool
    let leaves: [StarMapLeafNode]
    let timelineLabel: String?
    let sortTimestamp: TimeInterval
    
    init(
        id: String,
        title: String,
        countText: String,
        accent: Color,
        isCollapsed: Bool,
        leaves: [StarMapLeafNode],
        timelineLabel: String? = nil,
        sortTimestamp: TimeInterval = 0
    ) {
        self.id = id
        self.title = title
        self.countText = countText
        self.accent = accent
        self.isCollapsed = isCollapsed
        self.leaves = leaves
        self.timelineLabel = timelineLabel
        self.sortTimestamp = sortTimestamp
    }
}


struct StarMapLeafNode: Identifiable, Equatable {
    let id: String
    let clusterID: String
    let title: String
    let metaLine: String
    let statusBadge: String?
    let dotColor: Color
    let weight: Double
    let isHighlighted: Bool
}


/// Lightweight AppKit trackpad pan & pinch/⌘-scroll zoom bridge that never blocks inner ScrollViews (QuickLook / Search HUD).
private final class StarMapTrackpadEventMonitorNSView: NSView {
    
    var onPan: ((CGFloat, CGFloat) -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var isBlockedByOverlay: Bool = false
    private var eventMonitor: Any?
    
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.teardownMonitor()
        guard self.window != nil else { return }
        self.eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
            guard let self,
                  !self.isBlockedByOverlay,
                  let window = self.window,
                  event.window === window,
                  !self.isHiddenOrHasHiddenAncestor
            else { return event }
            
            let localPt = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(localPt) else { return event }
            
            // Let inner scroll views (QuickLook text preview or Search Hits list) handle their own scrolling
            if let hitView = window.contentView?.hitTest(event.locationInWindow),
               hitView.enclosingScrollView != nil
            {
                return event
            }
            
            if event.type == .magnify {
                self.onZoom?(1.0 + event.magnification)
                return nil
            } else if event.type == .scrollWheel {
                if event.modifierFlags.contains(.command) {
                    let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.004 : 0.02)
                    self.onZoom?(1.0 + delta)
                } else {
                    let mul: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
                    self.onPan?(event.scrollingDeltaX * mul, event.scrollingDeltaY * mul)
                }
                return nil
            }
            return event
        }
    }
    
    
    private func teardownMonitor() {
        if let monitor = self.eventMonitor {
            NSEvent.removeMonitor(monitor)
            self.eventMonitor = nil
        }
    }
    
    
    deinit {
        if let monitor = self.eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}


private struct StarMapTrackpadPanZoomRepresentable: NSViewRepresentable {
    
    let onPan: (CGFloat, CGFloat) -> Void
    let onZoom: (CGFloat) -> Void
    let isBlockedByOverlay: Bool
    
    
    func makeNSView(context: Context) -> StarMapTrackpadEventMonitorNSView {
        let v = StarMapTrackpadEventMonitorNSView()
        v.onPan = self.onPan
        v.onZoom = self.onZoom
        v.isBlockedByOverlay = self.isBlockedByOverlay
        return v
    }
    
    
    func updateNSView(_ nsView: StarMapTrackpadEventMonitorNSView, context: Context) {
        nsView.onPan = self.onPan
        nsView.onZoom = self.onZoom
        nsView.isBlockedByOverlay = self.isBlockedByOverlay
    }
}


/// Pure deterministic lossless vector zoom metrics for Star-Map nodes & viewport projection.
/// Scaling layout geometry and typography natively instead of applying a layer `.scaleEffect`
/// ensures CoreText & CoreGraphics re-rasterize razor-sharp vectors at every zoom level (38%–240%).
nonisolated struct StarMapZoomMetrics: Equatable, Sendable {
    
    static let minZoom: CGFloat = 0.38
    static let maxZoom: CGFloat = 2.40
    
    let zoom: CGFloat
    
    init(zoom: CGFloat) {
        self.zoom = min(Self.maxZoom, max(Self.minZoom, zoom))
    }
    
    @inline(__always)
    func scaled(_ base: CGFloat) -> CGFloat {
        base * self.zoom
    }
    
    @inline(__always)
    func fontSize(_ base: CGFloat) -> CGFloat {
        self.zoom >= 0.6 ? max(11.0, base) : max(10.5, base)
    }
    
    @inline(__always)
    func strokeWidth(_ base: CGFloat) -> CGFloat {
        max(0.7, base * min(1.5, max(0.85, self.zoom)))
    }
    
    @inline(__always)
    static func screenPoint(
        world: CGPoint,
        viewportCenter: CGPoint,
        panOffset: CGSize,
        zoom: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: viewportCenter.x + panOffset.width + world.x * zoom,
            y: viewportCenter.y + panOffset.height + world.y * zoom
        )
    }
    
    /// Scales `panOffset` proportionally with zoom ratio so the world point at viewport center stays anchored.
    static func zoomAnchoredPan(oldPan: CGSize, oldZoom: CGFloat, newZoom: CGFloat) -> CGSize {
        guard oldZoom > 0.001 else { return oldPan }
        let ratio = newZoom / oldZoom
        return CGSize(width: oldPan.width * ratio, height: oldPan.height * ratio)
    }
}


/// Reusable, lossless vector-zoom, zero-overlap Structured Tree Star-Map canvas shared by Document Center & Weekly Report Center.

// MARK: - Fine-Grained SE-0395 Star-Map Camera Observation State

/// Isolates 120Hz `panOffset` and continuous `zoomScale` mutations from parent centers,
/// root layout/glow assembly, and the integer-quantized zoom percentage HUD leaf.
@MainActor @Observable final class StarMapCameraState {

    private static var cameraSpring: Animation {
        .spring(response: 0.38, dampingFraction: 0.9)
    }

    var panOffset: CGSize = .zero
    var zoomScale: CGFloat = 1.0 {
        didSet {
            let pct = Int((self.zoomScale * 100).rounded())
            if self.quantizedZoomPercent != pct {
                self.quantizedZoomPercent = pct
            }
        }
    }
    private(set) var quantizedZoomPercent: Int = 100

    @ObservationIgnored var dragStartPan: CGSize?
    @ObservationIgnored var pinchBaseZoom: CGFloat?
    @ObservationIgnored var pinchBasePan: CGSize?
    @ObservationIgnored var hasAutoFitted: Bool = false
    @ObservationIgnored var lastReportedQuantizedAnchor: CGRect?


    func applyZoom(to rawNext: CGFloat, animated: Bool) {
        let next = min(StarMapZoomMetrics.maxZoom, max(StarMapZoomMetrics.minZoom, rawNext))
        guard abs(next - self.zoomScale) > 0.001 else { return }
        let nextPan = StarMapZoomMetrics.zoomAnchoredPan(
            oldPan: self.panOffset,
            oldZoom: self.zoomScale,
            newZoom: next
        )
        if animated {
            withAnimation(Self.cameraSpring) {
                self.zoomScale = next
                self.panOffset = nextPan
            }
        } else {
            self.zoomScale = next
            self.panOffset = nextPan
        }
    }


    func fitViewport(bounds: CGRect, size: CGSize, animated: Bool) {
        let usableW = max(240, size.width - 96)
        let usableH = max(200, size.height - 156)
        let fitX = usableW / max(240, bounds.width)
        let fitY = usableH / max(180, bounds.height)
        let targetZoom = min(1.02, max(0.42, min(fitX, fitY)))
        let targetPan = CGSize(
            width: -bounds.midX * targetZoom,
            height: -bounds.midY * targetZoom
        )
        if animated {
            withAnimation(Self.cameraSpring) {
                self.zoomScale = targetZoom
                self.panOffset = targetPan
            }
        } else {
            self.zoomScale = targetZoom
            self.panOffset = targetPan
        }
    }


    func centerOnLeaf(_ worldPoint: CGPoint) {
        let targetZoom: CGFloat = max(self.zoomScale, 1.0)
        withAnimation(Self.cameraSpring) {
            self.zoomScale = targetZoom
            self.panOffset = CGSize(
                width: -worldPoint.x * targetZoom * 0.72,
                height: -worldPoint.y * targetZoom * 0.72
            )
        }
    }


    func focusCluster(_ worldPoint: CGPoint) {
        let targetZoom: CGFloat = max(self.zoomScale, 0.92)
        withAnimation(Self.cameraSpring) {
            self.zoomScale = targetZoom
            self.panOffset = CGSize(
                width: -worldPoint.x * targetZoom * 0.72,
                height: -worldPoint.y * targetZoom * 0.72
            )
        }
    }


    func reportSelectedLeafFrame(
        selectedLeafID: String?,
        layout: StarMapLayoutEngine.LayoutResult,
        viewportCenter: CGPoint,
        isBlockedByOverlay: Bool,
        callback: ((CGRect?) -> Void)?
    ) {
        guard let callback, !isBlockedByOverlay else { return }
        guard let selID = selectedLeafID, let lPos = layout.leafPositionsByID[selID] else {
            if self.lastReportedQuantizedAnchor != nil {
                self.lastReportedQuantizedAnchor = nil
                callback(nil)
            }
            return
        }
        let metrics = StarMapZoomMetrics(zoom: self.zoomScale)
        let center = StarMapZoomMetrics.screenPoint(
            world: lPos.worldPoint,
            viewportCenter: viewportCenter,
            panOffset: self.panOffset,
            zoom: self.zoomScale
        )
        let w = metrics.scaled(StarMapLayoutEngine.leafFootprint.width - 8)
        let h = metrics.scaled(StarMapLayoutEngine.leafFootprint.height - 6)
        let quantized = CGRect(
            x: (center.x - w * 0.5).rounded(),
            y: (center.y - h * 0.5).rounded(),
            width: w.rounded(),
            height: h.rounded()
        )
        guard quantized != self.lastReportedQuantizedAnchor else { return }
        self.lastReportedQuantizedAnchor = quantized
        callback(quantized)
    }
}


/// Reusable, lossless vector-zoom, zero-overlap Structured Tree Star-Map canvas shared by Document Center & Weekly Report Center.
struct ConstellationStarMapView<ClusterMenu: View, LeafMenu: View>: View {

    let hubTitle: String
    let hubSubtitle: String
    let clusters: [StarMapClusterNode]
    let relations: [StarMapRelationEdge]
    let selectedLeafID: String?
    let multiSelectedLeafIDs: Set<String>
    let focusedClusterID: String?
    let searchQuery: String
    let panRequestToken: Int
    let fitRequestToken: Int
    let isOverlayBlockingInteraction: Bool
    let layoutStyle: StarMapLayoutStyle
    let onSelectedLeafFrameChange: ((CGRect?) -> Void)?
    let onSelectLeaf: (String) -> Void
    let onCommandSelectLeaf: ((String) -> Void)?
    let onDoubleClickLeaf: (String) -> Void
    let onToggleCluster: (String) -> Void
    @ViewBuilder let clusterContextMenu: (StarMapClusterNode) -> ClusterMenu
    @ViewBuilder let leafContextMenu: (StarMapLeafNode) -> LeafMenu

    init(
        hubTitle: String,
        hubSubtitle: String,
        clusters: [StarMapClusterNode],
        relations: [StarMapRelationEdge] = [],
        selectedLeafID: String?,
        multiSelectedLeafIDs: Set<String> = [],
        focusedClusterID: String?,
        searchQuery: String,
        panRequestToken: Int = 0,
        fitRequestToken: Int = 0,
        isOverlayBlockingInteraction: Bool = false,
        layoutStyle: StarMapLayoutStyle = .timeline,
        onSelectedLeafFrameChange: ((CGRect?) -> Void)? = nil,
        onSelectLeaf: @escaping (String) -> Void,
        onCommandSelectLeaf: ((String) -> Void)? = nil,
        onDoubleClickLeaf: @escaping (String) -> Void,
        onToggleCluster: @escaping (String) -> Void,
        @ViewBuilder clusterContextMenu: @escaping (StarMapClusterNode) -> ClusterMenu,
        @ViewBuilder leafContextMenu: @escaping (StarMapLeafNode) -> LeafMenu
    ) {
        self.hubTitle = hubTitle
        self.hubSubtitle = hubSubtitle
        self.clusters = clusters
        self.relations = relations
        self.selectedLeafID = selectedLeafID
        self.multiSelectedLeafIDs = multiSelectedLeafIDs
        self.focusedClusterID = focusedClusterID
        self.searchQuery = searchQuery
        self.panRequestToken = panRequestToken
        self.fitRequestToken = fitRequestToken
        self.isOverlayBlockingInteraction = isOverlayBlockingInteraction
        self.layoutStyle = layoutStyle
        self.onSelectedLeafFrameChange = onSelectedLeafFrameChange
        self.onSelectLeaf = onSelectLeaf
        self.onCommandSelectLeaf = onCommandSelectLeaf
        self.onDoubleClickLeaf = onDoubleClickLeaf
        self.onToggleCluster = onToggleCluster
        self.clusterContextMenu = clusterContextMenu
        self.leafContextMenu = leafContextMenu
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var camera = StarMapCameraState()
    @State private var cachedClustersSnapshot: [StarMapClusterNode] = []
    @State private var cachedLayoutStyle: StarMapLayoutStyle = .timeline
    @State private var cachedLayout = StarMapLayoutEngine.LayoutResult(
        clusters: [],
        leaves: [],
        bounds: CGRect(x: -180, y: -140, width: 360, height: 280)
    )
    @State private var cachedClusterMap: [String: StarMapClusterNode] = [:]
    @State private var cachedLeafMap: [String: StarMapLeafNode] = [:]


    private static func buildNodeMaps(for clusters: [StarMapClusterNode]) -> (
        clusterMap: [String: StarMapClusterNode],
        leafMap: [String: StarMapLeafNode]
    ) {
        var cMap: [String: StarMapClusterNode] = [:]
        cMap.reserveCapacity(clusters.count)
        var lMap: [String: StarMapLeafNode] = [:]
        for c in clusters {
            cMap[c.id] = c
            for l in c.leaves.prefix(40) {
                lMap[l.id] = l
            }
        }
        return (cMap, lMap)
    }


    private static func hasSameLayoutInputs(
        _ previous: [StarMapClusterNode],
        _ current: [StarMapClusterNode],
        previousStyle: StarMapLayoutStyle,
        currentStyle: StarMapLayoutStyle
    ) -> Bool {
        previousStyle == currentStyle
            && previous.contains(where: { $0.timelineLabel != nil }) == current.contains(where: { $0.timelineLabel != nil })
            && previous.elementsEqual(current) { previous, current in
                previous.id == current.id && previous.isCollapsed == current.isCollapsed
                    && (current.isCollapsed || previous.leaves.prefix(40).elementsEqual(current.leaves.prefix(40)) { $0.id == $1.id })
            }
    }


    var body: some View {
        let isDark = (self.colorScheme == .dark)
        let tokens = DashPalette.editorialTokens(isDark: isDark)
        let reuseCached = (self.cachedClustersSnapshot == self.clusters
            || Self.hasSameLayoutInputs(self.cachedClustersSnapshot, self.clusters, previousStyle: self.cachedLayoutStyle, currentStyle: self.layoutStyle))
        let layout = reuseCached ? self.cachedLayout : ConstellationStarMapModule.computeLayout(clusters: self.clusters, style: self.layoutStyle)
        let maps: (clusterMap: [String: StarMapClusterNode], leafMap: [String: StarMapLeafNode]) = (self.cachedClustersSnapshot == self.clusters && !self.cachedClusterMap.isEmpty)
            ? (self.cachedClusterMap, self.cachedLeafMap)
            : Self.buildNodeMaps(for: self.clusters)
        let clusterGlows: [StarMapClusterGlow] = layout.clusters.compactMap { cPos in
            guard let cluster = maps.clusterMap[cPos.id] else { return nil }
            return StarMapClusterGlow(id: cPos.id, worldPoint: cPos.worldPoint, color: cluster.accent)
        }

        GeometryReader { geo in
            let viewportCenter = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5 + 8)
            ZStack {
                StarMapTrackpadPanZoomRepresentable(
                    onPan: { dx, dy in
                        self.camera.panOffset.width += dx
                        self.camera.panOffset.height += dy
                    },
                    onZoom: { factor in
                        self.camera.applyZoom(to: self.camera.zoomScale * factor, animated: false)
                    },
                    isBlockedByOverlay: self.isOverlayBlockingInteraction
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                StarMapCameraCanvasStageLeaf(
                    camera: self.camera,
                    hubTitle: self.hubTitle,
                    hubSubtitle: self.hubSubtitle,
                    clusters: self.clusters,
                    relations: self.relations,
                    layout: layout,
                    clusterMap: maps.clusterMap,
                    leafMap: maps.leafMap,
                    clusterGlows: clusterGlows,
                    selectedLeafID: self.selectedLeafID,
                    multiSelectedLeafIDs: self.multiSelectedLeafIDs,
                    focusedClusterID: self.focusedClusterID,
                    isOverlayBlockingInteraction: self.isOverlayBlockingInteraction,
                    isDark: isDark,
                    tokens: tokens,
                    viewportSize: geo.size,
                    viewportCenter: viewportCenter,
                    onSelectedLeafFrameChange: self.onSelectedLeafFrameChange,
                    onSelectLeaf: self.onSelectLeaf,
                    onCommandSelectLeaf: self.onCommandSelectLeaf,
                    onDoubleClickLeaf: self.onDoubleClickLeaf,
                    onToggleCluster: self.onToggleCluster,
                    clusterContextMenu: self.clusterContextMenu,
                    leafContextMenu: self.leafContextMenu
                )

                StarMapZoomHUDLeaf(
                    camera: self.camera,
                    layoutBounds: layout.bounds,
                    viewportSize: geo.size,
                    tokens: tokens
                )
            }
            .contentShape(Rectangle())
            .gesture(self.canvasDragPanGesture)
            .simultaneousGesture(self.canvasPinchZoomGesture)
            .onAppear {
                self.handleStageAppear(layout: layout, maps: maps, size: geo.size, viewportCenter: viewportCenter)
            }
            .onChange(of: self.clusters) { _, nextClusters in
                self.refreshCachedStageMaps(for: nextClusters, viewportCenter: viewportCenter)
            }
            .onChange(of: self.layoutStyle) { _, nextStyle in
                self.applyStageStyleChange(nextStyle, size: geo.size, viewportCenter: viewportCenter)
            }
            .onChange(of: self.selectedLeafID) { _, _ in
                self.camera.reportSelectedLeafFrame(
                    selectedLeafID: self.selectedLeafID,
                    layout: layout,
                    viewportCenter: viewportCenter,
                    isBlockedByOverlay: self.isOverlayBlockingInteraction,
                    callback: self.onSelectedLeafFrameChange
                )
            }
            .onChange(of: geo.size) { _, newSize in
                self.handleViewportResize(newSize, layout: layout)
            }
            .onChange(of: self.searchQuery) { _, _ in
                self.camera.fitViewport(bounds: layout.bounds, size: geo.size, animated: true)
            }
            .onChange(of: self.panRequestToken) { _, _ in
                self.centerOnSelectedLeaf(layout: layout, size: geo.size)
            }
            .onChange(of: self.fitRequestToken) { _, _ in
                self.refitStageViewport(size: geo.size)
            }
            .onChange(of: self.focusedClusterID) { _, nextCID in
                self.focusClusterOrFit(nextCID, layout: layout, size: geo.size)
            }
        }
    }


    private func refreshCachedStageMaps(for nextClusters: [StarMapClusterNode], viewportCenter: CGPoint) {
        let nextMaps = Self.buildNodeMaps(for: nextClusters)
        self.cachedLayout = ConstellationStarMapModule.computeLayout(clusters: nextClusters, style: self.layoutStyle)
        self.cachedLayoutStyle = self.layoutStyle
        self.cachedClustersSnapshot = nextClusters
        self.cachedClusterMap = nextMaps.clusterMap
        self.cachedLeafMap = nextMaps.leafMap
        self.camera.reportSelectedLeafFrame(
            selectedLeafID: self.selectedLeafID,
            layout: self.cachedLayout,
            viewportCenter: viewportCenter,
            isBlockedByOverlay: self.isOverlayBlockingInteraction,
            callback: self.onSelectedLeafFrameChange
        )
    }


    private func applyStageStyleChange(_ nextStyle: StarMapLayoutStyle, size: CGSize, viewportCenter: CGPoint) {
        let freshLayout = ConstellationStarMapModule.computeLayout(clusters: self.clusters, style: nextStyle)
        self.cachedLayout = freshLayout
        self.cachedLayoutStyle = nextStyle
        if size.width > 100 {
            self.camera.fitViewport(bounds: freshLayout.bounds, size: size, animated: true)
        }
        self.camera.reportSelectedLeafFrame(
            selectedLeafID: self.selectedLeafID,
            layout: freshLayout,
            viewportCenter: viewportCenter,
            isBlockedByOverlay: self.isOverlayBlockingInteraction,
            callback: self.onSelectedLeafFrameChange
        )
    }


    private func handleViewportResize(_ newSize: CGSize, layout: StarMapLayoutEngine.LayoutResult) {
        if !self.camera.hasAutoFitted && newSize.width > 100 {
            self.camera.hasAutoFitted = true
            self.camera.fitViewport(bounds: layout.bounds, size: newSize, animated: false)
        }
        let nextCenter = CGPoint(x: newSize.width * 0.5, y: newSize.height * 0.5 + 8)
        self.camera.reportSelectedLeafFrame(
            selectedLeafID: self.selectedLeafID,
            layout: layout,
            viewportCenter: nextCenter,
            isBlockedByOverlay: self.isOverlayBlockingInteraction,
            callback: self.onSelectedLeafFrameChange
        )
    }


    private var canvasDragPanGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if self.camera.dragStartPan == nil {
                    self.camera.dragStartPan = self.camera.panOffset
                }
                if let base = self.camera.dragStartPan {
                    self.camera.panOffset = CGSize(
                        width: base.width + value.translation.width,
                        height: base.height + value.translation.height
                    )
                }
            }
            .onEnded { _ in
                self.camera.dragStartPan = nil
            }
    }


    private var canvasPinchZoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if self.camera.pinchBaseZoom == nil {
                    self.camera.pinchBaseZoom = self.camera.zoomScale
                    self.camera.pinchBasePan = self.camera.panOffset
                }
                if let base = self.camera.pinchBaseZoom, let basePan = self.camera.pinchBasePan {
                    let next = min(StarMapZoomMetrics.maxZoom, max(StarMapZoomMetrics.minZoom, base * value))
                    self.camera.panOffset = StarMapZoomMetrics.zoomAnchoredPan(oldPan: basePan, oldZoom: base, newZoom: next)
                    self.camera.zoomScale = next
                }
            }
            .onEnded { _ in
                self.camera.pinchBaseZoom = nil
                self.camera.pinchBasePan = nil
            }
    }


    private func handleStageAppear(
        layout: StarMapLayoutEngine.LayoutResult,
        maps: (clusterMap: [String: StarMapClusterNode], leafMap: [String: StarMapLeafNode]),
        size: CGSize,
        viewportCenter: CGPoint
    ) {
        self.cachedLayout = layout
        self.cachedLayoutStyle = self.layoutStyle
        self.cachedClustersSnapshot = self.clusters
        self.cachedClusterMap = maps.clusterMap
        self.cachedLeafMap = maps.leafMap
        if !self.camera.hasAutoFitted && size.width > 100 {
            self.camera.hasAutoFitted = true
            self.camera.fitViewport(bounds: layout.bounds, size: size, animated: false)
        }
        self.camera.reportSelectedLeafFrame(
            selectedLeafID: self.selectedLeafID,
            layout: layout,
            viewportCenter: viewportCenter,
            isBlockedByOverlay: self.isOverlayBlockingInteraction,
            callback: self.onSelectedLeafFrameChange
        )
    }


    private func centerOnSelectedLeaf(layout: StarMapLayoutEngine.LayoutResult, size: CGSize) {
        guard let selectedLeafID = self.selectedLeafID, size.width > 100,
              let lPos = layout.leaves.first(where: { $0.id == selectedLeafID })
        else { return }
        self.camera.centerOnLeaf(lPos.worldPoint)
    }


    private func refitStageViewport(size: CGSize) {
        guard size.width > 100 else { return }
        let freshLayout = ConstellationStarMapModule.computeLayout(clusters: self.clusters, style: self.layoutStyle)
        let freshMaps = Self.buildNodeMaps(for: self.clusters)
        self.cachedLayout = freshLayout
        self.cachedLayoutStyle = self.layoutStyle
        self.cachedClustersSnapshot = self.clusters
        self.cachedClusterMap = freshMaps.clusterMap
        self.cachedLeafMap = freshMaps.leafMap
        self.camera.fitViewport(bounds: freshLayout.bounds, size: size, animated: true)
    }


    private func focusClusterOrFit(_ nextCID: String?, layout: StarMapLayoutEngine.LayoutResult, size: CGSize) {
        guard size.width > 100 else { return }
        if let nextCID, let cPos = layout.clusters.first(where: { $0.id == nextCID }) {
            self.camera.focusCluster(cPos.worldPoint)
        } else {
            self.camera.fitViewport(bounds: layout.bounds, size: size, animated: true)
        }
    }
}


/// Leaf view that exclusively observes 120Hz `camera.panOffset` and `camera.zoomScale` during pan/pinch.
private struct StarMapCameraCanvasStageLeaf<ClusterMenu: View, LeafMenu: View>: View {

    let camera: StarMapCameraState
    let hubTitle: String
    let hubSubtitle: String
    let clusters: [StarMapClusterNode]
    let relations: [StarMapRelationEdge]
    let layout: StarMapLayoutEngine.LayoutResult
    let clusterMap: [String: StarMapClusterNode]
    let leafMap: [String: StarMapLeafNode]
    let clusterGlows: [StarMapClusterGlow]
    let selectedLeafID: String?
    let multiSelectedLeafIDs: Set<String>
    let focusedClusterID: String?
    let isOverlayBlockingInteraction: Bool
    let isDark: Bool
    let tokens: StudioColorTokens
    let viewportSize: CGSize
    let viewportCenter: CGPoint
    let onSelectedLeafFrameChange: ((CGRect?) -> Void)?
    let onSelectLeaf: (String) -> Void
    let onCommandSelectLeaf: ((String) -> Void)?
    let onDoubleClickLeaf: (String) -> Void
    let onToggleCluster: (String) -> Void
    let clusterContextMenu: (StarMapClusterNode) -> ClusterMenu
    let leafContextMenu: (StarMapLeafNode) -> LeafMenu

    var body: some View {
        let pan = self.camera.panOffset
        let zoom = self.camera.zoomScale

        ZStack {
            StarMapStarfieldBackdrop(
                canvasColor: self.tokens.canvasTop,
                accentColor: self.tokens.accent,
                isDark: self.isDark,
                viewportCenter: self.viewportCenter,
                panOffset: pan,
                zoomScale: zoom,
                clusterGlows: self.clusterGlows
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            StarMapViewportConnectorsCanvas(
                clusters: self.clusters,
                relations: self.relations,
                layout: self.layout,
                clusterMap: self.clusterMap,
                leafMap: self.leafMap,
                selectedLeafID: self.selectedLeafID,
                focusedClusterID: self.focusedClusterID,
                viewportCenter: self.viewportCenter,
                panOffset: pan,
                zoomScale: zoom,
                tokens: self.tokens
            )
            .allowsHitTesting(false)

            StarMapWorldStageView(
                hubTitle: self.hubTitle,
                hubSubtitle: self.hubSubtitle,
                clusters: self.clusters,
                relations: self.relations,
                layout: self.layout,
                clusterMap: self.clusterMap,
                leafMap: self.leafMap,
                selectedLeafID: self.selectedLeafID,
                multiSelectedLeafIDs: self.multiSelectedLeafIDs,
                focusedClusterID: self.focusedClusterID,
                isDark: self.isDark,
                tokens: self.tokens,
                viewportSize: self.viewportSize,
                viewportCenter: self.viewportCenter,
                panOffset: pan,
                zoomScale: zoom,
                onSelectLeaf: self.onSelectLeaf,
                onCommandSelectLeaf: self.onCommandSelectLeaf,
                onDoubleClickLeaf: self.onDoubleClickLeaf,
                onToggleCluster: self.onToggleCluster,
                clusterContextMenu: self.clusterContextMenu,
                leafContextMenu: self.leafContextMenu
            )
            .equatable()
            .frame(width: self.viewportSize.width, height: self.viewportSize.height)
        }
        .onChange(of: pan) { _, _ in
            self.camera.reportSelectedLeafFrame(
                selectedLeafID: self.selectedLeafID,
                layout: self.layout,
                viewportCenter: self.viewportCenter,
                isBlockedByOverlay: self.isOverlayBlockingInteraction,
                callback: self.onSelectedLeafFrameChange
            )
        }
        .onChange(of: zoom) { _, _ in
            self.camera.reportSelectedLeafFrame(
                selectedLeafID: self.selectedLeafID,
                layout: self.layout,
                viewportCenter: self.viewportCenter,
                isBlockedByOverlay: self.isOverlayBlockingInteraction,
                callback: self.onSelectedLeafFrameChange
            )
        }
    }
}


/// Leaf HUD that observes ONLY `camera.quantizedZoomPercent`, staying completely inert during 120Hz panning.
private struct StarMapZoomHUDLeaf: View {

    let camera: StarMapCameraState
    let layoutBounds: CGRect
    let viewportSize: CGSize
    let tokens: StudioColorTokens

    var body: some View {
        let zoomPct = self.camera.quantizedZoomPercent
        VStack {
            Spacer()
            HStack {
                Spacer()
                HStack(spacing: 2) {
                    Button {
                        self.camera.applyZoom(to: self.camera.zoomScale - 0.15, animated: true)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)

                    Button {
                        self.camera.fitViewport(bounds: self.layoutBounds, size: self.viewportSize, animated: true)
                    } label: {
                        Text("\(zoomPct)%")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced).monospacedDigit())
                            .frame(minWidth: 42, minHeight: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)

                    Button {
                        self.camera.applyZoom(to: self.camera.zoomScale + 0.15, animated: true)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)

                    Rectangle()
                        .fill(self.tokens.hairline)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 2)

                    Button {
                        self.camera.fitViewport(bounds: self.layoutBounds, size: self.viewportSize, animated: true)
                    } label: {
                        Image(systemName: "scope")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help("回到全景")
                }
                .foregroundStyle(self.tokens.primaryInk.opacity(0.76))
                .padding(.horizontal, 4)
                .background(self.tokens.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(self.tokens.hairlineStrong, lineWidth: 0.75)
                )
                .padding(16)
            }
        }
    }
}

private struct StarMapClusterGlow: Identifiable, Equatable {
    let id: String
    let worldPoint: CGPoint
    let color: Color
}


/// Viewport-sized Animatable Canvas drawing orbital curves, timeline spine buses, far-zoom leaf dots, and focused relation arcs.
private struct StarMapViewportConnectorsCanvas: View, Animatable {
    
    let clusters: [StarMapClusterNode]
    let relations: [StarMapRelationEdge]
    let layout: StarMapLayoutEngine.LayoutResult
    let clusterMap: [String: StarMapClusterNode]
    let leafMap: [String: StarMapLeafNode]
    let selectedLeafID: String?
    let focusedClusterID: String?
    let viewportCenter: CGPoint
    var panOffset: CGSize
    var zoomScale: CGFloat
    let tokens: StudioColorTokens
    
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(self.zoomScale, AnimatablePair(self.panOffset.width, self.panOffset.height)) }
        set {
            self.zoomScale = newValue.first
            self.panOffset = CGSize(width: newValue.second.first, height: newValue.second.second)
        }
    }
    
    @inline(__always)
    private func toScreen(_ worldPt: CGPoint) -> CGPoint {
        CGPoint(
            x: self.viewportCenter.x + self.panOffset.width + worldPt.x * self.zoomScale,
            y: self.viewportCenter.y + self.panOffset.height + worldPt.y * self.zoomScale
        )
    }
    
    
    var body: some View {
        let leafPosByID = self.layout.leafPositionsByID
        let selectedClusterID: String? = self.focusedClusterID
            ?? self.selectedLeafID.flatMap { leafPosByID[$0]?.clusterID }
        
        Canvas(opaque: false, rendersAsynchronously: true) { context, canvasSize in
            let z = self.zoomScale
            let metrics = StarMapZoomMetrics(zoom: z)
            let viewportBounds = CGRect(origin: .zero, size: canvasSize).insetBy(dx: -180 * z, dy: -180 * z)
            
            if self.layout.usesOrbitalLayout {
                self.drawOrbitalConnectors(
                    context: &context,
                    viewportBounds: viewportBounds,
                    selectedClusterID: selectedClusterID,
                    metrics: metrics
                )
            } else {
                self.drawTreeConnectors(
                    context: &context,
                    viewportBounds: viewportBounds,
                    selectedClusterID: selectedClusterID,
                    metrics: metrics
                )
            }
            
            if z < 0.60 {
                self.drawFarZoomLeafDots(context: &context, viewportBounds: viewportBounds)
            }
            
            self.drawSelectedRelationArcs(
                context: &context,
                leafPosByID: leafPosByID,
                metrics: metrics
            )
        }
    }
    
    
    private func drawOrbitalConnectors(
        context: inout GraphicsContext,
        viewportBounds: CGRect,
        selectedClusterID: String?,
        metrics: StarMapZoomMetrics
    ) {
        let hubScreen = self.toScreen(self.layout.hubPoint)
        for cPos in self.layout.clusters {
            let cScreen = self.toScreen(cPos.worldPoint)
            guard viewportBounds.contains(hubScreen) || viewportBounds.contains(cScreen) else { continue }
            let accent = self.clusterMap[cPos.id]?.accent ?? self.tokens.accent
            let isActive = (selectedClusterID == nil || selectedClusterID == cPos.id)
            let dx = cScreen.x - hubScreen.x
            let dy = cScreen.y - hubScreen.y
            let control = CGPoint(
                x: (hubScreen.x + cScreen.x) * 0.5 - dy * 0.18,
                y: (hubScreen.y + cScreen.y) * 0.5 + dx * 0.18
            )
            var path = Path()
            path.move(to: hubScreen)
            path.addQuadCurve(to: cScreen, control: control)
            context.stroke(
                path,
                with: .color(accent.opacity(isActive ? 0.36 : 0.14)),
                style: StrokeStyle(lineWidth: metrics.strokeWidth(0.9), lineCap: .round)
            )
        }
        
        for lPos in self.layout.leaves {
            let p0 = self.toScreen(lPos.parentPoint)
            let p1 = self.toScreen(lPos.worldPoint)
            guard viewportBounds.contains(p0) || viewportBounds.contains(p1) else { continue }
            let accent = self.clusterMap[lPos.clusterID]?.accent ?? self.tokens.accent
            let isSelected = (self.selectedLeafID == lPos.id)
            let isClusterActive = (selectedClusterID == nil || selectedClusterID == lPos.clusterID)
            let dx = p1.x - p0.x
            let dy = p1.y - p0.y
            let control = CGPoint(
                x: (p0.x + p1.x) * 0.5 - dy * 0.14,
                y: (p0.y + p1.y) * 0.5 + dx * 0.14
            )
            var curve = Path()
            curve.move(to: p0)
            curve.addQuadCurve(to: p1, control: control)
            context.stroke(
                curve,
                with: .color(accent.opacity(isSelected ? 0.85 : (isClusterActive ? 0.22 : 0.10))),
                style: StrokeStyle(lineWidth: isSelected ? 1.5 : 0.75, lineCap: .round)
            )
        }
    }
    
    
    private func drawTreeConnectors(
        context: inout GraphicsContext,
        viewportBounds: CGRect,
        selectedClusterID: String?,
        metrics: StarMapZoomMetrics
    ) {
        let z = self.zoomScale
        let hubHalfW: CGFloat = (StarMapLayoutEngine.hubFootprint.width - 12) * 0.5
        let hubHalfH: CGFloat = (StarMapLayoutEngine.hubFootprint.height - 14) * 0.5
        let milestoneHalfW: CGFloat = (StarMapLayoutEngine.milestoneFootprint.width - 6) * 0.5
        let clusterHalfW: CGFloat = (StarMapLayoutEngine.clusterFootprint.width - 8) * 0.5
        let leafHalfW: CGFloat = (StarMapLayoutEngine.leafFootprint.width - 8) * 0.5
        
        if self.layout.usesTimelineSpine, let lastCluster = self.layout.clusters.last {
            let spineStart = self.toScreen(CGPoint(x: 0, y: self.layout.hubPoint.y + hubHalfH))
            let spineEnd = self.toScreen(CGPoint(x: 0, y: lastCluster.worldPoint.y + 22))
            var spinePath = Path()
            spinePath.move(to: spineStart)
            spinePath.addLine(to: spineEnd)
            spinePath.move(to: CGPoint(x: spineEnd.x - 3.5 * z, y: spineEnd.y - 4 * z))
            spinePath.addLine(to: spineEnd)
            spinePath.addLine(to: CGPoint(x: spineEnd.x + 3.5 * z, y: spineEnd.y - 4 * z))
            context.stroke(
                spinePath,
                with: .color(self.tokens.primaryInk.opacity(0.20)),
                style: StrokeStyle(lineWidth: metrics.strokeWidth(1.35), lineCap: .round, lineJoin: .round)
            )
            for cPos in self.layout.clusters {
                let side: CGFloat = cPos.worldPoint.x >= 0 ? 1.0 : -1.0
                let p0 = self.toScreen(CGPoint(x: side * milestoneHalfW, y: cPos.worldPoint.y))
                let p1 = self.toScreen(CGPoint(x: cPos.worldPoint.x - side * clusterHalfW, y: cPos.worldPoint.y))
                guard viewportBounds.contains(p0) || viewportBounds.contains(p1) else { continue }
                let accent = self.clusterMap[cPos.id]?.accent ?? self.tokens.accent
                let isActive = (selectedClusterID == nil || selectedClusterID == cPos.id)
                var branch = Path()
                branch.move(to: p0)
                branch.addLine(to: p1)
                context.stroke(
                    branch,
                    with: .color(accent.opacity(isActive ? 0.56 : 0.20)),
                    style: StrokeStyle(lineWidth: metrics.strokeWidth((selectedClusterID == cPos.id) ? 1.75 : 1.2), lineCap: .round)
                )
            }
        } else {
            for cPos in self.layout.clusters {
                let side: CGFloat = cPos.worldPoint.x >= 0 ? 1.0 : -1.0
                let p0 = self.toScreen(CGPoint(x: self.layout.hubPoint.x + side * hubHalfW, y: self.layout.hubPoint.y))
                let p1 = self.toScreen(CGPoint(x: cPos.worldPoint.x - side * clusterHalfW, y: cPos.worldPoint.y))
                guard viewportBounds.contains(p0) || viewportBounds.contains(p1) else { continue }
                let accent = self.clusterMap[cPos.id]?.accent ?? self.tokens.accent
                let isActive = (selectedClusterID == nil || selectedClusterID == cPos.id)
                let midX = (p0.x + p1.x) * 0.5
                var trunk = Path()
                trunk.move(to: p0)
                trunk.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
                context.stroke(
                    trunk,
                    with: .color(accent.opacity(isActive ? 0.52 : 0.20)),
                    style: StrokeStyle(lineWidth: metrics.strokeWidth((selectedClusterID == cPos.id) ? 1.7 : 1.2), lineCap: .round)
                )
            }
        }
        
        for (key, colLeaves) in self.layout.leafColumns {
            let first = colLeaves[0]
            let colWorldX = first.worldPoint.x
            let side: CGFloat = colWorldX >= 0 ? 1.0 : -1.0
            let parentWorld = first.parentPoint
            let isSubcolumnContinuation = abs(parentWorld.x) > 350
            let parentOuterWorldX = parentWorld.x + side * (isSubcolumnContinuation ? leafHalfW : clusterHalfW)
            let leafInnerWorldX = colWorldX - side * leafHalfW
            let spineWorldX = (parentOuterWorldX + leafInnerWorldX) * 0.5
            let accent = self.clusterMap[key.clusterID]?.accent ?? self.tokens.accent
            let isClusterActive = (selectedClusterID == nil || selectedClusterID == key.clusterID)
            let parentOutScreen = self.toScreen(CGPoint(x: parentOuterWorldX, y: parentWorld.y))
            let spineScreenX = self.toScreen(CGPoint(x: spineWorldX, y: parentWorld.y)).x
            let leafInScreenX = self.toScreen(CGPoint(x: leafInnerWorldX, y: parentWorld.y)).x
            var minY = parentOutScreen.y
            var maxY = parentOutScreen.y
            for l in colLeaves {
                let sy = self.toScreen(l.worldPoint).y
                minY = min(minY, sy)
                maxY = max(maxY, sy)
            }
            let colBounds = CGRect(
                x: min(parentOutScreen.x, leafInScreenX) - 20 * z,
                y: minY - 20 * z,
                width: abs(leafInScreenX - parentOutScreen.x) + 40 * z,
                height: (maxY - minY) + 40 * z
            )
            guard viewportBounds.intersects(colBounds) else { continue }
            var bus = Path()
            bus.move(to: parentOutScreen)
            bus.addLine(to: CGPoint(x: spineScreenX, y: parentOutScreen.y))
            if maxY - minY > 0.5 {
                bus.move(to: CGPoint(x: spineScreenX, y: minY))
                bus.addLine(to: CGPoint(x: spineScreenX, y: maxY))
            }
            for l in colLeaves {
                let sy = self.toScreen(l.worldPoint).y
                bus.move(to: CGPoint(x: spineScreenX, y: sy))
                bus.addLine(to: CGPoint(x: leafInScreenX, y: sy))
            }
            context.stroke(
                bus,
                with: .color(accent.opacity(isClusterActive ? 0.36 : 0.14)),
                style: StrokeStyle(lineWidth: metrics.strokeWidth(1.15), lineCap: .round, lineJoin: .round)
            )
            if let selID = self.selectedLeafID, let selLeaf = colLeaves.first(where: { $0.id == selID }) {
                let selY = self.toScreen(selLeaf.worldPoint).y
                var highlight = Path()
                highlight.move(to: parentOutScreen)
                highlight.addLine(to: CGPoint(x: spineScreenX, y: parentOutScreen.y))
                highlight.addLine(to: CGPoint(x: spineScreenX, y: selY))
                highlight.addLine(to: CGPoint(x: leafInScreenX, y: selY))
                context.stroke(
                    highlight,
                    with: .color(accent.opacity(0.90)),
                    style: StrokeStyle(lineWidth: metrics.strokeWidth(1.85), lineCap: .round, lineJoin: .round)
                )
            }
        }
    }
    
    
    private func drawFarZoomLeafDots(context: inout GraphicsContext, viewportBounds: CGRect) {
        for lPos in self.layout.leaves {
            let pt = self.toScreen(lPos.worldPoint)
            guard viewportBounds.contains(pt) else { continue }
            let dotColor = self.leafMap[lPos.id]?.dotColor ?? self.tokens.accent
            let haloRect = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
            context.fill(Circle().path(in: haloRect), with: .color(dotColor.opacity(0.25)))
            let dotRect = CGRect(x: pt.x - 1.5, y: pt.y - 1.5, width: 3, height: 3)
            context.fill(Circle().path(in: dotRect), with: .color(dotColor.opacity(0.92)))
        }
    }
    
    
    private func drawSelectedRelationArcs(
        context: inout GraphicsContext,
        leafPosByID: [String: StarMapLayoutEngine.PositionedLeaf],
        metrics: StarMapZoomMetrics
    ) {
        guard let selID = self.selectedLeafID else { return }
        let z = self.zoomScale
        let leafHalfW: CGFloat = (StarMapLayoutEngine.leafFootprint.width - 8) * 0.5
        let incident = self.relations.filter { $0.sourceID == selID || $0.targetID == selID }.prefix(2)
        for edge in incident {
            guard let a = leafPosByID[edge.sourceID], let b = leafPosByID[edge.targetID] else { continue }
            let sideA: CGFloat = a.worldPoint.x >= 0 ? 1.0 : -1.0
            let sideB: CGFloat = b.worldPoint.x >= 0 ? 1.0 : -1.0
            var arc = Path()
            if sideA == sideB {
                let p0 = self.toScreen(CGPoint(x: a.worldPoint.x + sideA * leafHalfW, y: a.worldPoint.y))
                let p1 = self.toScreen(CGPoint(x: b.worldPoint.x + sideB * leafHalfW, y: b.worldPoint.y))
                let outerWorldX = sideA > 0
                    ? max(a.worldPoint.x, b.worldPoint.x) + leafHalfW
                    : min(a.worldPoint.x, b.worldPoint.x) - leafHalfW
                let bowOut = min(76, max(30, abs(b.worldPoint.y - a.worldPoint.y) * 0.22))
                let cX = self.toScreen(CGPoint(x: outerWorldX + sideA * bowOut, y: 0)).x
                arc.move(to: p0)
                arc.addCurve(to: p1, control1: CGPoint(x: cX, y: p0.y), control2: CGPoint(x: cX, y: p1.y))
            } else {
                let p0 = self.toScreen(CGPoint(x: a.worldPoint.x - sideA * leafHalfW, y: a.worldPoint.y))
                let p1 = self.toScreen(CGPoint(x: b.worldPoint.x - sideB * leafHalfW, y: b.worldPoint.y))
                let midX = (p0.x + p1.x) * 0.5
                arc.move(to: p0)
                arc.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
            }
            context.stroke(
                arc,
                with: .color(self.tokens.accent.opacity(0.42)),
                style: StrokeStyle(lineWidth: metrics.strokeWidth(1.15), lineCap: .round, dash: [4 * z, 4 * z])
            )
        }
    }
}


private struct StarMapWorldStageView<ClusterMenu: View, LeafMenu: View>: View, Equatable {
    
    let hubTitle: String
    let hubSubtitle: String
    let clusters: [StarMapClusterNode]
    let relations: [StarMapRelationEdge]
    let layout: StarMapLayoutEngine.LayoutResult
    let clusterMap: [String: StarMapClusterNode]
    let leafMap: [String: StarMapLeafNode]
    let selectedLeafID: String?
    let multiSelectedLeafIDs: Set<String>
    let focusedClusterID: String?
    let isDark: Bool
    let tokens: StudioColorTokens
    let viewportSize: CGSize
    let viewportCenter: CGPoint
    let panOffset: CGSize
    let zoomScale: CGFloat
    let onSelectLeaf: (String) -> Void
    let onCommandSelectLeaf: ((String) -> Void)?
    let onDoubleClickLeaf: (String) -> Void
    let onToggleCluster: (String) -> Void
    @ViewBuilder let clusterContextMenu: (StarMapClusterNode) -> ClusterMenu
    @ViewBuilder let leafContextMenu: (StarMapLeafNode) -> LeafMenu
    
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hubTitle == rhs.hubTitle
            && lhs.hubSubtitle == rhs.hubSubtitle
            && lhs.clusters == rhs.clusters
            && lhs.relations == rhs.relations
            && lhs.layout == rhs.layout
            && lhs.selectedLeafID == rhs.selectedLeafID
            && lhs.multiSelectedLeafIDs == rhs.multiSelectedLeafIDs
            && lhs.focusedClusterID == rhs.focusedClusterID
            && lhs.isDark == rhs.isDark
            && lhs.viewportSize == rhs.viewportSize
            && lhs.viewportCenter == rhs.viewportCenter
            && lhs.panOffset == rhs.panOffset
            && abs(lhs.zoomScale - rhs.zoomScale) < 0.0005
    }
    
    
    private func screenPosition(_ worldPt: CGPoint) -> CGPoint {
        StarMapZoomMetrics.screenPoint(
            world: worldPt,
            viewportCenter: self.viewportCenter,
            panOffset: self.panOffset,
            zoom: self.zoomScale
        )
    }
    
    
    var body: some View {
        let tokens = self.tokens
        let metrics = StarMapZoomMetrics(zoom: self.zoomScale)
        let cullRect = CGRect(origin: .zero, size: self.viewportSize)
            .insetBy(dx: -metrics.scaled(260), dy: -metrics.scaled(160))
        let relatedIDs: Set<String> = {
            guard let selID = self.selectedLeafID else { return [] }
            var ids = Set<String>()
            for edge in self.relations.filter({ $0.sourceID == selID || $0.targetID == selID }).prefix(2) {
                ids.insert(edge.sourceID == selID ? edge.targetID : edge.sourceID)
            }
            return ids
        }()
        let hubScreen = self.screenPosition(self.layout.hubPoint)
        let isFarZoom = self.zoomScale < 0.60
        let isCompactMidZoom = self.zoomScale >= 0.60 && self.zoomScale < 1.00
        
        ZStack {
            if cullRect.contains(hubScreen) {
                let hubCorner = metrics.scaled(12)
                VStack(spacing: 3) {
                    Text(self.hubTitle)
                        .font(.system(size: isFarZoom ? 12.5 : 13.5, weight: .semibold))
                        .foregroundStyle(tokens.primaryInk)
                        .lineLimit(1)
                    Text(self.hubSubtitle)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(tokens.primaryInk.opacity(0.55))
                        .lineLimit(1)
                }
                .frame(
                    width: max(124, metrics.scaled(StarMapLayoutEngine.hubFootprint.width - 12)),
                    height: max(46, metrics.scaled(StarMapLayoutEngine.hubFootprint.height - 14))
                )
                .background(tokens.card, in: RoundedRectangle(cornerRadius: max(10, hubCorner), style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: max(10, hubCorner), style: .continuous)
                        .strokeBorder(tokens.accent.opacity(0.55), lineWidth: metrics.strokeWidth(1.2))
                )
                .position(x: hubScreen.x, y: hubScreen.y)
            }
            
            if self.layout.usesTimelineSpine {
                ForEach(self.layout.clusters) { cPos in
                    let pt = self.screenPosition(CGPoint(x: 0, y: cPos.worldPoint.y))
                    if cullRect.contains(pt),
                       let cluster = self.clusterMap[cPos.id],
                       let timeLabel = cluster.timelineLabel
                    {
                        StarMapTimelineMilestoneView(
                            label: timeLabel,
                            accent: cluster.accent,
                            isFocused: self.focusedClusterID == cluster.id,
                            isDark: self.isDark,
                            zoomScale: self.zoomScale,
                            tokens: tokens,
                            onTap: { self.onToggleCluster(cluster.id) }
                        )
                        .equatable()
                        .position(x: pt.x, y: pt.y)
                    }
                }
            }
            
            ForEach(self.layout.clusters) { cPos in
                let pt = self.screenPosition(cPos.worldPoint)
                if cullRect.contains(pt), let cluster = self.clusterMap[cPos.id] {
                    StarMapClusterPillView(
                        cluster: cluster,
                        isFocused: self.focusedClusterID == cluster.id,
                        isDark: self.isDark,
                        zoomScale: self.zoomScale,
                        tokens: tokens,
                        onToggle: { self.onToggleCluster(cluster.id) }
                    )
                    .equatable()
                    .position(x: pt.x, y: pt.y)
                    .contextMenu {
                        self.clusterContextMenu(cluster)
                    }
                }
            }
            
            if !isFarZoom {
                ForEach(self.layout.leaves) { lPos in
                    let pt = self.screenPosition(lPos.worldPoint)
                    if cullRect.contains(pt), let leaf = self.leafMap[lPos.id] {
                        let isMultiSelected = self.multiSelectedLeafIDs.contains(leaf.id)
                        let isSelected = (self.selectedLeafID == leaf.id) || isMultiSelected
                        let isRelated = relatedIDs.contains(leaf.id)
                        let dimmed = (self.focusedClusterID != nil && self.focusedClusterID != leaf.clusterID && !isSelected && !isRelated)
                        
                        StarMapLeafCardView(
                            leaf: leaf,
                            tokens: tokens,
                            isSelected: isSelected,
                            isMultiSelected: isMultiSelected,
                            isRelated: isRelated,
                            dimmed: dimmed,
                            isDark: self.isDark,
                            isCompactLOD: isCompactMidZoom,
                            zoomScale: self.zoomScale
                        )
                        .equatable()
                        .position(x: pt.x, y: pt.y)
                        .pointerStyle(.link)
                        .onTapGesture(count: 2) {
                            self.onSelectLeaf(leaf.id)
                            self.onDoubleClickLeaf(leaf.id)
                        }
                        .onTapGesture(count: 1) {
                            if let onCommandSelect = self.onCommandSelectLeaf,
                               NSEvent.modifierFlags.contains(.command)
                            {
                                onCommandSelect(leaf.id)
                            } else {
                                self.onSelectLeaf(leaf.id)
                            }
                        }
                        .contextMenu {
                            self.leafContextMenu(leaf)
                        }
                    }
                }
            }
        }
        .clipped()
    }
}


private struct StarMapTimelineMilestoneView: View, Equatable {
    
    let label: String
    let accent: Color
    let isFocused: Bool
    let isDark: Bool
    let zoomScale: CGFloat
    let tokens: StudioColorTokens
    let onTap: () -> Void
    
    @State private var isHovered = false
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.label == rhs.label
            && lhs.accent == rhs.accent
            && lhs.isFocused == rhs.isFocused
            && lhs.isDark == rhs.isDark
            && abs(lhs.zoomScale - rhs.zoomScale) < 0.0005
    }
    
    var body: some View {
        let m = StarMapZoomMetrics(zoom: self.zoomScale)
        let strokeColor: Color = self.isFocused
            ? self.accent.opacity(0.75)
            : self.tokens.hairlineStrong
        Button(action: self.onTap) {
            HStack(spacing: m.scaled(4.5)) {
                Circle()
                    .fill(self.accent)
                    .frame(width: 5.5, height: 5.5)
                
                Text(self.label)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.isFocused ? self.accent : self.tokens.primaryInk.opacity(0.76))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(
                width: max(92, m.scaled(StarMapLayoutEngine.milestoneFootprint.width - 6)),
                height: max(22, m.scaled(StarMapLayoutEngine.milestoneFootprint.height - 2))
            )
            .background(self.isHovered ? self.tokens.insetHover : self.tokens.card, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        strokeColor,
                        lineWidth: m.strokeWidth((self.isFocused || self.isHovered) ? 1.2 : 0.75)
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
}


private struct StarMapClusterPillView: View, Equatable {
    
    let cluster: StarMapClusterNode
    let isFocused: Bool
    let isDark: Bool
    let zoomScale: CGFloat
    let tokens: StudioColorTokens
    let onToggle: () -> Void
    
    @State private var isHovered = false
    
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cluster == rhs.cluster
            && lhs.isFocused == rhs.isFocused
            && lhs.isDark == rhs.isDark
            && abs(lhs.zoomScale - rhs.zoomScale) < 0.0005
    }
    
    
    var body: some View {
        let m = StarMapZoomMetrics(zoom: self.zoomScale)
        let isFarZoom = self.zoomScale < 0.60
        let corner: CGFloat = isFarZoom ? 10 : max(10, m.scaled(10))
        let strokeColor: Color = self.isFocused
            ? self.cluster.accent.opacity(0.78)
            : self.tokens.hairlineStrong
        Button(action: self.onToggle) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(self.cluster.accent)
                    .frame(width: 3.5, height: 15)
                
                Text(self.cluster.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk)
                    .lineLimit(1)
                
                Spacer(minLength: 2)
                
                Text(self.cluster.countText)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.cluster.accent)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(self.cluster.accent.opacity(self.isDark ? 0.18 : 0.11), in: Capsule())
                
                if !isFarZoom {
                    Image(systemName: self.cluster.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
                }
            }
            .padding(.horizontal, 10)
            .frame(
                width: max(136, m.scaled(StarMapLayoutEngine.clusterFootprint.width - 8)),
                height: max(32, m.scaled(StarMapLayoutEngine.clusterFootprint.height - 8))
            )
            .background(self.isHovered ? self.tokens.insetHover : self.tokens.card, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        strokeColor,
                        lineWidth: m.strokeWidth((self.isFocused || self.isHovered) ? 1.3 : 0.85)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
}


private struct StarMapLeafCardView: View, Equatable {
    
    let leaf: StarMapLeafNode
    let tokens: StudioColorTokens
    let isSelected: Bool
    let isMultiSelected: Bool
    let isRelated: Bool
    let dimmed: Bool
    let isDark: Bool
    let isCompactLOD: Bool
    let zoomScale: CGFloat
    
    @State private var isHovered = false
    
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.leaf == rhs.leaf
            && lhs.isSelected == rhs.isSelected
            && lhs.isMultiSelected == rhs.isMultiSelected
            && lhs.isRelated == rhs.isRelated
            && lhs.dimmed == rhs.dimmed
            && lhs.isDark == rhs.isDark
            && lhs.isCompactLOD == rhs.isCompactLOD
            && abs(lhs.zoomScale - rhs.zoomScale) < 0.0005
    }
    
    
    var body: some View {
        let m = StarMapZoomMetrics(zoom: self.zoomScale)
        let corner: CGFloat = self.isCompactLOD ? 8 : 10
        let strokeColor: Color = {
            if self.isSelected {
                return self.leaf.dotColor.opacity(0.95)
            }
            if self.isRelated {
                return self.tokens.accent.opacity(0.68)
            }
            return self.isHovered ? self.tokens.hairlineStrong : self.tokens.hairline
        }()
        let cardWidth = self.isCompactLOD
            ? min(176, max(126, m.scaled(StarMapLayoutEngine.leafFootprint.width - 8)))
            : max(188, m.scaled(StarMapLayoutEngine.leafFootprint.width - 8))
        let cardHeight = self.isCompactLOD
            ? 32
            : max(50, m.scaled(StarMapLayoutEngine.leafFootprint.height - 6))
        
        VStack(alignment: .leading, spacing: 3.5) {
            HStack(spacing: 6) {
                if self.isMultiSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(self.tokens.accent)
                } else {
                    Circle()
                        .fill(self.isRelated ? self.tokens.accent : self.leaf.dotColor)
                        .frame(width: self.isSelected ? 7 : 6, height: self.isSelected ? 7 : 6)
                }
                
                Text(self.leaf.title)
                    .font(.system(size: self.isCompactLOD ? 11.5 : 12, weight: self.isSelected ? .semibold : .medium))
                    .foregroundStyle(self.tokens.primaryInk.opacity(self.isSelected ? 1.0 : 0.90))
                    .lineLimit(1)
                
                Spacer(minLength: 0)
            }
            
            if !self.isCompactLOD {
                HStack(spacing: 5) {
                    if let badge = self.leaf.statusBadge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(self.tokens.accentText)
                            .padding(.horizontal, 4.5)
                            .frame(height: 15)
                            .background(self.tokens.positivePillBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    if !self.leaf.metaLine.isEmpty {
                        Text(self.leaf.metaLine)
                            .font(.system(size: 10, weight: .regular, design: .rounded).monospacedDigit())
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.50))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, self.isCompactLOD ? 5 : 6)
        .frame(width: cardWidth, height: cardHeight, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(self.isHovered ? self.tokens.insetHover : self.tokens.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    strokeColor,
                    lineWidth: m.strokeWidth(self.isSelected ? 1.6 : (self.isRelated ? 1.2 : 0.85))
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .opacity(self.dimmed ? 0.45 : 1.0)
        .onHover { hovering in
            if hovering != self.isHovered {
                self.isHovered = hovering
            }
        }
    }
}


/// Animatable parallax starfield & nebula backdrop for the explorable star-map universe.
private struct StarMapStarfieldBackdrop: View, Animatable {
    
    struct SeedStar: Sendable {
        let x: CGFloat
        let y: CGFloat
        let radius: CGFloat
        let layer: Int
        let alpha: CGFloat
    }
    
    private static let seededStars: [SeedStar] = {
        var state: UInt64 = 0x5A17_9E37_79B9_7F4A
        func nextUnit() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let v = Double((state >> 32) & 0xFFFF_FFFF) / Double(UInt32.max)
            return CGFloat(v)
        }
        return (0..<220).map { i in
            let layer = i % 3
            let radius: CGFloat = layer == 0 ? 0.85 : (layer == 1 ? 1.15 : 1.55)
            let alpha: CGFloat = 0.28 + nextUnit() * 0.72
            return SeedStar(x: nextUnit(), y: nextUnit(), radius: radius, layer: layer, alpha: alpha)
        }
    }()
    
    let canvasColor: Color
    let accentColor: Color
    let isDark: Bool
    let viewportCenter: CGPoint
    var panOffset: CGSize
    var zoomScale: CGFloat
    let clusterGlows: [StarMapClusterGlow]
    
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(self.zoomScale, AnimatablePair(self.panOffset.width, self.panOffset.height)) }
        set {
            self.zoomScale = newValue.first
            self.panOffset = CGSize(width: newValue.second.first, height: newValue.second.second)
        }
    }
    
    var body: some View {
        ZStack {
            self.canvasColor
            
            Canvas(opaque: false, rendersAsynchronously: true) { context, size in
                guard size.width > 10, size.height > 10 else { return }
                let tile: CGFloat = 1024
                let parallaxFactors: [CGFloat] = [0.12, 0.30, 0.55]
                let maxStarOpacity: CGFloat = self.isDark ? 0.55 : 0.22
                let starBaseColor = self.isDark ? Color.white : self.accentColor
                
                for star in Self.seededStars {
                    let factor = parallaxFactors[star.layer]
                    let rawX = (star.x * tile + self.panOffset.width * factor).truncatingRemainder(dividingBy: tile)
                    let rawY = (star.y * tile + self.panOffset.height * factor).truncatingRemainder(dividingBy: tile)
                    let baseX = rawX < 0 ? rawX + tile : rawX
                    let baseY = rawY < 0 ? rawY + tile : rawY
                    let color = starBaseColor.opacity(star.alpha * maxStarOpacity)
                    
                    var y = baseY
                    while y < size.height {
                        var x = baseX
                        while x < size.width {
                            let rect = CGRect(x: x - star.radius, y: y - star.radius, width: star.radius * 2, height: star.radius * 2)
                            context.fill(Circle().path(in: rect), with: .color(color))
                            x += tile
                        }
                        y += tile
                    }
                }
                
                let nebulaOpacity: CGFloat = self.isDark ? 0.16 : 0.10
                let nebulaR = max(120, 190 * min(1.35, max(0.7, self.zoomScale)))
                for glow in self.clusterGlows {
                    let center = CGPoint(
                        x: self.viewportCenter.x + self.panOffset.width + glow.worldPoint.x * self.zoomScale,
                        y: self.viewportCenter.y + self.panOffset.height + glow.worldPoint.y * self.zoomScale
                    )
                    guard center.x > -nebulaR, center.x < size.width + nebulaR,
                          center.y > -nebulaR, center.y < size.height + nebulaR
                    else { continue }
                    let circleRect = CGRect(x: center.x - nebulaR, y: center.y - nebulaR, width: nebulaR * 2, height: nebulaR * 2)
                    context.fill(
                        Circle().path(in: circleRect),
                        with: .radialGradient(
                            Gradient(colors: [glow.color.opacity(nebulaOpacity), .clear]),
                            center: center,
                            startRadius: 8,
                            endRadius: nebulaR
                        )
                    )
                }
            }
            .drawingGroup()
        }
    }
}


// `StarMapQuickLookOverlay`, `StarMapQuickLookController`, and `StarMapQuickLookGeometry`
// live in `StarMapQuickLookOverlay.swift`.


// MARK: - Floating Search Results & Snippets HUD (Shared by Document Center & Weekly Report Center)

struct StarMapSearchField: View {
    
    let placeholder: String
    @Binding var text: String
    let hitCount: Int
    let showCount: Bool
    var isFocused: FocusState<Bool>.Binding
    let tokens: StudioColorTokens
    let onSubmit: () -> Void
    let onClear: () -> Void
    
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(self.isFocused.wrappedValue ? self.tokens.primaryInk : self.tokens.primaryInk.opacity(0.45))
            TextField(self.placeholder, text: self.$text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused(self.isFocused)
                .frame(minWidth: 180, maxWidth: 240)
                .onSubmit(self.onSubmit)
            if self.showCount {
                Text("\(self.hitCount) 篇")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.accentText)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(self.tokens.positivePillBg, in: Capsule())
            }
            if !self.text.isEmpty {
                Button(action: self.onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.42))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(self.isFocused.wrappedValue ? self.tokens.hairlineStrong : self.tokens.hairline, lineWidth: 0.85)
        )
    }
}


struct StarMapSearchResultsHUD: View {
    
    let hits: [StarMapSearchHit]
    let selectedID: String?
    let isCollapsed: Bool
    let tokens: StudioColorTokens
    let onToggleCollapse: () -> Void
    let onSelectHit: (String) -> Void
    let onPreviewHit: (String) -> Void
    let onOpenHit: (String) -> Void
    
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(self.tokens.accent)
                
                Text("全文匹配 · \(self.hits.count) 篇")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk)
                
                Spacer(minLength: 4)
                
                Button(action: self.onToggleCollapse) {
                    Image(systemName: self.isCollapsed ? "chevron.down" : "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.60))
                        .frame(width: 24, height: 24)
                        .background(self.tokens.inset, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            
            if !self.isCollapsed {
                Rectangle()
                    .fill(self.tokens.hairline)
                    .frame(height: 1)
                
                if self.hits.isEmpty {
                    Text("无匹配")
                        .font(.system(size: 11.5))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.55))
                        .padding(14)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 6) {
                            ForEach(self.hits) { hit in
                                let isSelected = (self.selectedID == hit.id)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(isSelected ? self.tokens.accent : self.tokens.primaryInk.opacity(0.32))
                                            .frame(width: 6, height: 6)
                                        
                                        Text(hit.title)
                                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(self.tokens.primaryInk)
                                            .fixedSize(horizontal: false, vertical: true)
                                        
                                        Spacer(minLength: 4)
                                        
                                        Text("命中 \(hit.totalHits) 处")
                                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(self.tokens.accentText)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(self.tokens.positivePillBg, in: Capsule())
                                        
                                        Button {
                                            self.onPreviewHit(hit.id)
                                        } label: {
                                            Image(systemName: "eye")
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(self.tokens.primaryInk.opacity(0.70))
                                                .frame(width: 22, height: 22)
                                                .background(self.tokens.inset, in: Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .pointerStyle(.link)
                                        .help("空格预览")
                                    }
                                    
                                    if let snippet = hit.snippet, !snippet.isEmpty {
                                        Text(snippet)
                                            .font(.system(size: 11))
                                            .foregroundStyle(self.tokens.primaryInk.opacity(0.68))
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    
                                    Text("\(hit.categoryLabel) · \(hit.metaLabel)")
                                        .font(.system(size: 10, design: .rounded).monospacedDigit())
                                        .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? self.tokens.accent.opacity(self.tokens.isDark ? 0.18 : 0.10) : self.tokens.inset)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isSelected ? self.tokens.accent.opacity(0.55) : Color.clear, lineWidth: 0.9)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .onTapGesture(count: 2) {
                                    self.onOpenHit(hit.id)
                                }
                                .onTapGesture(count: 1) {
                                    self.onSelectHit(hit.id)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 272)
                }
            }
        }
        .frame(width: 332)
        .background(self.tokens.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(self.tokens.hairlineStrong, lineWidth: 1)
        )
        .shadow(color: self.tokens.cardShadow, radius: 14, y: 6)
    }
}

