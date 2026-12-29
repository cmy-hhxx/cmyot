//
//  VirtualizedDocumentTableView.swift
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

/// High-scent row descriptor fed into `VirtualizedDocumentTableView` (100% precomputed, zero `content` scan).
struct VirtualizedDocumentRowModel: Identifiable, Equatable {
    let id: String
    let primaryTitle: String
    let originBadge: String
    let secondaryLine: String
    let topicTag: String
    let timeText: String
    let sizeOrHitText: String
    let isSearchHitCount: Bool
    let isDiskFile: Bool
    let isPinned: Bool
    let isArchived: Bool
    let isTrashed: Bool
    let isOpenNow: Bool
    let isDirty: Bool
    let isMissingOnDisk: Bool
}


/// Native AppKit `NSTableView` wrapper delivering:
/// - True cell recycling (**List Virtualization**) at fixed `54pt` row height (`O(1)` scroll layout).
/// - **`0ms` single-click selection** without double-click **Gesture Disambiguation Delay**.
/// - Native `doubleAction` open, `↑`/`↓`/`Return` keyboard navigation, and per-row context menu.
struct VirtualizedDocumentTableView: NSViewRepresentable {
    
    let rows: [VirtualizedDocumentRowModel]
    let selectedID: String?
    let availableTopics: [String]
    let isDark: Bool
    let onSelect: (String) -> Void
    let onOpen: (String) -> Void
    let onTogglePin: (String) -> Void
    let onAssignTopic: (String, String) -> Void
    let onArchiveOrRestore: (String) -> Void
    let onRename: (String) -> Void
    let onTrash: (String) -> Void
    let onRestoreTrash: (String) -> Void
    let onPermanentlyDelete: (String) -> Void
    
    private static let cellIdentifier = NSUserInterfaceItemIdentifier("CotVirtualizedDocumentCell")
    
    
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
    
    
    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        
        let tableView = TriageNSTableView()
        tableView.headerView = nil
        tableView.rowHeight = 54
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.style = .plain
        tableView.usesAutomaticRowHeights = false
        tableView.allowsEmptySelection = false
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("DocumentColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleAction(_:))
        tableView.menuProvider = { [weak coordinator = context.coordinator] row in
            coordinator?.buildContextMenu(forRow: row)
        }
        tableView.onReturnKey = { [weak coordinator = context.coordinator] in
            coordinator?.openSelectedRow()
        }
        
        context.coordinator.tableView = tableView
        scrollView.documentView = tableView
        return scrollView
    }
    
    
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let oldRows = coordinator.rows
        let oldIsDark = coordinator.isDark
        let oldSelectedID = coordinator.selectedID
        
        coordinator.parent = self
        coordinator.rows = self.rows
        coordinator.isDark = self.isDark
        coordinator.selectedID = self.selectedID
        
        guard let tableView = coordinator.tableView else { return }
        
        let structureChanged = (oldRows.count != self.rows.count)
            || zip(oldRows, self.rows).contains(where: { $0.id != $1.id })
        
