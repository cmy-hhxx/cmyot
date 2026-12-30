//
//  DocumentTriageSheet.swift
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

import SwiftUI

/// `<16ms` Local-First Mixed-Initiative Triage & Progressive Formalization Inspector:
/// - Left master column lists categorized proposals (语义命名 / 同主题汇编 / 主题归簇 / 清理空白碎片) with checkboxes.
/// - Right detail column renders an inspectable Before-vs-After Line Diff, Subordinate Direct Manipulation title field,
///   and Transclusion vs. Merged Document mode toggle.
struct DocumentTriageSheet: View {
    
    @Binding var plan: TriagePlan
    let tokens: StudioColorTokens
    let onCancel: () -> Void
    let onApply: () -> Void
    
    @State private var selectedProposalID: String?
    
    
    var body: some View {
        VStack(spacing: 0) {
            self.header
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            
            HStack(spacing: 0) {
                self.proposalListPane
                    .frame(width: 312)
                
                Rectangle().fill(self.tokens.hairline).frame(width: 1)
                
                self.diffInspectorPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            self.footer
        }
        .frame(width: 820, height: 540)
        .background(self.tokens.canvasBottom)
        .onAppear {
            if self.selectedProposalID == nil {
                self.selectedProposalID = self.plan.proposals.first?.id
            }
        }
    }
    
    
    private var header: some View {
        let latencyText = String(format: "%.1fms", self.plan.buildLatencyMs)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("整理分拣预览")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk)
                
                Text("已选 \(self.plan.includedCount)/\(self.plan.proposals.count) 项 · 本地索引 \(latencyText)")
                    .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.58))
            }
            
            Spacer(minLength: 8)
            
            if self.plan.isAIPolishing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("AI 润色标题中")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(self.tokens.accentText)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(self.tokens.positivePillBg, in: Capsule())
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 58)
        .background(self.tokens.canvasTop)
    }
    
    
    // MARK: Left Proposal Master List
    
    private var proposalListPane: some View {
        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(TriageProposalKind.allCases, id: \.rawValue) { kind in
                    let indices = self.plan.proposals.indices.filter { self.plan.proposals[$0].kind == kind }
                    if !indices.isEmpty {
                        self.proposalCategorySection(kind: kind, indices: indices)
                    }
                }
            }
            .padding(12)
        }
        .background(self.tokens.canvasTop)
    }
    
    
    private func proposalCategorySection(kind: TriageProposalKind, indices: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(kind.rawValue)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.60))
                
                Text("\(indices.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
                
                Spacer()
            }
            .padding(.horizontal, 4)
            
            ForEach(indices, id: \.self) { idx in
                let prop = self.plan.proposals[idx]
                let isSelected = (self.selectedProposalID ?? self.plan.proposals.first?.id) == prop.id
                self.proposalRow(index: idx, isSelected: isSelected)
            }
        }
    }
    
    
    private func proposalRow(index: Int, isSelected: Bool) -> some View {
        let prop = self.plan.proposals[index]
        let fill: Color = isSelected ? self.tokens.insetHover : self.tokens.card
        let border: Color = isSelected ? self.tokens.hairlineStrong : self.tokens.hairline
        
        return HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: self.$plan.proposals[index].isIncluded)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .padding(.top, 2)
            
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.rowTitleSummary(for: prop))
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(self.tokens.primaryInk)
                    .lineLimit(1)
                
                Text(prop.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(prop.kind == .trashEmptyStub ? .red.opacity(0.82) : self.tokens.primaryInk.opacity(0.56))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(prop.isIncluded ? 1.0 : 0.45)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(border, lineWidth: isSelected ? 0.9 : 0.65)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            self.selectedProposalID = prop.id
        }
        .pointerStyle(.link)
    }
    
    
    private static func rowTitleSummary(for prop: TriageProposal) -> String {
        switch prop.kind {
            case .formalizeTitle:
                "\(prop.currentTitle) → \(prop.proposedTitle)"
            case .assignTopic:
                "\(prop.currentTitle) · \(prop.proposedTopic)"
            case .transcludeHub:
                "\(prop.proposedTitle)（\(prop.sources.count) 篇）"
            case .trashEmptyStub:
                prop.currentTitle
        }
    }
    
    
    // MARK: Right Before-vs-After Diff & Direct Manipulation Inspector
    
    private var diffInspectorPane: some View {
        let activeIdx = self.plan.proposals.firstIndex {
            $0.id == (self.selectedProposalID ?? self.plan.proposals.first?.id)
        }
        
        return Group {
            if let idx = activeIdx {
                self.proposalDetailView(index: idx)
            } else {
                VStack {
                    Spacer()
                    Text("选择左侧条目查看变更对比")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
                    Spacer()
                }
            }
        }
    }
    
    
    private func proposalDetailView(index: Int) -> some View {
        let prop = self.plan.proposals[index]
        let diffRows = Self.buildDiffRows(for: prop)
        
        return VStack(alignment: .leading, spacing: 0) {
            self.proposalControlsHeader(index: index)
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            
            if !prop.sources.isEmpty && prop.kind == .transcludeHub {
                self.sourcesStrip(sources: prop.sources)
                Rectangle().fill(self.tokens.hairline).frame(height: 1)
            }
            
            DocumentLineDiffView(rows: diffRows, tokens: self.tokens)
        }
    }
    
    
    private func proposalControlsHeader(index: Int) -> some View {
        let prop = self.plan.proposals[index]
        return VStack(alignment: .leading, spacing: 8) {
            if prop.kind == .formalizeTitle || prop.kind == .transcludeHub {
                HStack(spacing: 8) {
                    Text("目标标题")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                    
                    TextField("标题", text: self.$plan.proposals[index].proposedTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            } else if prop.kind == .assignTopic {
                HStack(spacing: 8) {
                    Text("目标主题簇")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
                    
                    TextField("主题", text: self.$plan.proposals[index].proposedTopic)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            } else {
                Text("移入废纸篓（可随时在废纸篓或撤销栏一键恢复）")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.75))
            }
            
            if prop.kind == .transcludeHub {
                Picker("汇编方式", selection: self.$plan.proposals[index].rollupMode) {
                    ForEach(TopicRollupMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(self.tokens.canvasTop)
    }
    
    
    private func sourcesStrip(sources: [TriageSourceNoteRef]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("关联原稿 \(sources.count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.55))
                
                ForEach(sources) { src in
                    Text("\(src.effectiveTitle) · \(DocumentCenterState.compactChars(src.charCount))")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.78))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(self.tokens.inset, in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        }
        .background(self.tokens.canvasTop.opacity(0.5))
    }
    
    
    private static func buildDiffRows(for prop: TriageProposal) -> [LineDiffRow] {
        switch prop.kind {
            case .formalizeTitle:
                let beforeMeta = "标题: \(prop.currentTitle)\n\n\(prop.beforeContent)"
                let afterMeta = "标题: \(prop.proposedTitle)\n\n\(prop.beforeContent)"
                return LineDiffEngine.diff(before: beforeMeta, after: afterMeta, maxLines: 120)
            case .assignTopic:
                let beforeMeta = "文档: \(prop.currentTitle)\n主题簇: \(prop.currentTopic)\n\n\(prop.beforeContent)"
                let afterMeta = "文档: \(prop.currentTitle)\n主题簇: \(prop.proposedTopic)\n\n\(prop.beforeContent)"
                return LineDiffEngine.diff(before: beforeMeta, after: afterMeta, maxLines: 80)
            case .transcludeHub:
                return LineDiffEngine.diff(before: prop.beforeContent, after: prop.effectiveAfterContent, maxLines: 220)
            case .trashEmptyStub:
                return LineDiffEngine.diff(before: prop.beforeContent, after: "", maxLines: 80)
        }
    }
    
    
    private var footer: some View {
        HStack(spacing: 10) {
            DocumentCenterSecondaryButton(title: "全选", tokens: self.tokens) {
                for idx in self.plan.proposals.indices {
                    self.plan.proposals[idx].isIncluded = true
                }
            }
            
            DocumentCenterSecondaryButton(title: "全不选", tokens: self.tokens) {
                for idx in self.plan.proposals.indices {
                    self.plan.proposals[idx].isIncluded = false
                }
            }
            
            Spacer()
            
            DocumentCenterSecondaryButton(title: "取消", tokens: self.tokens, action: self.onCancel)
                .keyboardShortcut(.cancelAction)
            
            DocumentCenterPrimaryButton(
                title: "应用所选（\(self.plan.includedCount)）",
                tokens: self.tokens,
                isDisabled: self.plan.includedCount == 0,
                action: self.onApply
            )
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
        .background(self.tokens.canvasTop)
    }
}


// MARK: - Reusable Unified Before/After Line Diff View

struct DocumentLineDiffView: View {
    
    let rows: [LineDiffRow]
    let tokens: StudioColorTokens
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(self.rows) { row in
                    self.diffLine(row)
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(self.tokens.canvasBottom)
    }
    
    
    private func diffLine(_ row: LineDiffRow) -> some View {
        let marker: String = switch row.kind {
            case .unchanged: " "
            case .added: "+"
            case .removed: "-"
        }
        let lineNum = row.lineNumberAfter ?? row.lineNumberBefore ?? 0
        let rowBg: Color = switch row.kind {
            case .unchanged: Color.clear
            case .added: Color.green.opacity(0.11)
            case .removed: Color.red.opacity(0.11)
        }
        let ink: Color = switch row.kind {
            case .unchanged: self.tokens.primaryInk.opacity(0.76)
            case .added: self.tokens.primaryInk
            case .removed: self.tokens.primaryInk.opacity(0.68)
        }
        
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(lineNum)")
                .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
                .foregroundStyle(self.tokens.primaryInk.opacity(0.36))
                .frame(width: 28, alignment: .trailing)
            
            Text(marker)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundStyle(row.kind == .added ? .green : (row.kind == .removed ? .red : .clear))
                .frame(width: 10)
            
            Text(row.text.isEmpty ? " " : row.text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(rowBg)
    }
}
