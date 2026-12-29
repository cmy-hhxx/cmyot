//
//  DocumentCompactionPlanSheet.swift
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

/// Plan-Before-Apply confirmation sheet displaying the exact post-compaction Working Set
/// and allowing per-item inclusion toggles before any document or DB record is modified.
struct DocumentCompactionPlanSheet: View {
    
    @Binding var plan: CompactionPlan
    @Binding var maxCanonicalBudget: Int
    let isRecomputing: Bool
    let tokens: StudioColorTokens
    let onBudgetChanged: (Int) -> Void
    let onCancel: () -> Void
    let onApply: () -> Void
    
    private static let budgetOptions = [4, 5, 6, 8]
    
    
    var body: some View {
        VStack(spacing: 0) {
            self.header
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    if !self.plan.canonicalUpdates.isEmpty {
                        self.updatesSection
                    }
                    if !self.plan.newCanonicals.isEmpty {
                        self.createsSection
                    }
                    if !self.plan.directArchives.isEmpty {
                        self.archivesSection
                    }
                    if !self.plan.junkToTrash.isEmpty {
                        self.trashSection
                    }
                }
                .padding(18)
            }
            .opacity(self.isRecomputing ? 0.55 : 1.0)
            
            Rectangle().fill(self.tokens.hairline).frame(height: 1)
            self.footer
        }
        .frame(width: 620, height: 520)
        .background(self.tokens.canvasBottom)
    }
    
    
    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("收敛方案预览")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(self.tokens.primaryInk)
                
                Text("\(self.plan.initialInboxCount) 篇待整理 → 保留 \(self.plan.resultingCanonicalCount) 篇核心 · 归档 \(self.plan.resultingArchivedCount) 篇 · 清理 \(self.plan.resultingTrashCount) 篇")
                    .font(.system(size: 12, design: .rounded).monospacedDigit())
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
            }
            
            Spacer(minLength: 8)
            
            Menu {
                ForEach(Self.budgetOptions, id: \.self) { limit in
                    Button {
                        if limit != self.maxCanonicalBudget {
                            self.maxCanonicalBudget = limit
                            self.onBudgetChanged(limit)
                        }
                    } label: {
                        if limit == self.maxCanonicalBudget {
                            Label("核心上限 \(limit) 篇", systemImage: "checkmark")
                        } else {
                            Text("核心上限 \(limit) 篇")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("上限 \(self.maxCanonicalBudget) 篇")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(self.tokens.primaryInk.opacity(0.5))
                }
                .foregroundStyle(self.tokens.primaryInk.opacity(0.84))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(self.tokens.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .pointerStyle(.link)
        }
        .padding(.horizontal, 18)
        .frame(height: 62)
        .background(self.tokens.canvasTop)
    }
    
    
    private var updatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            self.sectionTitle("并入现有核心", count: self.plan.canonicalUpdates.count)
            ForEach(self.$plan.canonicalUpdates) { $item in
                self.planRow(isOn: $item.isIncluded) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.targetTitle)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(self.tokens.primaryInk)
                            Text("+\(item.absorbedSources.count) 篇")
                                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(self.tokens.accentText)
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                .background(self.tokens.positivePillBg, in: Capsule())
                        }
                        Text(item.absorbedSources.map(\.title).joined(separator: " · "))
                            .font(.system(size: 12))
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.60))
                            .lineLimit(2)
                    }
                }
            }
        }
    }
    
    
    private var createsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            self.sectionTitle("新建核心文档", count: self.plan.newCanonicals.count)
            ForEach(self.$plan.newCanonicals) { $item in
                self.planRow(isOn: $item.isIncluded) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.proposedTitle)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(self.tokens.primaryInk)
                            if item.absorbedSources.count > 1 {
                                Text("整合 \(item.absorbedSources.count) 篇")
                                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(self.tokens.accentText)
                                    .padding(.horizontal, 6)
                                    .frame(height: 18)
                                    .background(self.tokens.positivePillBg, in: Capsule())
                            }
                        }
                        if !item.digestSummary.isEmpty {
                            Text(item.digestSummary)
                                .font(.system(size: 12))
                                .foregroundStyle(self.tokens.primaryInk.opacity(0.64))
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
    }
    
    
    private var archivesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            self.sectionTitle("无损冷归档", count: self.plan.directArchives.count)
            ForEach(self.$plan.directArchives) { $item in
                self.planRow(isOn: $item.isIncluded) {
                    HStack(spacing: 8) {
                        Text(item.source.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.86))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(item.reason)
                            .font(.system(size: 11))
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.50))
                    }
                }
            }
        }
    }
    
    
    private var trashSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            self.sectionTitle("移入废纸篓", count: self.plan.junkToTrash.count)
            ForEach(self.$plan.junkToTrash) { $item in
                self.planRow(isOn: $item.isIncluded) {
                    HStack(spacing: 8) {
                        Text(item.source.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(self.tokens.primaryInk.opacity(0.80))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(item.reason)
                            .font(.system(size: 11))
                            .foregroundStyle(.red.opacity(0.80))
                    }
                }
            }
        }
    }
    
    
    private var footer: some View {
        HStack(spacing: 10) {
            if self.isRecomputing {
                ProgressView().controlSize(.small)
                Text("重新计算中…")
                    .font(.system(size: 12))
                    .foregroundStyle(self.tokens.primaryInk.opacity(0.58))
            }
            Spacer()
            Button("取消", action: self.onCancel)
                .keyboardShortcut(.cancelAction)
            
            Button("确认收敛（\(self.plan.includedActionCount)）", action: self.onApply)
                .buttonStyle(.borderedProminent)
                .disabled(self.plan.includedActionCount == 0 || self.isRecomputing)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(self.tokens.canvasTop)
    }
    
    
    private func sectionTitle(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(self.tokens.primaryInk.opacity(0.62))
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(self.tokens.primaryInk.opacity(0.45))
        }
    }
    
    
    private func planRow<Content: View>(
        isOn: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .padding(.top, 2)
            
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isOn.wrappedValue ? 1.0 : 0.45)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(self.tokens.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(self.tokens.hairline, lineWidth: 0.75)
        )
    }
}