        if structureChanged {
            coordinator.isProgrammaticUpdate = true
            tableView.reloadData()
            coordinator.syncSelection(in: tableView, scrollIfNeeded: true)
            coordinator.isProgrammaticUpdate = false
        } else if oldRows != self.rows || oldIsDark != self.isDark || oldSelectedID != self.selectedID {
            coordinator.isProgrammaticUpdate = true
            let visibleRange = tableView.rows(in: tableView.visibleRect)
            if visibleRange.length > 0 {
                let upper = min(self.rows.count, visibleRange.location + visibleRange.length)
                if visibleRange.location < upper {
                    for rowIdx in visibleRange.location..<upper {
                        if let cell = tableView.view(atColumn: 0, row: rowIdx, makeIfNecessary: false) as? DocumentTriageRowCellView {
                            let model = self.rows[rowIdx]
                            cell.configure(with: model, isSelected: model.id == self.selectedID, isDark: self.isDark)
                        }
                    }
                }
            }
            coordinator.syncSelection(in: tableView, scrollIfNeeded: oldSelectedID != self.selectedID)
            coordinator.isProgrammaticUpdate = false
        }
    }
    
    
    // MARK: Coordinator
    
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: VirtualizedDocumentTableView
        var rows: [VirtualizedDocumentRowModel]
        var selectedID: String?
        var isDark: Bool
        var isProgrammaticUpdate = false
        weak var tableView: TriageNSTableView?
        
        init(parent: VirtualizedDocumentTableView) {
            self.parent = parent
            self.rows = parent.rows
            self.selectedID = parent.selectedID
            self.isDark = parent.isDark
        }
        
        func numberOfRows(in tableView: NSTableView) -> Int {
            self.rows.count
        }
        
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("CotTransparentRowView")
            if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? TransparentTableRowView {
                return reused
            }
            let rowView = TransparentTableRowView()
            rowView.identifier = id
            return rowView
        }
        
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row >= 0, row < self.rows.count else { return nil }
            let model = self.rows[row]
            let cell: DocumentTriageRowCellView
            if let reused = tableView.makeView(withIdentifier: VirtualizedDocumentTableView.cellIdentifier, owner: nil) as? DocumentTriageRowCellView {
                cell = reused
            } else {
                cell = DocumentTriageRowCellView()
                cell.identifier = VirtualizedDocumentTableView.cellIdentifier
            }
            cell.configure(with: model, isSelected: model.id == self.selectedID, isDark: self.isDark)
            return cell
        }
        
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !self.isProgrammaticUpdate, let tableView = self.tableView else { return }
            let selectedRow = tableView.selectedRow
            guard selectedRow >= 0, selectedRow < self.rows.count else { return }
            let newID = self.rows[selectedRow].id
            if newID != self.selectedID {
                let prevID = self.selectedID
                self.selectedID = newID
                self.refreshCellSelectionState(previousID: prevID, currentID: newID, in: tableView)
                self.parent.onSelect(newID)
            }
        }
        
        func syncSelection(in tableView: NSTableView, scrollIfNeeded: Bool) {
            guard let selectedID = self.selectedID,
                  let idx = self.rows.firstIndex(where: { $0.id == selectedID })
            else {
                tableView.deselectAll(nil)
                return
            }
            if tableView.selectedRow != idx {
                tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            }
            if scrollIfNeeded {
                let visible = tableView.rows(in: tableView.visibleRect)
                if visible.length > 0, !NSLocationInRange(idx, visible) {
                    tableView.scrollRowToVisible(idx)
                }
            }
        }
        
        private func refreshCellSelectionState(previousID: String?, currentID: String, in tableView: NSTableView) {
            for targetID in [previousID, currentID].compactMap({ $0 }) {
                guard let idx = self.rows.firstIndex(where: { $0.id == targetID }),
                      let cell = tableView.view(atColumn: 0, row: idx, makeIfNecessary: false) as? DocumentTriageRowCellView
                else { continue }
                cell.configure(with: self.rows[idx], isSelected: targetID == currentID, isDark: self.isDark)
            }
        }
        
        @objc func handleDoubleAction(_ sender: Any?) {
            guard let tableView = self.tableView else { return }
            let clicked = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
            guard clicked >= 0, clicked < self.rows.count else { return }
            let model = self.rows[clicked]
            self.parent.onSelect(model.id)
            if model.isTrashed {
                self.parent.onRestoreTrash(model.id)
            } else {
                self.parent.onOpen(model.id)
            }
        }
        
        func openSelectedRow() {
            guard let tableView = self.tableView else { return }
            let row = tableView.selectedRow
            guard row >= 0, row < self.rows.count else { return }
            let model = self.rows[row]
            if !model.isTrashed {
                self.parent.onOpen(model.id)
            }
        }
        
        // MARK: Context Menu
        
        func buildContextMenu(forRow row: Int) -> NSMenu? {
            guard row >= 0, row < self.rows.count else { return nil }
            let model = self.rows[row]
            if model.id != self.selectedID, let tv = self.tableView {
                self.isProgrammaticUpdate = true
                tv.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                self.isProgrammaticUpdate = false
                let prev = self.selectedID
                self.selectedID = model.id
                self.refreshCellSelectionState(previousID: prev, currentID: model.id, in: tv)
                self.parent.onSelect(model.id)
            }
            
            let menu = NSMenu()
            menu.autoenablesItems = false
            
            if model.isTrashed {
                menu.addItem(self.menuItem("恢复", payload: model.id, action: #selector(ctxRestoreTrash(_:))))
                menu.addItem(.separator())
                menu.addItem(self.menuItem("彻底删除", payload: model.id, action: #selector(ctxPermDelete(_:))))
                return menu
            }
            
            menu.addItem(self.menuItem("在编辑器打开", payload: model.id, action: #selector(ctxOpen(_:))))
            menu.addItem(.separator())
            
            if model.isArchived {
                menu.addItem(self.menuItem("移出归档", payload: model.id, action: #selector(ctxArchiveToggle(_:))))
            } else {
                let pinTitle = model.isPinned ? "取消置顶" : "置顶"
                menu.addItem(self.menuItem(pinTitle, payload: model.id, action: #selector(ctxTogglePin(_:))))
                menu.addItem(self.topicSubmenuItem(for: model))
                menu.addItem(self.menuItem("归档", payload: model.id, action: #selector(ctxArchiveToggle(_:))))
                menu.addItem(self.menuItem("重命名", payload: model.id, action: #selector(ctxRename(_:))))
            }
            
            menu.addItem(.separator())
            menu.addItem(self.menuItem("移入废纸篓", payload: model.id, action: #selector(ctxTrash(_:))))
            return menu
        }
        
        private func topicSubmenuItem(for model: VirtualizedDocumentRowModel) -> NSMenuItem {
            let parentItem = NSMenuItem(title: "主题簇", action: nil, keyEquivalent: "")
            let sub = NSMenu(title: "主题簇")
            sub.autoenablesItems = false
            
            let defaultTopics = ["项目方案", "代码开发", "技术笔记", "评测分析", "数据分析", "会议纪要", "工作清单"]
            var mergedTopics = self.parent.availableTopics
            for t in defaultTopics where !mergedTopics.contains(t) {
                mergedTopics.append(t)
            }
            for topic in mergedTopics.prefix(14) {
                let item = NSMenuItem(title: topic, action: #selector(ctxAssignTopic(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [model.id, topic]
                item.state = (model.topicTag == topic) ? .on : .off
                sub.addItem(item)
            }
            if !model.topicTag.isEmpty {
                sub.addItem(.separator())
                let clear = NSMenuItem(title: "清除主题", action: #selector(ctxAssignTopic(_:)), keyEquivalent: "")
                clear.target = self
                clear.representedObject = [model.id, ""]
                sub.addItem(clear)
            }
            parentItem.submenu = sub
            return parentItem
        }
        
        private func menuItem(_ title: String, payload: String, action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = payload
            return item
        }
        
        @objc private func ctxOpen(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onOpen(id) }
        }
        @objc private func ctxTogglePin(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onTogglePin(id) }
        }
        @objc private func ctxArchiveToggle(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onArchiveOrRestore(id) }
        }
        @objc private func ctxRename(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onRename(id) }
        }
        @objc private func ctxTrash(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onTrash(id) }
        }
        @objc private func ctxRestoreTrash(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onRestoreTrash(id) }
        }
        @objc private func ctxPermDelete(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? String { self.parent.onPermanentlyDelete(id) }
        }
        @objc private func ctxAssignTopic(_ sender: NSMenuItem) {
            guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
            self.parent.onAssignTopic(pair[0], pair[1])
        }
    }
}


// MARK: - AppKit Table & Reusable High-Scent Cell Views

final class TriageNSTableView: NSTableView {
    
    var menuProvider: ((Int) -> NSMenu?)?
    var onReturnKey: (() -> Void)?
    
    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = self.convert(event.locationInWindow, from: nil)
        let clicked = self.row(at: pt)
        guard clicked >= 0 else { return nil }
        return self.menuProvider?(clicked)
    }
    
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            self.onReturnKey?()
            return
        }
        super.keyDown(with: event)
    }
}


private final class TransparentTableRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) { }
    override func drawBackground(in dirtyRect: NSRect) { }
}


private final class DocumentTriageRowCellView: NSTableCellView {
    
    private let cardLayerView = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let stateDot = NSView()
    private let topicBadge = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false
    private var isRowSelected = false
    private var isDarkTheme = false
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.setupViews()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupViews() {
        self.wantsLayer = true
        
        self.cardLayerView.wantsLayer = true
        self.cardLayerView.layer?.cornerRadius = 8
        self.cardLayerView.layer?.cornerCurve = .continuous
        self.cardLayerView.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.cardLayerView)
        
        self.iconView.symbolConfiguration = .init(pointSize: 11.5, weight: .medium)
        self.iconView.translatesAutoresizingMaskIntoConstraints = false
        
        self.titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.titleLabel.maximumNumberOfLines = 1
        self.titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        self.stateDot.wantsLayer = true
        self.stateDot.layer?.cornerRadius = 3
        self.stateDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            self.stateDot.widthAnchor.constraint(equalToConstant: 6),
            self.stateDot.heightAnchor.constraint(equalToConstant: 6),
        ])
        
        self.topicBadge.font = .systemFont(ofSize: 10.5, weight: .medium)
        self.topicBadge.alignment = .center
        self.topicBadge.wantsLayer = true
        self.topicBadge.layer?.cornerRadius = 4
        self.topicBadge.setContentHuggingPriority(.required, for: .horizontal)
        self.topicBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        self.timeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        self.timeLabel.alignment = .right
        self.timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        self.subtitleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        self.subtitleLabel.lineBreakMode = .byTruncatingTail
        self.subtitleLabel.maximumNumberOfLines = 1
        self.subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        self.countLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        self.countLabel.alignment = .right
        self.countLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let topRow = NSStackView(views: [self.iconView, self.titleLabel, self.stateDot, self.topicBadge, self.timeLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6
        topRow.setCustomSpacing(4, after: self.titleLabel)
        
        let bottomRow = NSStackView(views: [self.subtitleLabel, self.countLabel])
        bottomRow.orientation = .horizontal
        bottomRow.alignment = .centerY
        bottomRow.spacing = 8
        
        let vStack = NSStackView(views: [topRow, bottomRow])
        vStack.orientation = .vertical
        vStack.alignment = .leading
        vStack.spacing = 3
        vStack.translatesAutoresizingMaskIntoConstraints = false
        self.cardLayerView.addSubview(vStack)
        
        NSLayoutConstraint.activate([
            self.iconView.widthAnchor.constraint(equalToConstant: 14),
            self.iconView.heightAnchor.constraint(equalToConstant: 14),
            
            self.cardLayerView.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 8),
            self.cardLayerView.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -8),
            self.cardLayerView.topAnchor.constraint(equalTo: self.topAnchor, constant: 1),
            self.cardLayerView.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -1),
            
            vStack.leadingAnchor.constraint(equalTo: self.cardLayerView.leadingAnchor, constant: 10),
            vStack.trailingAnchor.constraint(equalTo: self.cardLayerView.trailingAnchor, constant: -10),
            vStack.centerYAnchor.constraint(equalTo: self.cardLayerView.centerYAnchor),
            topRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            bottomRow.widthAnchor.constraint(equalTo: vStack.widthAnchor),
        ])
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = self.hoverTrackingArea {
            self.removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: self.bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        self.addTrackingArea(area)
        self.hoverTrackingArea = area
    }
    
    override func mouseEntered(with event: NSEvent) {
        if !self.isHovered {
            self.isHovered = true
            self.updateSurfaceAppearance()
        }
    }
    
    override func mouseExited(with event: NSEvent) {
        if self.isHovered {
            self.isHovered = false
            self.updateSurfaceAppearance()
        }
    }
    
    func configure(with model: VirtualizedDocumentRowModel, isSelected: Bool, isDark: Bool) {
        self.isRowSelected = isSelected
        self.isDarkTheme = isDark
        
        let symbolName: String = if model.isPinned {
            "pin.fill"
        } else if model.isMissingOnDisk {
            "exclamationmark.triangle"
        } else if model.isDiskFile {
            "doc.text"
        } else {
            "note.text"
        }
        self.iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        self.iconView.contentTintColor = if model.isPinned {
            StudioPaletteManager.shared.activeNSAccentColor
        } else if model.isMissingOnDisk {
            .systemOrange
        } else {
            .secondaryLabelColor
        }
        
        self.titleLabel.stringValue = model.primaryTitle
        self.titleLabel.font = .systemFont(ofSize: 13, weight: isSelected || model.isPinned ? .semibold : .medium)
        self.titleLabel.textColor = .labelColor
        
        if model.isDirty {
            self.stateDot.isHidden = false
            self.stateDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        } else if model.isOpenNow {
            self.stateDot.isHidden = false
            self.stateDot.layer?.backgroundColor = StudioPaletteManager.shared.activeNSAccentColor.cgColor
        } else {
            self.stateDot.isHidden = true
        }
        
        if model.topicTag.isEmpty {
            self.topicBadge.isHidden = true
        } else {
            self.topicBadge.isHidden = false
            self.topicBadge.stringValue = " \(model.topicTag) "
            self.topicBadge.textColor = .secondaryLabelColor
            self.topicBadge.layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.07)
                : NSColor.black.withAlphaComponent(0.05)).cgColor
        }
        
        self.timeLabel.stringValue = model.timeText
        self.timeLabel.textColor = .tertiaryLabelColor
        
        let scentLine: String = if model.secondaryLine.isEmpty {
            model.originBadge
        } else {
            "\(model.originBadge) · \(model.secondaryLine)"
        }
        self.subtitleLabel.stringValue = scentLine
        self.subtitleLabel.textColor = model.isMissingOnDisk ? .systemOrange : .secondaryLabelColor
        
        self.countLabel.stringValue = model.sizeOrHitText
        self.countLabel.textColor = model.isSearchHitCount
            ? StudioPaletteManager.shared.activeNSAccentColor
            : .tertiaryLabelColor
        self.countLabel.font = .monospacedDigitSystemFont(
            ofSize: 10.5,
            weight: model.isSearchHitCount ? .semibold : .regular
        )
        
        self.updateSurfaceAppearance()
    }
    
    private func updateSurfaceAppearance() {
        guard let layer = self.cardLayerView.layer else { return }
        if self.isRowSelected {
            layer.backgroundColor = (self.isDarkTheme
                ? NSColor.white.withAlphaComponent(0.11)
                : NSColor.black.withAlphaComponent(0.07)).cgColor
            layer.borderWidth = 0.85
            layer.borderColor = (self.isDarkTheme
                ? NSColor.white.withAlphaComponent(0.18)
                : NSColor.black.withAlphaComponent(0.13)).cgColor
        } else if self.isHovered {
            layer.backgroundColor = (self.isDarkTheme
                ? NSColor.white.withAlphaComponent(0.055)
                : NSColor.black.withAlphaComponent(0.035)).cgColor
            layer.borderWidth = 0.75
            layer.borderColor = (self.isDarkTheme
                ? NSColor.white.withAlphaComponent(0.11)
                : NSColor.black.withAlphaComponent(0.08)).cgColor
        } else {
            layer.backgroundColor = NSColor.clear.cgColor
            layer.borderWidth = 0
            layer.borderColor = NSColor.clear.cgColor
        }
    }
}
